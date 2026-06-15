#!/usr/bin/env python3
"""Browser-bridge passkey helper for octez-client.

Implements the passkey-helper subprocess protocol by:

  1. spawning a tiny HTTP server on a random localhost port,
  2. opening the user's default browser pointed at that server, with
     either a register or sign request encoded in the URL,
  3. serving a small HTML/JS page that calls
     [navigator.credentials.create] (register) or
     [navigator.credentials.get] (sign),
  4. accepting the page's POST-back with the WebAuthn payload,
  5. emitting the JSON response on stdout (and the ID for register
     mode), then exiting.

This works against any WebAuthn-capable authenticator the browser
can reach: platform authenticators (TouchID / Windows Hello /
Android), USB/NFC tokens (YubiKey), password managers (1Password,
Bitwarden), and — most usefully for prototype testing — Chrome
DevTools' "Virtual Authenticator" panel.

It does NOT require installing any browser extension or hardware.
For test runs without a UI, see scripts/passkey/mock-helper.py.

USAGE

  Sign mode (default):
    Reads a JSON sign request on stdin, writes a JSON sign response
    on stdout. Same protocol as the mock helper:
      Request:  {"kind":"sign","challenge":..,"credential_id":..,"rp_id":..,"origin":..}
      Response: {"authenticator_data":<hex>,"client_data_json":<hex>,"signature":<hex>}

  Register mode:
    --register-alias <name>   Create a new credential and print its
                              attributes on stdout as JSON:
                                {"credential_id":<hex>,"public_key":"p2pk..."}
                              Used by `octez-client passkey-register`.

Both modes share the localhost-server / browser-popup mechanism;
only the page's WebAuthn call differs.
"""

import argparse
import base64
import http.server
import json
import socket
import socketserver
import struct
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import webbrowser

# Reuse the Tezos b58check encoder from mock-helper.
import importlib.util
import os
import pathlib

_HERE = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location(
    "mock_helper", _HERE / "mock-helper.py"
)
_mock = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_mock)  # type: ignore


# ---------------------------------------------------------------------------
# WebAuthn parsing on the receive side.
#
# WebAuthn assertions returned by browsers carry:
#   - rawId (the credential ID, ArrayBuffer)
#   - response.authenticatorData  (ArrayBuffer)
#   - response.clientDataJSON     (ArrayBuffer)
#   - response.signature          (DER-encoded ASN.1 ECDSA signature)
#
# The signature is DER-encoded; we decode (r, s) and re-emit as the
# 64-byte raw concatenation downstream consumers expect.
# ---------------------------------------------------------------------------


def _b64url_decode_to_bytes(s):
    pad = "=" * (-len(s) % 4)
    return base64.urlsafe_b64decode(s + pad)


def _der_to_raw_64(sig_der_b64url):
    """Convert a DER-encoded ECDSA signature (base64url) to the 64-byte
    raw r||s form. Hand-coded ASN.1 reader (we don't want to drag in
    a full ASN.1 library for one operation)."""
    der = _b64url_decode_to_bytes(sig_der_b64url)

    def read_int(buf, off):
        # Expect tag 0x02 (INTEGER), then length, then bytes.
        assert buf[off] == 0x02, f"expected INTEGER, got 0x{buf[off]:02x}"
        ln = buf[off + 1]
        start = off + 2
        end = start + ln
        n = int.from_bytes(buf[start:end], "big", signed=True)
        return n, end

    # Outer SEQUENCE.
    assert der[0] == 0x30, f"expected SEQUENCE, got 0x{der[0]:02x}"
    seq_len = der[1]
    body = der[2 : 2 + seq_len]
    r, after_r = read_int(body, 0)
    s, _after_s = read_int(body, after_r)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def _cose_p256_to_b58(cose_pubkey_b64url):
    """Convert the attestationObject's authData-embedded COSE_Key
    (CBOR map) for an ES256 credential into a Tezos `p2pk...`
    base58check string. Skips the CBOR parse entirely by extracting
    the 32-byte X and 32-byte Y from a fixed-layout map ordering used
    by every WebAuthn implementation we care about: a CBOR map with
    keys 1 (kty), 3 (alg), -1 (crv), -2 (x-coord), -3 (y-coord).

    For a robust client we'd run a real CBOR parser. The prototype
    sticks with a permissive scanner that finds the 32-byte runs."""
    blob = _b64url_decode_to_bytes(cose_pubkey_b64url)
    # CBOR encoding for a 32-byte byte-string: 0x58 0x20 <32 bytes>.
    marker = b"\x58\x20"
    runs = []
    off = 0
    while True:
        idx = blob.find(marker, off)
        if idx < 0:
            break
        runs.append(blob[idx + 2 : idx + 34])
        off = idx + 34
    if len(runs) < 2:
        raise SystemExit(
            "browser-bridge: COSE_Key parse failed: expected 2 32-byte "
            f"runs (X, Y), got {len(runs)}"
        )
    x = runs[0]
    y_int = int.from_bytes(runs[1], "big")
    prefix = b"\x02" if (y_int % 2 == 0) else b"\x03"
    compressed = prefix + x
    return _mock.base58check(_mock.P2PK_PREFIX, compressed)


