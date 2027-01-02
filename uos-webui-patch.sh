#!/usr/bin/env bash
#
# EXPERIMENTAL: hide the "Upgrade to UniFi OS Server" modal that the Network
# Application (11.x+) shows to the owner after every login on standalone installs.
#
# The modal component keeps its open state in `useState(!dismissed)`; this patch
# makes it start closed (`useState(!1)`). The rest of the UI is untouched.
# By default the build fails if the modal exists but cannot be patched (e.g. after
# Ubiquiti changes the bundle). Set UNIFI_UPGRADE_MODAL_PATCH=optional to only warn.
#
# It also installs a login page (uos-standalone-login.js) if the package no longer
# contains one, which is the case since 11.1.65.

set -euo pipefail

WEBROOT=${1:-/usr/lib/unifi/webapps/ROOT}
MODE=${UNIFI_UPGRADE_MODAL_PATCH:-required}

APP="${WEBROOT}/app-unifi"
LOGIN_JS=${2:-/usr/local/bin/uos-standalone-login.js}

# The old Angular frontend (angular/<hash>/js/app.js) contains the standalone login page.
if compgen -G "${APP}/angular/*/js/app.js" >/dev/null; then
    echo "uos-webui-patch: package contains its own login page"
elif grep -qF 'data-app=' "${APP}/index.html"; then
    echo "uos-webui-patch: login page already installed"
else
    # cache-bust by content, static files are served with a long cache lifetime
    login_name="standalone-login.$(sha256sum "${LOGIN_JS}" | cut -c1-12).js"
    app_js=$(grep -oP '<script src="\Kangular/[^/"]+/js/index\.js(?=" defer></script>)' "${APP}/index.html") || {
        echo "uos-webui-patch: application script not found in index.html, cannot install the login page" >&2
        exit 1
    }
    install -m 0644 "${LOGIN_JS}" "${APP}/${app_js%/*}/${login_name}"
    sed -i "s|<script src=\"${app_js}\" defer>|<script src=\"${app_js%/*}/${login_name}\" data-app=\"${app_js}\" defer>|" "${APP}/index.html"
    grep -qF "data-app=\"${app_js}\"" "${APP}/index.html"
    echo "uos-webui-patch: installed login page ${login_name}"
fi

mapfile -t files < <(grep -rlF 'NETWORK_SERVER_UPGRADE_MODAL_DISMISSED}-' "${WEBROOT}" --include='*.js' || true)

if [ "${#files[@]}" -eq 0 ]; then
    echo "uos-webui-patch: upgrade modal component not found, nothing to patch"
    exit 0
fi

patched=0
for f in "${files[@]}"; do
    if perl -0777 -ne 'exit(/NETWORK_SERVER_UPGRADE_MODAL_DISMISSED\}-.{0,600}?useState\)\(!1\)/s ? 0 : 1)' "${f}"; then
        echo "uos-webui-patch: ${f#"${WEBROOT}"/} already patched"
        patched=$((patched + 1))
        continue
    fi
    # Within the modal component (anchored at the dismissed-key template literal),
    # replace the first `useState)(!<var>)` with `useState)(!1)`.
    if perl -0777 -i -pe '
        s{(NETWORK_SERVER_UPGRADE_MODAL_DISMISSED\}-.{0,600}?useState\)\()![A-Za-z_\$][\w\$]*\)}{$1!1)}s
            and $main::hit = 1;
        END { exit($main::hit ? 0 : 3) }
    ' "${f}"; then
        echo "uos-webui-patch: patched ${f#"${WEBROOT}"/}"
        patched=$((patched + 1))
    else
        echo "uos-webui-patch: pattern not found in ${f#"${WEBROOT}"/}" >&2
    fi
done

if [ "${patched}" -eq 0 ] && [ "${MODE}" = "required" ]; then
    echo "uos-webui-patch: failed to patch the upgrade modal" >&2
    exit 1
fi
