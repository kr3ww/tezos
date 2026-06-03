# Passkey E2E demo — sandbox walkthrough (mock helper)

End-to-end recipe for the authenticator-contract PoC's passkey flow,
using `scripts/passkey/mock-helper.py` so the passkey's secret key
lives in a tempfile and the whole loop runs without a browser,
hardware token, or platform authenticator. This is the path the Tezt
suite's `test_passkey_transfer_via_subprocess_helper` exercises in CI.

## 0. Prerequisites

- A built Octez tree on `eugenz@tzx-poc-from-diane` (or any branch
  with the authenticator-contract PoC and Phase 12 multi-passkey
  support).
- `python3` with the `cryptography` package
  (`pip install cryptography`).
- A running sandbox node and a client pointed at it. The standard
  bring-up:

  ```bash
  ./src/bin_node/octez-sandboxed-node.sh 1 --connections 0 &
  eval "$(./src/bin_client/octez-init-sandboxed-client.sh 1)"
  octez-activate-alpha    # alias defined by init-sandboxed-client.sh
  ```

  `octez-sandboxed-node.sh` boots the node on RPC port 18731;
  `init-sandboxed-client.sh` exports the matching client config and
  seeds the `bootstrap1`–`bootstrap5` accounts; `octez-activate-alpha`
  is the shell alias that runs the activation block (without it the
  node has no protocol and `octez-client` calls fail with a chain-not-
  ready error). Subsequent `octez-client` calls in the same shell talk
  to that node.

## 1. Set up the helper

```bash
KEYFILE=$(mktemp /tmp/passkey-XXXX.key)
HELPER="python3 scripts/passkey/mock-helper.py --keyfile $KEYFILE"
```

The helper creates `$KEYFILE` (PKCS8 PEM) on the first call that
needs the keypair and reuses it on every subsequent call. Same
keyfile across `passkey-register` and `transfer` → same credential.

## 2. Create alice and reveal her

```bash
octez-client gen keys alice
octez-client transfer 100 from bootstrap1 to alice --burn-cap 1
# in another terminal:
octez-client bake for --minimal-timestamp
octez-client reveal key for alice
# in another terminal:
octez-client bake for --minimal-timestamp
```

Reveal triggers the protocol to auto-originate alice's authenticator
KT1 with her manager pkh under the reserved name `default`.

## 3. Register a passkey

```bash
octez-client passkey-register alice-passkey --helper "$HELPER"
```

Prints something like:

```
Registered passkey "alice-passkey":
  credential_id : 0x4e2c6c…
  public_key    : p2pk6789…
```

Save the `credential_id` and `public_key` for the next steps.

## 4. Wire the passkey into alice's authenticator KT1

```
octez-client import public key alice-passkey unencrypted:p2pk6789…
```

Two flavours, depending on whether you want a *single* passkey or
*multi*-passkey co-existence.

### 4a. Single-passkey (replace alice's manager key as the default)

```bash
octez-client set keys for alice to default:alice-passkey
octez-client bake for --minimal-timestamp
```

Now alice's manager key cannot authenticate her — only the passkey
can. (`set keys for` only needs the public key in the wallet; the
secret key never leaves the helper.)

### 4b. Multi-passkey (add alongside the existing default)

```bash
octez-client add key passkey1:alice-passkey for alice --burn-cap 1
# in another terminal:
octez-client bake for --minimal-timestamp
```

Alice's KT1 now has both `default` (her tz1 manager key) and
`passkey1` (the passkey). Either can authenticate manager ops,
selected per-op via `--key-name`.

## 5. Verify the keyring

```bash
PKH=$(octez-client show address alice 2>/dev/null | awk '/^Hash:/ {print $2}')
octez-client rpc get \
  /chains/main/blocks/head/context/contracts/$PKH/authenticator_keys
```

Returns the decoded list, e.g. for the multi-passkey case:

```json
[ { "name": "default",  "public_key": "edpk…" },
  { "name": "passkey1", "public_key": "p2pk6789…" } ]
```

The same data is available via `octez-client list keys for <src>` as a more user-friendly alternative to the raw RPC.

## 6. Transfer signed by the passkey

### 6a. Single-passkey path (continuation of 4a)

```bash
octez-client transfer 10 from alice to bootstrap2 \
  --passkey-helper "$HELPER" \
  --passkey-credential-id 0x4e2c6c… \
  --fee 0.0025
octez-client bake for --minimal-timestamp
```