# ---------------------------------------------------------------------------
# HTML / JS page served to the browser.
# ---------------------------------------------------------------------------


_HTML_HEAD = """\
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Octez passkey bridge</title>
  <style>
    body { font-family: system-ui, sans-serif; max-width: 640px; margin: 2rem auto; padding: 0 1rem; }
    pre { background: #f4f4f4; padding: 1rem; overflow-x: auto; }
    .hint { color: #666; font-size: 0.9rem; }
  </style>
</head>
<body>
  <h1>Octez passkey bridge</h1>
  <p id="status">Working…</p>
  <p class="hint">Tip: enable Chrome DevTools → WebAuthn →
  Virtual Authenticator if you're running this without a real
  passkey.</p>
"""

_HTML_TAIL = """\
</body>
</html>
"""


_JS_SIGN = r"""
<script>
async function go() {
  const params = new URLSearchParams(window.location.search);
  const challengeB64url = params.get('challenge');
  const credentialIdHex = params.get('credential_id');

  function b64urlToBytes(s) {
    const pad = '='.repeat((4 - s.length % 4) % 4);
    const b64 = (s + pad).replace(/-/g, '+').replace(/_/g, '/');
    const bin = atob(b64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return bytes;
  }
  function hexToBytes(h) {
    const bytes = new Uint8Array(h.length / 2);
    for (let i = 0; i < bytes.length; i++)
      bytes[i] = parseInt(h.substr(2 * i, 2), 16);
    return bytes;
  }
  function bytesToB64url(buf) {
    const bytes = new Uint8Array(buf);
    let bin = '';
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
  }

  // WebAuthn requires rpId to be an "effective domain" of the page's
  // origin (or a registrable suffix). On localhost this means we MUST
  // either omit rpId (browser defaults to window.location.hostname,
  // typically "127.0.0.1") or pass that hostname verbatim. The
  // helper request's rp_id field is ignored on the JS side so this
  // page works regardless of what the OCaml client sent.
  try {
    const cred = await navigator.credentials.get({
      publicKey: {
        challenge: b64urlToBytes(challengeB64url),
        allowCredentials: [{
          type: 'public-key',
          id: hexToBytes(credentialIdHex),
        }],
        userVerification: 'preferred',
        timeout: 60000,
      },
    });
    const r = cred.response;
    const payload = {
      kind: 'sign_result',
      authenticator_data: bytesToB64url(r.authenticatorData),
      client_data_json: bytesToB64url(r.clientDataJSON),
      signature_der: bytesToB64url(r.signature),
    };
    await fetch('/result', { method: 'POST', body: JSON.stringify(payload) });
    document.getElementById('status').textContent =
      'Signed. You can close this tab.';
  } catch (e) {
    await fetch('/result', { method: 'POST',
      body: JSON.stringify({ kind: 'error', message: String(e) }) });
    document.getElementById('status').textContent =
      'Failed: ' + e + '. You can close this tab.';
  }
}
go();
</script>
"""


