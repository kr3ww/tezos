# Stateful Addresses PoC — showcase

**One idea:** an implicit account's manager authorization stops being "one
fixed key" and becomes a small, account-owned **KeyRing** (a closed Michelson
"authenticator"). The address survives arbitrary key changes; the protocol only
verifies signatures against keys currently enrolled.

Branch `eugenz@tzx-poc-from-diane`, on top of !21555. Spec:
`session-notes/stateful-addresses-v1-draft.md` (v1),
`stateful-addresses-v2-counterfactual-addresses.md` (v2).

---

## 1. Capabilities

| Capability | What it unlocks | Where to look |
|---|---|---|
| **Multi-key KeyRing** on any account | add/remove/rotate signing keys, same address forever | `contracts/authenticator.tz` (v1 template) |
| **PQ migration — tz5 / Mldsa44 (US-2)** | add a post-quantum key to a tz1, sign with either, retire the tz1 | `test_authenticator_mldsa44_source.ml` |
| **Native passkeys — WebAuthn/P-256 (US-3)** | sign with face/touch; multi-device; recover via a 2nd key | `CHECK_PASSKEY` instr; sandbox below |
| **tzx counterfactual addresses (v2)** | address derived from the *auth policy*, computable off-chain before the account exists (CREATE2-style) | `test_tzx_triage.ml` |

### Where it's tested
- **Tezt (e2e, real node+client):** `tezt/tests/authenticator_contract.ml` — ~50
  scenarios. Highlights: `tzx account lifecycle`, `add_key, then transfer
  authorised by new key`, the passkey transfer via subprocess helper, the tz5
  retirement scenarios.
- **Unit/integration:** `src/proto_alpha/lib_protocol/test/integration/operations/`
  — `test_tzx_triage.ml` (8 tzx cases), `test_authenticator_*.ml`,
  `test_reveal.ml`.
- **Sandbox (passkey, no browser/hardware needed):**
  `session-notes/passkey-e2e-sandbox-walkthrough.md` +
  `scripts/passkey/mock-helper.py`.

### Live demo (mockup) — tzx end-to-end

```bash
C="octez-client --mode mockup --base-dir /tmp/d"
$C create mockup
$C gen keys k1
# address exists BEFORE the account does — pure off-chain hash:
$C compute tzx address from keys default:k1 --salt 00ff      # -> tzx1…
$C transfer 10 from bootstrap1 to <tzx> --burn-cap 0.1       # pre-fund
$C init tzx account acct with keys default:k1 --salt 00ff     # commit it
$C transfer 1 from acct to bootstrap2                         # it now operates itself
$C gen keys k2
$C add key k2:k2 for acct                                     # rotate keys, same address
$C list keys for acct                                         # the ring: default + k2
$C rpc get /chains/main/blocks/head/context/contracts/<tzx>/authenticator_keys   # same, raw RPC
$C remove key default from acct
```

### Live demo — passkeys end-to-end (real YubiKey)

