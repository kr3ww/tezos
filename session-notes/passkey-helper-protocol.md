# Passkey-helper subprocess protocol

Companion to `passkey-client-integration.md`. Documents the
subprocess JSON protocol that lets `octez-client` delegate WebAuthn
assertions to an external authenticator (browser bridge, hardware
token, mock test helper) without bringing FFI bindings or
platform-specific code into the client itself.

## Why a subprocess protocol

The earlier `--passkey-alias` flow only worked when the wallet held a
P-256 secret key the client could read directly. That covers the
simulated / test case, but a real authenticator never exposes the
secret key — it only signs on demand. The four realistic ways to
reach a real authenticator are:

1. **libfido2 FFI bindings** in OCaml (USB-HID hardware tokens only).
2. **OS-specific APIs** (TouchID via macOS Security framework,
   Windows WebAuthn API, …).
3. **Browser bridge** — a localhost HTML page that calls
   `navigator.credentials.{create, get}`, talks to whatever
   authenticator the browser knows how to reach (platform, USB,
   password-manager, phone-as-authenticator).
4. **External helper subprocess** — the client shells out to an
   arbitrary command that implements the WebAuthn assertion.

(1) and (2) are large, platform-specific commitments. (3) gives the
broadest coverage but requires bundling an HTTP server + HTML/JS into
the client. (4) is the smallest possible interface: the client knows
nothing about WebAuthn transports — it just runs a child process and
parses JSON. Helpers can target any of (1), (2), (3), or anything
else, without changes to the client.

We picked (4). The browser-bridge demo we want for "real WebAuthn"
testing is an *implementation* of the subprocess protocol, not a
new code path inside the client.

## Wire protocol

The helper is invoked as a child process. Two modes, distinguished by
the absence (sign) or presence (register) of a CLI flag:

### Sign mode (default)

Inputs:
- `--passkey-helper <command>` on the parent client
- A JSON request on the helper's **stdin**:

  ```json
  {
    "kind": "sign",
    "challenge":     "<base64url(op_digest), no padding>",
    "credential_id": "<hex>",
    "rp_id":         "octez-client",
    "origin":        "https://octez-client"
  }
  ```

Output: a JSON response on the helper's **stdout**:

```json
{
  "authenticator_data": "<hex of WebAuthn authenticatorData>",
  "client_data_json":   "<hex of clientDataJSON bytes>",
  "signature":          "<hex of raw 64-byte ECDSA-P256 r||s>"
}
```

Behaviour the helper guarantees:
- The `clientDataJSON` it returns has its `challenge` field equal to
  the `challenge` from the request (the contract verifies this
  against the protocol-supplied `op_digest_b64`).
- The `signature` is a raw 64-byte ECDSA-P256 signature over
  `SHA-256(authenticator_data || SHA-256(client_data_json))` (the
  client converts DER→raw if its underlying authenticator emits DER).
- Exit code 0 on success; non-zero (or malformed JSON) aborts the
  client with `Passkey_helper: …` error.

### Register mode

Inputs:
- The helper is invoked with `--register-alias <alias>` appended to
  its command line. **No stdin.**

Output: a JSON response on stdout:

```json
{
  "credential_id": "<hex of WebAuthn credentialId>",
  "public_key":    "p2pk..."
}
```

The `public_key` is the credential's P-256 public key already
encoded in Tezos `p2pk...` base58check form (the helper does the
COSE/SPKI → b58 conversion). The credential is created with the
ES256 algorithm (COSE -7).

## Reference helpers shipped in `scripts/passkey/`

### `mock-helper.py` — local test authenticator

A test-only Python helper that stores a P-256 keypair in a file and
signs WebAuthn-shaped digests on demand. Two modes:

- `--init`: generate (or load) a keypair, persist it to `--keyfile`
  (32 raw bytes or PKCS8 PEM are both accepted), print the public
  key on stdout as `p2pk...`. Used by tests to mint a deterministic
  credential.
- (default): read a sign request on stdin, sign, print response.

Used by `tezt/tests/authenticator_contract.ml`'s
`test_passkey_transfer_via_subprocess_helper` scenario to exercise
the full subprocess path on CI without a browser. The Tezt fixture
seeds the helper's keyfile with the same secret key it imports into
the client wallet, so the existing `set keys for` admin command can
register the passkey's public key in the source's authenticator KT1.