_JS_REGISTER = r"""
<script>
async function go() {
  const params = new URLSearchParams(window.location.search);
  const challengeB64url = params.get('challenge');
  const userName = params.get('user_name');

  function b64urlToBytes(s) {
    const pad = '='.repeat((4 - s.length % 4) % 4);
    const b64 = (s + pad).replace(/-/g, '+').replace(/_/g, '/');
    const bin = atob(b64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return bytes;
  }
  function bytesToB64url(buf) {
    const bytes = new Uint8Array(buf);
    let bin = '';
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
  }

  // rp.id MUST be an effective domain of the page's origin. On
  // localhost we use window.location.hostname (typically
  // "127.0.0.1") so the browser doesn't reject with NotAllowedError.
  // The helper request's rp_id is ignored on the JS side to avoid
  // the mismatch. The contract does not inspect rpIdHash today, so
  // any consistent value works for the prototype.
  try {
    const userId = new Uint8Array(16);
    crypto.getRandomValues(userId);
    const cred = await navigator.credentials.create({
      publicKey: {
        challenge: b64urlToBytes(challengeB64url),
        rp: { id: window.location.hostname, name: 'Octez Client' },
        user: {
          id: userId,
          name: userName,
          displayName: userName,
        },
        pubKeyCredParams: [{ type: 'public-key', alg: -7 }],   // ES256
        authenticatorSelection: {
          userVerification: 'preferred',
          requireResidentKey: false,
        },
        attestation: 'none',
        timeout: 60000,
      },
    });
    const r = cred.response;
    const payload = {
      kind: 'register_result',
      credential_id: bytesToB64url(cred.rawId),
      authenticator_data: bytesToB64url(r.getAuthenticatorData()),
      public_key_cose: bytesToB64url(r.getPublicKey()),  // SPKI DER
    };
    await fetch('/result', { method: 'POST', body: JSON.stringify(payload) });
    document.getElementById('status').textContent =
      'Registered. You can close this tab.';
  } catch (e) {
    await fetch('/result', { method: 'POST',
      body: JSON.stringify({ kind: 'error', message: String(e) }) });
    document.getElementById('status').textContent =
      'Failed: ' + e + '. You can close this tab.';
  }
}
go();
</script>
"""


# ---------------------------------------------------------------------------
# Localhost HTTP server.
# ---------------------------------------------------------------------------


def _pick_free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class _Bridge(http.server.BaseHTTPRequestHandler):
    # Filled in by run_bridge.
    page_html = b""
    result_holder = []

    def log_message(self, *args, **kwargs):
        # Silence the default access log (it goes to stderr and would
        # contaminate the test output).
        pass

    def do_GET(self):
        if self.path == "/" or self.path.startswith("/?"):
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(self.page_html)))
            self.end_headers()
            self.wfile.write(self.page_html)
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        if self.path != "/result":
            self.send_response(404)
            self.end_headers()
            return
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n)
        try:
            self.result_holder.append(json.loads(body))
        except Exception as e:
            self.result_holder.append({"kind": "error", "message": str(e)})
        self.send_response(204)
        self.end_headers()


def _build_html(js, query):
    body = "".join(
        [
            _HTML_HEAD,
            "<p>Bridge listening on port "
            f"<code>{query['_port']}</code>; mode: "
            f"<code>{query['_mode']}</code>.</p>",
            js,
            _HTML_TAIL,
        ]
    )
    return body.encode("utf-8")


_CHROME_CANDIDATES = [
    "google-chrome",
    "google-chrome-stable",
    "chromium",
    "chromium-browser",
    "microsoft-edge",
    # macOS:
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
]

_FIREFOX_CANDIDATES = [
    "firefox",
    "firefox-esr",
    # macOS:
    "/Applications/Firefox.app/Contents/MacOS/firefox",
]


def _try_launch_browser(url, preferred):
    """Open [url] in [preferred] ("chrome", "firefox", or a literal
    command name / path). Falls back to the OS default browser."""
    if preferred in (None, "auto", "chrome"):
        candidates = _CHROME_CANDIDATES
    elif preferred == "firefox":
        candidates = _FIREFOX_CANDIDATES
    else:
        # Treat as a literal command (`webbrowser.get` understands both
        # browser-name aliases and absolute paths).
        candidates = [preferred]
    for cand in candidates:
        try:
            browser = webbrowser.get(cand)
        except webbrowser.Error:
            continue
        if browser.open(url):
            return cand
    # Last resort: whatever the OS picks.
    webbrowser.open(url)
    return None


# Back-compat alias for callers that used the older name.
_try_launch_chrome = lambda url: _try_launch_browser(url, "chrome")