**Passkeys in 30 seconds.** A passkey is a public/private keypair created and
held *inside* an authenticator device (phone secure-enclave, laptop TPM, or a
hardware token like a YubiKey). The **private key never leaves the device** and
is unextractable; you use it by asking the device to sign, which it does only
after a local user gesture (touch / face / PIN). Registration ("make me a key")
returns two things: the **public key** (which we enrol in the ring, just like
any other pk) and a **credential_id** — an opaque handle the device hands back
so you can later say "sign with *that* key", since the device may hold many and
the secret itself is never named. So there is no "key file": signing means
handing the device the bytes to sign plus the credential_id, and getting back a
signature. The keypair here is ECDSA over P-256 (WebAuthn's ES256), which is
why the protocol can verify it natively.

Same authenticator contract, but the signing key now lives on a real YubiKey
instead of a tempfile. A small helper script (`scripts/passkey/yubikey-helper.py`)
talks to the token and the protocol verifier (`P256.verify_passkey`) just checks
the signature, so a touch is all that's needed — no PIN, no browser. Each
register/sign **blinks the key — touch the gold disc to authorise**. Full recipe
+ gotchas: `session-notes/passkey-e2e-sandbox-walkthrough.md`.

```bash
# Sandbox bring-up (node + client + activate-alpha): walkthrough §0.
B="octez-client bake for --minimal-timestamp"        # baking alias (other terminal)
H="python3 scripts/passkey/yubikey-helper.py"        # secret never leaves the token

octez-client gen keys alice
octez-client transfer 100 from bootstrap1 to alice --burn-cap 1 && $B
octez-client reveal key for alice && $B              # auto-originates alice's authenticator, key `default`

octez-client passkey-register alice-pk --helper "$H" # *touch* -> {credential_id, public_key}
#   -> public_key    p2pk66Kp1aZuvPaAFFefrGZ4ECJsy3w3YAPTXZ5jQ7SbLmpFEFhWZmn
#   -> credential_id 0x7ce6afc2…d7a21bad   (a real ES256 credential on the token)

octez-client import public key alice-pk unencrypted:p2pk66Kp1aZuvPaAFFefrGZ4ECJsy3w3YAPTXZ5jQ7SbLmpFEFhWZmn
octez-client add key passkey1:alice-pk for alice --burn-cap 1 && $B   # ring: default + passkey1

# A transfer authorised by a YubiKey touch — not alice's tz1 key.
# Signature flags reused below, so name them once:
PK='--passkey-helper '"$H"' --passkey-credential-id 0x7ce6afc2…d7a21bad --key-name passkey1'

# (1) VERIFY ONLY: --dry-run signs (touch) and asks the node to validate —
#     this is where CHECK_PASSKEY runs — but nothing is baked / committed.
octez-client transfer 10 from alice to bootstrap2 $PK --fee 0.0025 --dry-run
#   -> "This simulation succeeded" *touch*  => the passkey signature checked out

# (2) FOR REAL: same op, now included in a block.
octez-client transfer 10 from alice to bootstrap2 $PK --fee 0.0025 && $B   # *touch*
octez-client get balance for bootstrap2              # +10 ꜩ — signed by the token

# (3) NEGATIVE: drop --key-name, so the contract verifies the passkey
#     assertion against `default` (alice's tz1) instead of passkey1.
octez-client transfer 10 from alice to bootstrap2 \
  --passkey-helper "$H" --passkey-credential-id 0x7ce6afc2…d7a21bad --fee 0.0025
#   -> rejected: "authenticator: bad_passkey"  => the check really gates
```

The accepted op's `op_signature` carries the `Passkey` arm (wire tag
`0xfd`); `CHECK_PASSKEY` ECDSA-verifies the WebAuthn assertion the YubiKey
produced — at *validation* time (step 1), so a bad signature never reaches a
block (step 3). Swap the `add key`/`--key-name` pair for `set keys for alice to
default:alice-pk` to make the token alice's *only* authoriser.

### New surface — `octez-client` commands & RPCs

Two new RPCs, both under `…/context/contracts/<addr>/`:

| RPC | Returns |
|---|---|
| `authenticator_keys` | the decoded ring `[(name, public_key)]` (or null) — what `list keys for` wraps |
| `authenticator_contract` | sentinel: non-null iff an authenticator is installed — an "is this account stateful?" probe | ??

New client commands (everything below is added by the PoC; ✓ = shown above):

| Command | Purpose | Demo |
|---|---|---|
| `compute tzx address from keys … [--salt]` | derive a tzx address off-chain (no node) | tzx ✓ |
| `init tzx account <a> with keys … [--salt] [--signing-key]` | commit the tzx account (v2) | tzx ✓ |
| `set keys for <a> to <name>:<key> …` | replace the whole ring | passkey (noted) |
| `add key <name>:<key> for <a>` | append a ring entry | both ✓ |
| `remove key <name> from <a>` | drop a ring entry | tzx ✓ |
| `list keys for <a>` | print the ring | tzx ✓ |
| `passkey-register <pk-alias> [--helper]` | enrol a WebAuthn credential, get its pk + credential-id | passkey ✓ |
| `transfer … --key-name <name>` | sign with a named ring key (any manager op) | passkey ✓ |
| `transfer … --passkey-helper / --passkey-credential-id` | sign via a passkey helper | passkey ✓ |