Dependencies: Python 3, `cryptography` (Python's stdlib equivalent;
installed via `pip install cryptography`).

### `browser-bridge.py` — real-WebAuthn bridge

Implements the protocol by spawning a localhost HTTP server, opening
the user's default browser at it, and serving a small HTML/JS page
that calls `navigator.credentials.{create, get}`. The page POSTs the
WebAuthn assertion back; the helper transcodes (DER signature →
raw 64-byte, base64url → hex, SPKI DER public key → Tezos b58) and
emits the response on stdout.

Reaches anything WebAuthn-capable the browser knows: TouchID,
Windows Hello, Android biometrics, USB/NFC tokens (YubiKey, etc.),
password-manager-stored passkeys (1Password, Bitwarden), and most
importantly for prototyping — Chrome DevTools' built-in
**Virtual Authenticator** (DevTools → three-dot menu → More tools →
WebAuthn → Enable). This lets every passkey-feature developer
exercise the full ES256 flow without owning any hardware.

Manual demo flow:

```bash
# 1. Register a credential. Opens a browser tab; tap your
#    authenticator (or the virtual one in DevTools).
octez-client passkey-register myalias \
  --helper "python3 scripts/passkey/browser-bridge.py"
# Prints credential_id, public_key, and copy-paste instructions.

# 2. Wire the public key into the wallet and the source's KT1
#    (commands from the printed instructions).

# 3. Transfer authenticated by the passkey:
octez-client transfer 1 from <src> to <dst> \
  --passkey-helper "python3 scripts/passkey/browser-bridge.py" \
  --passkey-credential-id <hex from step 1>
```

Dependencies: Python 3 stdlib only (uses `http.server`, `webbrowser`,
`json`, `urllib`). The COSE / SPKI / DER unmarshalling is hand-coded
in ~40 lines because we don't want to bring `python-fido2` in just
for two parsers.

## Client-side wiring

`Injection.Passkey_helper` (in
`src/proto_alpha/lib_client/injection.ml`) is a small module that:

- defines the request/response Data_encodings;
- runs the helper via `Lwt_process.open_process`;
- maps non-zero exits or malformed JSON to a friendly
  `cctxt#error`.

Two entry points:

- `build_passkey_envelope_via_helper`: invokes sign mode, hands the
  triple to the shared `pack_passkey_envelope` tail, returns the
  Passkey wire envelope. Wired to `--passkey-helper` +
  `--passkey-credential-id` on `transfer`.
- `Passkey_helper.invoke_register`: invokes register mode and
  returns the parsed `{credential_id_hex, public_key_b58}` for the
  `octez-client passkey-register` command to print.

The client treats the helper as a black box: it has no opinion on
where the secret key lives, how the user is prompted, or what
transport the authenticator uses. The only contract is the JSON
schema above.

## Tests

`tezt/tests/authenticator_contract.ml`:

- `test_passkey_transfer_via_subprocess_helper` — fresh tz1, fresh
  P-256 keypair, helper-keyfile seeded from the wallet's sk, KT1
  default key set to the passkey, transfer signed via
  `python3 scripts/passkey/mock-helper.py`. Asserts counter
  advances. Pure CI: no browser, no hardware.

The pre-existing scenarios (`test_passkey_transfer_via_client`, the
four view-direct passkey scenarios) are unaffected — they test the
in-wallet signing path or the view directly.

## Production-grade gaps

1. The helper command is tokenized by whitespace splitting; full
   shell features (quoting, env-var expansion) aren't supported.
   Adequate for the prototype's `python3 …` invocations.
2. Only the `unencrypted:` scheme works for the in-wallet
   `--passkey-alias` fallback path; the helper-subprocess path
   sidesteps this entirely (the secret never touches the wallet).
3. The browser-bridge's COSE / SPKI / DER decoders are minimal — a
   production implementation would use a proper CBOR parser and
   ASN.1 library rather than scanning for byte-string markers.
4. The helper protocol does not currently carry a session id or
   replay-protection nonce between the client and helper; a
   compromised helper could refuse to sign or sign for the wrong
   challenge (the contract's binding check still catches the
   latter, so the worst case is a failed transfer, not a hijack).
5. The `octez-client passkey-register` command does NOT yet write
   the registered public key into the wallet or stash the
   credentialId in a sidecar file. It prints copy-paste
   instructions for the user to do those steps manually. Automatic
   wallet integration is the natural follow-up; the protocol
   doesn't need to change for it.