# ---------------------------------------------------------------------------
# Persistent-Chrome mode.
#
# Default mode spawns a fresh Chrome tab on every helper invocation, which
# means each tab gets its own DevTools instance and its own (empty) Virtual
# Authenticator — so credentials registered during [passkey-register] are
# never visible to the [transfer]-time tab. Persistent mode launches Chrome
# once with a sticky [--user-data-dir] + [--remote-debugging-port], then on
# subsequent invocations connects to the same Chrome over the DevTools
# Protocol and opens the bridge URL as a new tab in that existing Chrome
# session. This keeps Chrome state (cookies, Google Password Manager
# sign-in, attached USB tokens, manually-enabled DevTools Virtual
# Authenticators on still-open tabs) alive across helper invocations.
#
# Limitations: a Virtual Authenticator added via DevTools is scoped to its
# DevTools target and disappears on tab navigation/close; persistent mode
# alone does not extend that lifetime. Its real value is for hardware
# tokens / Google Password Manager flows where the credential lives in
# Chrome itself, not in DevTools.
# ---------------------------------------------------------------------------


_DEFAULT_PERSISTENT_DEBUG_PORT = 9876
_DEFAULT_PERSISTENT_USER_DATA_DIR = (
    pathlib.Path.home() / ".cache" / "octez-passkey-bridge"
)


def _is_chrome_running_on(port):
    """Return True if a Chrome with --remote-debugging-port=<port> is
    already responding on localhost. Used to decide whether to spawn a
    new Chrome or reuse an existing one."""
    try:
        with urllib.request.urlopen(
            f"http://127.0.0.1:{port}/json/version", timeout=1.0
        ) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return "Browser" in data
    except Exception:
        return False