---

## 2. Key changes & design decisions

### a. Account identity is abstract — and now has two classes
`Account_hash` (in `lib_crypto`, exposed through protocol-env V17) is the
account identifier. It *was* just a public-key-hash; v2 makes it a sum.
```ocaml
(* src/lib_crypto/account_hash.ml *)
type t = Pkh of Signature.public_key_hash | Tzx of Tzx_hash.t
```
**Why it matters:** `Contract_repr.Implicit` and the manager-op `source` carry
this type (from !21555), so a `tzx` account is a *first-class account* —
balance, counter, fees — not a special case. The pkh wire encoding is unchanged
(tzx is a new tag), so existing accounts/tooling are untouched.

### b. The authenticator lives at the account's own address
```ocaml
(* Storage.Authenticator — keyed by the account id *)
module Code    : ... with type value = Script_repr.lazy_expr   (* the template *)
module Storage : ... with type value = Script_repr.lazy_expr   (* the keyring  *)
```
The template is registered **once** as a global constant at activation
(`KEY_RING_V1_HASH`); each account stores a ~50-byte `(constant "<hash>")`
reference, not a 4 KiB copy. No new storage layer, no KT1 indirection.

### c. One signature *envelope*, three shapes
```ocaml
(* operation_repr.mli — what travels in the manager-op signature slot *)
type op_signature =
  | Signature_alone of Signature.t   (* legacy: 1-key accounts, unchanged bytes *)
  | For_auth of string               (* "multiple_keys.<name>.<sig>" — multi-key *)
  | Passkey of bytes                 (* opaque WebAuthn assertion (P-256) *)
```
**Decision:** the legacy single-signature envelope is byte-identical to today's,
so single-key accounts and old wallets keep working forever; multi-key/passkey
accounts opt into the richer envelopes.

### d. v2 — counterfactual `tzx` address (CREATE2 analogue)
The address *is* the commitment to its authentication policy:
```
tzx = Blake2b-20( KEY_RING_V2_HASH ‖ initial_storage_bytes ‖ salt )
```
A new manager op brings the account into being directly under that policy — no
prior "reveal a single key" step:
```ocaml
(* operation_repr.ml — manager-op tag 116 (a GADT case) *)
| Init_account : {
    code_ref : Script_expr_hash.t;        (* must be KEY_RING_V2_HASH    *)
    initial_storage : Script_repr.lazy_expr;  (* the keyring, Optimized form *)
    salt : bytes;
  } -> Kind.init_account manager_operation
```
Validation checks `Blake2b-20(code_ref ‖ storage ‖ salt) == source`; apply
installs the keyring at that address. The op is signed by one of the keys it
commits — verified against its *own* `initial_storage`.

### e. v2 template is **ownerless**; admin auth moved to the protocol
v1's keyring stores an `owner` field and checks `SENDER == owner`. v2 can't:
the address commits to the storage, so `owner == H(… ‖ owner ‖ …)` is a hash
fixpoint. Fix: drop `owner`, and the **protocol** requires `sender ==
destination` before routing to an admin entrypoint (i.e. the account calling
itself). Same guarantee, no stored owner.
- v1 storage: `(pair (address %owner) (list %keys (pair string key)))`
- v2 storage: `(list (pair string key))`

---

## 3. Status / parked
- ✅ protocol + client + tests, end-to-end (tz5, passkeys, tzx, key rotation).
- ⏸ **Passkey signing of the *first* `Init_account`**: rejected for now (flat
  sigs work). Needs running the template's view against not-yet-installed
  storage — a protocol-internal view-execution helper. See the "Key selection"
  note in the v2 spec.
- ⏸ gas costs are placeholders (no `snoop` benchmark yet).
