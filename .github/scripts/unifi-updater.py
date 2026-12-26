#!/usr/bin/env python3
import hashlib
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
import re
import email.utils
from datetime import datetime, timezone

FEED_URL = "https://community.ui.com/rss/releases/UniFi-Network-Application/e6712595-81bb-4829-8e42-9e2630fabcfe"
DOCKERFILE = "Dockerfile"
README = "README.md"


def fetch(url: str) -> bytes:
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "Mozilla/5.0 (GitHub Actions UniFi Updater)"}
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read()


def parse_rss_candidates(feed_bytes):
    """
    Parse the RSS feed and return the releases worth trying, best first.

    Stable entries (no 'beta', 'rc', or 'release candidate' in the title) are
    preferred, then RCs, then anything with a version. Within the chosen group
    the highest version comes first.
    """
    root = ET.fromstring(feed_bytes)
    items = root.findall(".//item")
    if not items:
        raise RuntimeError("No <item> entries in RSS feed")

    releases = []

    for item in items:
        title_el = item.find("title")
        link_el = item.find("link")
        date_el = item.find("pubDate")

        if title_el is None or link_el is None:
            continue

        title = (title_el.text or "").strip()
        link = (link_el.text or "").strip()
        date_raw = (date_el.text or "").strip() if date_el is not None else ""

        # Try to extract version like 10.0.160 or 9.5.21
        m = re.search(r"(\d+\.\d+\.\d+)", title)
        if not m:
            # Fallback to 2-part versions like 10.0
            m = re.search(r"(\d+\.\d+)", title)
        if not m:
            continue

        version = m.group(1)

        if date_raw:
            try:
                dt = email.utils.parsedate_to_datetime(date_raw)
                date_str = dt.date().isoformat()
            except Exception:
                date_str = ""
        else:
            date_str = ""

        releases.append(
            {
                "title": title,
                "title_lc": title.lower(),
                "version": version,
                "link": link,
                "date": date_str,
            }
        )

    if not releases:
        raise RuntimeError("No releases with a recognizable version found in RSS feed")

    stable = [
        r for r in releases
        if not any(tag in r["title_lc"] for tag in ("beta", " rc", "release candidate"))
    ]
    rc = [r for r in releases if "beta" not in r["title_lc"]]
    return sorted(
        stable or rc or releases,
        key=lambda r: tuple(int(part) for part in r["version"].split(".")),
        reverse=True,
    )


def package_sha256(url: str):
    """
    Download the package and return its sha256, or None if it does not exist.

    Network 11+ is announced in the same feed but has no standalone package, so
    a 404 is expected there and simply means "try the next release".
    """
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "Mozilla/5.0 (GitHub Actions UniFi Updater)"}
    )
    digest = hashlib.sha256()
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            while chunk := resp.read(1 << 20):
                digest.update(chunk)
    except urllib.error.HTTPError as err:
        if err.code in (403, 404):
            return None
        raise
    return digest.hexdigest()


def build_pkgurl(version: str) -> str:
    """
    Construct the expected sysvinit .deb URL from the version.
    Example: 9.5.21 -> https://dl.ui.com/unifi/9.5.21/unifi_sysvinit_all.deb
    """
    return f"https://dl.ui.com/unifi/{version}/unifi_sysvinit_all.deb"


def update_dockerfile(url: str, sha256: str) -> None:
    with open(DOCKERFILE, "r", encoding="utf-8") as f:
        src = f.read()

    new_src = src
    for name, value in (("PKGURL", url), ("PKGSHA256", sha256)):
        new_src, subs = re.subn(
            rf"^ARG\s+{name}=.*$",
            f"ARG {name}={value}",
            new_src,
            count=1,
            flags=re.MULTILINE,
        )
        if subs == 0:
            raise RuntimeError(f"Failed to update {name} in Dockerfile")

    if new_src != src:
        with open(DOCKERFILE, "w", encoding="utf-8") as f:
            f.write(new_src)


def update_readme(version: str, date_str: str, link: str) -> None:
    with open(README, "r", encoding="utf-8") as f:
        src = f.read()

    new_row = (
        f"| [`latest` `v{version}`](https://github.com/timk1299/unifi-docker/blob/main/Dockerfile) "
        f"| Current Stable: Version {version} as of {date_str} "
        f"| [Change Log {version}]({link}) |"
    )

    # Replace the first "latest" row in the Current Information table
    new_src, subs = re.subn(
        r"^\| \[`latest` `v[0-9.]+`\]\(.*?\) \| Current Stable: Version [0-9.]+ as of [0-9-]+ +\| \[Change Log [0-9.]+\]\([^)]*\) *\|$",
        new_row,
        src,
        count=1,
        flags=re.MULTILINE,
    )

    if subs == 0:
        raise RuntimeError("Failed to update README row")

    if new_src != src:
        with open(README, "w", encoding="utf-8") as f:
            f.write(new_src)


def main() -> None:
    feed = fetch(FEED_URL)

    for rel in parse_rss_candidates(feed):
        pkg_url = build_pkgurl(rel["version"])
        sha256 = package_sha256(pkg_url)
        if sha256:
            break
    else:
        raise RuntimeError("No release in the RSS feed has a standalone package")

    version = rel["version"]
    date_str = rel["date"] or datetime.now(timezone.utc).date().isoformat()

    update_dockerfile(pkg_url, sha256)
    update_readme(version, date_str, rel["link"])

    # Printed so GitHub Actions step can capture it
    print(version)


if __name__ == "__main__":
    main()
