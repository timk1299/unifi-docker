/*
 * Login page for standalone installs of the UniFi OS build (11.1.65+).
 *
 * Up to 11.1.61 the package still contained the old Angular frontend, which provided the
 * login page on standalone installs. Since 11.1.65 it is gone: UniFi OS handles the login
 * there, and without a session the remaining frontend just reloads itself forever.
 *
 * uos-webui-patch.sh makes index.html load this script instead of the application. With a
 * valid session (or during initial setup) it starts the application unchanged, otherwise it
 * shows a login form for the regular, unmodified /api/login endpoint.
 */
(function () {
  'use strict';

  var APP_SCRIPT = document.currentScript.getAttribute('data-app');
  var REMEMBER_KEY = 'unifi-standalone-login.remember';
  var GERMAN = (navigator.language || '').toLowerCase().indexOf('de') === 0;
  var TEXT = GERMAN ? {
    user: 'Benutzername oder E-Mail', pass: 'Passwort', code: 'Code der Zwei-Faktor-Anmeldung',
    remember: 'Angemeldet bleiben', submit: 'Anmelden', invalid: 'Benutzername oder Passwort ist falsch.',
    badCode: 'Der Code ist ungültig.', denied: 'Die Anmeldung wurde abgelehnt oder ist abgelaufen.',
    push: 'Bitte in der UI-Verify-App bestätigen oder einen Code eingeben.',
    needCode: 'Bitte den Code der Zwei-Faktor-Anmeldung eingeben.',
    limit: 'Zu viele Versuche. Bitte später erneut versuchen.',
    error: 'Der Server ist nicht erreichbar oder hat einen Fehler gemeldet.', retry: 'Erneut versuchen'
  } : {
    user: 'Username or email', pass: 'Password', code: 'Two-factor code',
    remember: 'Remember me', submit: 'Sign in', invalid: 'Invalid username or password.',
    badCode: 'The code is invalid.', denied: 'The sign-in was denied or has expired.',
    push: 'Confirm the sign-in in the UI Verify app or enter a code.',
    needCode: 'Enter your two-factor code.',
    limit: 'Too many attempts. Please try again later.',
    error: 'The server is unreachable or returned an error.', retry: 'Try again'
  };
  var CSS =
    'body{margin:0}' +
    '#sl{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;' +
    'font:14px/1.4 system-ui,sans-serif;background:#f4f5f6;color:#212327}' +
    '#sl form{box-sizing:border-box;width:320px;max-width:calc(100% - 32px);padding:28px;' +
    'background:#fff;border-radius:8px;box-shadow:0 2px 12px rgba(0,0,0,.12)}' +
    '#sl h1{margin:0 0 20px;font-size:20px;font-weight:600;text-align:center}' +
    '#sl label{display:block;margin-bottom:14px}#sl [hidden]{display:none}' +
    '#sl input:not([type=checkbox]){box-sizing:border-box;display:block;width:100%;margin-top:4px;' +
    'padding:9px 10px;font:inherit;color:inherit;background:transparent;border:1px solid #8c9196;border-radius:4px}' +
    '#sl button{width:100%;padding:10px;font:inherit;font-weight:600;color:#fff;background:#006fff;' +
    'border:0;border-radius:4px;cursor:pointer}#sl button:disabled{opacity:.6;cursor:default}' +
    '#sl p{margin:0 0 14px;color:#c4232b}#sl p.info{color:inherit}' +
    '@media(prefers-color-scheme:dark){#sl{background:#131416;color:#dee0e3}' +
    '#sl form{background:#1e2024}#sl p{color:#f0686f}}';

  function startApp() {
    var script = document.createElement('script');
    script.src = APP_SCRIPT;
    document.head.appendChild(script);
  }

  // Only follow redirects to pages of this application on this server.
  function redirectTarget() {
    var base = new URL(document.baseURI);
    var wanted = new URLSearchParams(location.search).get('redirect');
    if (!wanted && !/\/account\/login/.test(location.pathname)) wanted = location.href;
    try {
      var url = new URL(wanted || base.href, location.origin);
      if (url.origin === location.origin && (url.pathname + '/').indexOf(base.pathname) === 0 &&
          !/\/account\/login/.test(url.pathname)) return url.href;
    } catch (e) { /* not a URL */ }
    return base.href;
  }

  function api(path, body) {
    return fetch(path, {
      method: body ? 'POST' : 'GET',
      credentials: 'same-origin',
      cache: 'no-store',
      headers: body ? { 'Content-Type': 'application/json' } : {},
      body: body ? JSON.stringify(body) : undefined
    });
  }

  function el(tag, props, children) {
    var node = Object.assign(document.createElement(tag), props || {});
    (children || []).forEach(function (child) { node.append(child); });
    return node;
  }

  function remembered() {
    try { return localStorage.getItem(REMEMBER_KEY) === 'true'; } catch (e) { return false; }
  }

  function showLogin() {
    var user = el('input', { name: 'username', autocomplete: 'username', required: true, autocapitalize: 'none', spellcheck: false });
    var pass = el('input', { name: 'password', type: 'password', autocomplete: 'current-password', required: true });
    var code = el('input', { name: 'code', autocomplete: 'one-time-code', inputMode: 'numeric' });
    var codeLabel = el('label', { hidden: true }, [TEXT.code, code]);
    var remember = el('input', { name: 'remember', type: 'checkbox', checked: remembered() });
    var message = el('p', { hidden: true });
    message.setAttribute('role', 'alert');
    var button = el('button', { type: 'submit', textContent: TEXT.submit });
    var form = el('form', {}, [
      el('h1', { textContent: 'UniFi Network' }), message,
      el('label', {}, [TEXT.user, user]), el('label', {}, [TEXT.pass, pass]), codeLabel,
      el('label', {}, [remember, ' ' + TEXT.remember]), button
    ]);
    var attempt = 0; // invalidates a running push poll when the form is submitted again

    function say(text, info) {
      message.textContent = text || '';
      message.className = info ? 'info' : '';
      message.hidden = !text;
    }

    function done() {
      try { localStorage.setItem(REMEMBER_KEY, String(remember.checked)); } catch (e) { /* ignore */ }
      location.replace(redirectTarget());
    }

    function fail(text) {
      say(text);
      button.disabled = false;
    }

    function handle(response, id) {
      if (id !== attempt) return undefined;
      if (response.status === 202) { // push sign-in not confirmed yet
        return new Promise(function (resolve) { setTimeout(resolve, 2000); })
          .then(function () { return id === attempt ? poll(id) : undefined; });
      }
      if (response.ok) return done();
      if (response.status === 429) return fail(TEXT.limit);
      return response.json().catch(function () { return {}; }).then(function (body) {
        if (id !== attempt) return undefined;
        switch (body.meta && body.meta.msg) {
          case 'api.err.Ubic2faTokenRequired': {
            var mfa = (body.data && body.data[0]) || {};
            var method = (mfa.authenticators || []).find(function (a) { return a.id === mfa.default_mfa; });
            var push = method && method.type === 'push';
            codeLabel.hidden = false;
            code.focus();
            say(push ? TEXT.push : TEXT.needCode, true);
            button.disabled = false;
            return push ? poll(id) : undefined;
          }
          case 'api.err.Invalid2FAToken': return fail(TEXT.badCode);
          case 'api.err.UnauthorizedMfaRequest': return fail(TEXT.denied);
          default: return fail(response.status < 500 ? TEXT.invalid : TEXT.error);
        }
      });
    }

    function request(body, id) {
      return api('/api/login', Object.assign({ remember: remember.checked, strict: true }, body))
        .then(function (response) { return handle(response, id); })
        .catch(function () { if (id === attempt) fail(TEXT.error); });
    }

    function poll(id) { return request({ poll_login: true }, id); }

    form.addEventListener('submit', function (event) {
      event.preventDefault();
      button.disabled = true;
      say('');
      var body = { username: user.value.trim(), password: pass.value };
      if (code.value.trim()) body.ubic_2fa_token = code.value.trim();
      request(body, ++attempt);
    });

    document.head.append(el('style', { textContent: CSS }));
    document.body.append(el('div', { id: 'sl' }, [form]));
    user.focus();
  }

  function showError() {
    var button = el('button', { type: 'button', textContent: TEXT.retry });
    button.addEventListener('click', function () { location.reload(); });
    document.head.append(el('style', { textContent: CSS }));
    document.body.append(el('div', { id: 'sl' }, [el('form', {}, [el('p', { textContent: TEXT.error }), button])]));
  }

  api('/api/self').then(function (response) {
    if (response.status === 401) showLogin(); else startApp();
  }).catch(showError);
})();