def _spawn_persistent_chrome(user_data_dir, debug_port):
    """Launch Chrome with a sticky user-data-dir and remote-debugging
    port, detached from this Python process so it outlives the helper.
    Returns once the debug port responds or raises after a timeout."""
    candidates = [
        "google-chrome",
        "google-chrome-stable",
        "chromium",
        "chromium-browser",
        "microsoft-edge",
    ]
    chrome_bin = None
    for cand in candidates:
        try:
            subprocess.check_output(
                ["which", cand], stderr=subprocess.DEVNULL
            )
            chrome_bin = cand
            break
        except subprocess.CalledProcessError:
            continue
    if chrome_bin is None:
        raise RuntimeError(
            "browser-bridge --persistent: no Chrome / Chromium / Edge binary "
            "found in PATH"
        )
    user_data_dir = pathlib.Path(user_data_dir).expanduser().resolve()
    user_data_dir.mkdir(parents=True, exist_ok=True)
    argv = [
        chrome_bin,
        f"--user-data-dir={user_data_dir}",
        f"--remote-debugging-port={debug_port}",
        "--no-first-run",
        "--no-default-browser-check",
        # A blank starting tab. The bridge will navigate it (or open a
        # second tab) once the debug port comes up.
        "about:blank",
    ]
    print(
        f"  Spawning persistent Chrome:\n      {' '.join(argv)}\n",
        file=sys.stderr,
    )
    subprocess.Popen(
        argv,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    # Wait for the debug port to come up.
    deadline = time.time() + 15.0
    while time.time() < deadline:
        if _is_chrome_running_on(debug_port):
            return
        time.sleep(0.2)
    raise RuntimeError(
        f"browser-bridge --persistent: Chrome did not open the debug port "
        f"{debug_port} within 15s. If a previous Chrome instance is using a "
        f"different user-data-dir, close it or pick another --user-data-dir."
    )


def _open_url_via_cdp(debug_port, url):
    """Open [url] as a new tab in the Chrome listening on
    --remote-debugging-port=<debug_port>, using the HTTP-only side of
    the DevTools Protocol (no WebSocket dependency)."""
    req = urllib.request.Request(
        f"http://127.0.0.1:{debug_port}/json/new?{urllib.parse.quote(url)}",
        method="PUT",
    )
    try:
        with urllib.request.urlopen(req, timeout=5.0) as resp:
            resp.read()
            return True
    except Exception:
        # Older Chrome accepts GET on /json/new instead of PUT.
        try:
            with urllib.request.urlopen(
                f"http://127.0.0.1:{debug_port}/json/new?{urllib.parse.quote(url)}",
                timeout=5.0,
            ) as resp:
                resp.read()
                return True
        except Exception:
            return False


def _ensure_persistent_chrome_then_open(url, user_data_dir, debug_port):
    """If a Chrome with the given debug port is already running, reuse
    it; otherwise spawn one. Then open [url] as a new tab. Returns a
    short identifier string suitable for printing."""
    if not _is_chrome_running_on(debug_port):
        _spawn_persistent_chrome(user_data_dir, debug_port)
    if _open_url_via_cdp(debug_port, url):
        return f"persistent Chrome (debug port {debug_port})"
    raise RuntimeError(
        "browser-bridge --persistent: Chrome is running but rejected the "
        "open-tab request. Try closing it and re-running, or omit "
        "--persistent."
    )


def run_bridge(mode, query_extra, persistent=False, user_data_dir=None,
               debug_port=None, browser="auto"):
    """Start the localhost server, open the browser, wait for the
    page to POST a result, return the parsed result.

    [persistent]: if True, instead of webbrowser.open() (which spawns a
    fresh Chrome window per call), reuse a single Chrome process
    keyed off [user_data_dir] + [debug_port] so cookies / Google
    Password Manager / attached USB tokens persist across invocations.
    """
    port = _pick_free_port()
    query = {"_port": str(port), "_mode": mode, **query_extra}
    js = _JS_SIGN if mode == "sign" else _JS_REGISTER
    html = _build_html(js, query)
    _Bridge.page_html = html
    _Bridge.result_holder = []
    server = socketserver.TCPServer(("127.0.0.1", port), _Bridge)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    # WebAuthn rejects rpId values that are not valid "effective
    # domains" — IP addresses (including 127.0.0.1) raise
    # SecurityError ("This is an invalid domain."). Browsers carve
    # out the literal string "localhost" as a secure-context
    # exception for development, so we serve the URL with the
    # localhost hostname (which still resolves to 127.0.0.1 where
    # the server is bound). [window.location.hostname] then becomes
    # "localhost" and rp.id passes the effective-domain check.
    url = f"http://localhost:{port}/?" + urllib.parse.urlencode(
        {k: v for k, v in query.items() if not k.startswith("_")}
    )
    if persistent:
        if browser not in ("auto", "chrome"):
            raise SystemExit(
                "browser-bridge: --persistent only supports Chrome (the "
                "DevTools Protocol it uses to attach new tabs is "
                f"Chrome-specific); got --browser={browser!r}."
            )
        launched = _ensure_persistent_chrome_then_open(
            url,
            user_data_dir or _DEFAULT_PERSISTENT_USER_DATA_DIR,
            debug_port or _DEFAULT_PERSISTENT_DEBUG_PORT,
        )
    else:
        launched = _try_launch_browser(url, browser)
    print(
        "\n"
        + "=" * 70
        + "\n"
        + "  browser-bridge: open this URL in a WebAuthn-capable browser:\n"
        + f"\n      {url}\n\n"
        + (
            f"  (Reused: {launched})\n\n"
            if persistent
            else "  Recommended: Chrome / Chromium / Edge with DevTools open\n"
            + "  (F12) → ⋮ menu → More tools → WebAuthn → Enable virtual\n"
            + "  authenticator environment, then 'Add'.\n\n"
            + (
                "  Firefox: requires `security.webauthn.enable_softtoken`\n"
                "  set to `true` in about:config (or a hardware token).\n\n"
                if launched is None or "firefox" in (launched or "").lower()
                else f"  (Auto-launched: {launched})\n\n"
            )
        )
        + "  Waiting for the browser to complete the WebAuthn prompt...\n"
        + "=" * 70,
        file=sys.stderr,
    )
    while not _Bridge.result_holder:
        # Don't busy-wait too tightly; the user has up to 60s to
        # complete the prompt.
        threading.Event().wait(0.2)
    server.shutdown()
    server.server_close()
    return _Bridge.result_holder[0]


# ---------------------------------------------------------------------------
# Subcommands.
# ---------------------------------------------------------------------------


def cmd_sign(persistent=False, user_data_dir=None, debug_port=None,
             browser="auto"):
    request = json.loads(sys.stdin.read())
    if request.get("kind") != "sign":
        raise SystemExit(
            f"browser-bridge: unsupported request kind {request.get('kind')!r}"
        )
    result = run_bridge(
        "sign",
        {
            "challenge": request["challenge"],
            "credential_id": request["credential_id"],
            "rp_id": request["rp_id"],
        },
        persistent=persistent,
        user_data_dir=user_data_dir,
        debug_port=debug_port,
        browser=browser,
    )
    if result.get("kind") == "error":
        raise SystemExit(f"browser-bridge: {result['message']}")
    auth_data = _b64url_decode_to_bytes(result["authenticator_data"])
    client_data = _b64url_decode_to_bytes(result["client_data_json"])
    signature_raw = _der_to_raw_64(result["signature_der"])
    response = {
        "authenticator_data": auth_data.hex(),
        "client_data_json": client_data.hex(),
        "signature": signature_raw.hex(),
    }
    sys.stdout.write(json.dumps(response))


def cmd_register(alias, rp_id, persistent=False, user_data_dir=None,
                 debug_port=None, browser="auto"):
    challenge = base64.urlsafe_b64encode(os.urandom(32)).decode().rstrip("=")
    result = run_bridge(
        "register",
        {
            "challenge": challenge,
            "rp_id": rp_id,
            "user_name": alias,
        },
        persistent=persistent,
        user_data_dir=user_data_dir,
        debug_port=debug_port,
        browser=browser,
    )
    if result.get("kind") == "error":
        raise SystemExit(f"browser-bridge: {result['message']}")
    cred_id = _b64url_decode_to_bytes(result["credential_id"])
    # `getPublicKey()` returns SPKI DER for ES256: OID + EC point.
    # The actual P-256 public key (compressed-or-uncompressed) is
    # embedded in the bit string. For the SPKI-DER → b58 conversion
    # we need to extract the EC point. The SPKI structure is fixed
    # for ES256 so we can find the 0x04 || X(32) || Y(32) suffix.
    spki = _b64url_decode_to_bytes(result["public_key_cose"])
    idx = spki.find(b"\x04", -65)
    if idx < 0 or len(spki) - idx != 65:
        raise SystemExit(
            "browser-bridge: SPKI DER did not have an uncompressed P-256 "
            "EC point at the tail"
        )
    x = spki[idx + 1 : idx + 33]
    y_int = int.from_bytes(spki[idx + 33 : idx + 65], "big")
    prefix = b"\x02" if (y_int % 2 == 0) else b"\x03"
    compressed = prefix + x
    pk_b58 = _mock.base58check(_mock.P2PK_PREFIX, compressed)
    response = {
        "credential_id": cred_id.hex(),
        "public_key": pk_b58,
    }
    sys.stdout.write(json.dumps(response))


def main(argv):
    p = argparse.ArgumentParser()
    p.add_argument(
        "--register-alias",
        help="Run in register mode: create a new credential and print "
        "{credential_id, public_key} JSON. When omitted, the helper "
        "reads a sign request on stdin.",
    )
    p.add_argument(
        "--rp-id",
        default="octez-client",
        help="WebAuthn relying-party identifier. Default: octez-client.",
    )
    p.add_argument(
        "--persistent",
        action="store_true",
        help="Reuse a single Chrome instance across helper invocations "
        "by spawning it with a sticky --user-data-dir and "
        "--remote-debugging-port; subsequent calls open new tabs in "
        "that same Chrome via the DevTools Protocol. Useful to keep "
        "Google Password Manager sign-in / attached USB tokens / "
        "manually-enabled DevTools Virtual Authenticators alive across "
        "the [passkey-register] → [transfer] sequence. Chrome stays "
        "running after the helper exits; close it manually when done "
        "(or rely on shutdown to clean up).",
    )
    p.add_argument(
        "--user-data-dir",
        default=None,
        help=(
            "Directory for the persistent Chrome profile. Default: "
            f"{_DEFAULT_PERSISTENT_USER_DATA_DIR}. Only used with "
            "--persistent."
        ),
    )
    p.add_argument(
        "--debug-port",
        type=int,
        default=None,
        help=(
            "Chrome --remote-debugging-port for persistent mode. Default: "
            f"{_DEFAULT_PERSISTENT_DEBUG_PORT}. Only used with --persistent."
        ),
    )
    p.add_argument(
        "--browser",
        default="auto",
        help=(
            "Which browser to launch. 'auto' (default) prefers Chrome / "
            "Chromium / Edge for best DevTools-WebAuthn support; 'chrome' "
            "forces Chrome-family; 'firefox' forces Firefox (pair with the "
            "[security.webauth.webauthn_enable_softtoken] about:config "
            "flag for headless software-token signing); any other value is "
            "passed to webbrowser.get() as a literal command/path. "
            "Incompatible with --persistent (Chrome-only)."
        ),
    )
    args = p.parse_args(argv)
    if args.register_alias is not None:
        cmd_register(
            args.register_alias,
            args.rp_id,
            persistent=args.persistent,
            user_data_dir=args.user_data_dir,
            debug_port=args.debug_port,
            browser=args.browser,
        )
    else:
        cmd_sign(
            persistent=args.persistent,
            user_data_dir=args.user_data_dir,
            debug_port=args.debug_port,
            browser=args.browser,
        )


if __name__ == "__main__":
    main(sys.argv[1:])