No `--key-name` needed: the contract looks up `default`, which is now
the passkey.

### 6b. Multi-passkey path (continuation of 4b)

```bash
octez-client transfer 10 from alice to bootstrap2 \
  --passkey-helper "$HELPER" \
  --passkey-credential-id 0x4e2c6c… \
  --key-name passkey1 \
  --fee 0.0025
octez-client bake for --minimal-timestamp
```

`--key-name passkey1` selects the passkey entry in alice's KT1
storage; without it, the contract would look up `default` (alice's
tz1 manager key) and ECDSA verify of the passkey signature would
fail with `authenticator: bad_passkey`.

## 7. Confirm the transfer landed

The most user-friendly check is the destination's balance:

```bash
octez-client get balance for bootstrap2
```

Should be ~10 tez higher than before the transfer (modulo any prior
test transfers in the same sandbox).

Alternative checks if you want finer detail:

```bash
# alice's counter — bumps by 1 per accepted manager op.
octez-client rpc get \
  /chains/main/blocks/head/context/contracts/$PKH/counter
```

```bash
# Inspect the signed op the node accepted (see "Confirming the
# passkey actually signed" below for why this matters).
octez-client rpc get /chains/main/blocks/head/operations/3
```

## Confirming the passkey actually signed (not the default key)

Yes, you can tell from outside. The op_signature is part of every
manager-op's published metadata, and its wire tag distinguishes the
three arms:

| Arm              | Prefix tag | What it means |
|------------------|------------|---------------|
| `Signature_alone` | `0xff`     | Plain Tezos signature; the contract resolves the registered pk under the reserved `default` name. |
| `For_auth`        | `0xfe`     | Plain Tezos signature carrying an explicit `name` string. |
| `Passkey`         | `0xfd`     | WebAuthn / FIDO2 envelope; the registered pk is looked up under the `name` field PACKed inside the envelope. |

So the binary form of an operation tells an explorer or RPC consumer
which path was taken. Observable in a few ways:

1. **JSON view of the operation** (the easiest):

   ```bash
   octez-client rpc get /chains/main/blocks/head/operations/3
   ```

   The transfer's `signature` (or, on this branch, the
   `op_signature` field on the manager op) renders the `Passkey`
   arm as `{"passkey": "0x03..."}`; the leading `03` byte after the
   `0x` is the envelope's scheme tag, and the rest is the
   PACK-encoded `(name, ad, cd, sig, off)` 5-tuple.

2. **Decoding the envelope.** The bytes after the `0x03` start with
   the PACK marker `0x05` followed by canonical Micheline. Feed it
   into `octez-codec decode 023-PtTALL...alpha.script.expr from <hex>`
   and the name field appears as a string at the head of the tuple.
   Any explorer that already understands PACK can do the same.

3. **Direct counter-check.** If alice's KT1 holds *only* a passkey
   under `default` (single-passkey case 4a), her wallet's manager
   secret key is no longer authoritative — try signing the same
   transfer without `--passkey-helper`, and the transfer will fail
   the view's verification step (the recorded `default` key is
   `p2pk…`, not the wallet's `edpk…`). This isn't an external view,
   but it's the strongest in-system proof that authentication
   reaches the contract rather than short-circuiting around it.

Note the limit: in the *single*-passkey case where the passkey is
itself the `default` entry (4a), "the default key signed" and "the
passkey signed" describe the same key. The wire-tag distinction only
buys you new information in the multi-passkey case (or when the
default and the passkey co-exist).

## Common gotchas

- **Baker rejects the default fee.** "The proposed fee (ꜩ0.001…) are
  lower than the fee that baker expects (ꜩ0.002…)" — the passkey
  envelope is bigger than a plain Ed25519 signature, so the
  size-derived fee on a fresh sandbox can dip below the baker's
  minimum. Pass `--fee 0.0025` (or any value above the threshold).
- **`Unknown secret key for tz3…`** when running `transfer from
  alice-passkey`. The `from` argument must be the source tz1
  (alice), not the passkey alias. The passkey alias is just a
  wallet-imported *public* key — `--passkey-helper` does the
  signing, `from` only names the operation source.
- **`authenticator: bad_passkey`** in a multi-passkey setup. You
  added the passkey under a non-default name but didn't pass
  `--key-name`, so the contract looked up `default` (alice's tz1
  manager key) and the ECDSA verify failed. Either rename the entry
  to `default` (4a flavour) or pass `--key-name <your-name>` (4b).
- **`authenticator: passkey_unknown_key_name`** during transfer.
  `--key-name` selects an entry that doesn't exist in storage.
  Cross-check with the `authenticator_keys` RPC.
- **For_auth (Tezos-native multi-key) — wallet alias and storage
  name MUST match.** When you sign a non-passkey op with `--key-name X`,
  the client uses `X` for two unrelated lookups at once: a
  `Client_keys.Public_key_hash.find` against the wallet (to fetch the
  signing sk) *and* a verbatim string match against the contract's
  `keys` list (to find the registered pk to verify against). The
  `add key NAME:ALIAS for SRC` command lets you give them different
  names at registration time, but at sign time the For_auth path
  collapses both into the single `--key-name` argument — so they
  have to be identical strings. Symptoms when they aren't:
    - `--key-name <storage-name>` → `no public key hash alias named
      <storage-name>` (wallet lookup fails).
    - `--key-name <wallet-alias>` → `authenticator: unknown_key_name`
      (contract storage lookup fails — the wallet alias isn't a
      registered name).
  Workaround for the prototype: re-do the registration with matching
  names, e.g.
  ```bash
  octez-client gen keys mlsig -s mldsa44
  octez-client add key mlsig:mlsig for alice --burn-cap 1
  octez-client bake for --minimal-timestamp
  octez-client transfer 10 from alice to bootstrap4 \
    --key-name mlsig --fee 0.006
  ```
  The passkey path doesn't have this wart — there the wallet doesn't
  hold the secret key (the helper does), so `--key-name` is a pure
  storage-side selector and the `add key passkey1:my-passkey for src`
  pattern works as printed. Cleaner long-term fix: split into a
  separate flag (e.g. `--storage-name`) or a `<wallet>:<storage>`
  syntax on `--key-name`. Tracked as a follow-up.

## What this exercises end-to-end

1. **Crypto stack.** Raw Hacl P-256 sign in the helper; the
   `verify_passkey` primitive in `lib_crypto` (no Blake2b wrap);
   the protocol-environment-V17-exposed `verify_passkey`; the
   `CHECK_PASSKEY` Michelson opcode in the alpha protocol.
2. **Wire format.** The op_signature `Passkey of bytes` arm with
   prefix tag `0xfd`; the `0x03 || PACK((name, ad, cd, sig, off))`
   envelope; round-trip through binary and JSON encodings.
3. **View ABI.** Passing `(unsigned, op_digest, op_digest_b64,
   envelope)` to the authenticator KT1's `%authenticate_manager`
   view; tag-byte dispatch (0x01/0x02/0x03); challenge-binding
   check (`"challenge":"` literal at offset−13 + base64url match
   against `op_digest_b64`).
4. **Client plumbing.** `--passkey-helper` spawning the subprocess;
   `--passkey-credential-id` flowing through; `--key-name` selecting
   the lookup name; the JSON-over-stdio register and sign protocols;
   wallet-resolution skip on the passkey path so `--key-name` is a
   pure protocol-name selector.
5. **Plugin RPC.** `…/contracts/<pkh>/authenticator_keys` returning
   the decoded `[{name, public_key}, …]` list, server-side decoded.

## Variants worth trying once the basic flow works

- **Two passkeys, one transfer per name.** After 4b, register
  another passkey (`passkey-register alice-passkey-2 …`),
  `add key passkey2:alice-passkey-2 for alice`, and run two
  transfers — one with `--key-name passkey1`, one with
  `--key-name passkey2`. Confirms the lookup is name-honoured rather
  than first-match.
- **Negative case.** Sign with the passkey but pass a `--key-name`
  that points at a different registered key (e.g. `default`,
  alice's tz1 manager key). Expect `authenticator: bad_passkey`
  from the FAILWITH inside the view.
- **Browser-bridge demo.** Drop `mock-helper.py` for
  `browser-bridge.py --persistent` (Chrome with a USB FIDO2 token
  plugged in) — every other step is identical. Linux without a
  hardware token currently can't drive this end-to-end through the
  browser; mock-helper is the deterministic path on bare Linux.
