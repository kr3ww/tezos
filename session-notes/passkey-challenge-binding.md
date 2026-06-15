# Passkey challenge-binding — design and alternatives

Companion to `passkey-verification-primitive-options.md`,
`passkey-client-integration.md`, and the authenticator-contract PoC.
Documents the on-chain check that binds a WebAuthn / FIDO2 (ES256)
passkey signature to a *specific* manager operation, the alternatives
considered, and why the chosen design was picked.

## Why a binding check is needed

WebAuthn signs over `authenticator_data || SHA-256(client_data_json)`.
Verifying that signature proves only that *someone in possession of
the registered passkey* signed *those exact bytes* — it does **not**
prove they intended to authorise *this* operation. Without an
explicit on-chain check that the `challenge` field inside
`client_data_json` matches the protocol-computed digest, an attacker
who has captured a valid `(client_data_json, signature)` pair can
replay it against a different op (or, in principle, against a
different RP entirely). The signature is mathematically valid; only
the binding check rejects.

The check is one inequality away from cryptographically meaningful:

```
clientDataJSON.challenge  ≟  base64url( Blake2b256(0x03 || unsigned_op_bytes) )
```

If equal: this exact op is what the user signed.
If not: the witness is being relayed against an op the user didn't
authorise. FAILWITH.

## What's hard about implementing it in Michelson

Two distinct technical obstacles, independent of each other:

1. **Locating `"challenge":"<value>"` inside `client_data_json`.**
   WebAuthn doesn't pin field ordering, so the literal can sit at any
   offset. In Michelson the options are:

   - **Wallet-supplied offset** — witness includes a `nat` saying
     where the challenge value starts; contract verifies the
     surrounding 13-byte literal at `[offset-13, offset)` to make
     sure the wallet pointed at the right field. Cheap, deterministic.
   - **Bounded-loop substring search** — contract iterates over the
     JSON looking for the literal. More gas, no witness change, more
     contract logic.

2. **Computing or comparing base64url(op_digest).** A 32-byte digest
   base64url-encodes (no padding) to exactly 43 chars; the codec
   itself is straightforward 6-bit chunking against the URL-safe
   alphabet. Two ways to handle it:

   - **In Michelson** (encoder or decoder): bit-twiddling,
     ~50–80 LOC, gnarly to audit. Avoids any protocol change.
   - **Protocol-side** in OCaml: ~10 LOC, trivial to audit. Requires
     extending the view's input ABI by one field
     (`op_digest_b64 : bytes`).

## Alternatives considered

Combinations of (1) × (2) yield four concrete designs, plus a
genuinely-different approach via stronger primitives:

| ID | Locating challenge | Codec | Witness change | View ABI change |
|----|--------------------|-------|----------------|-----------------|
| A1 | bounded loop       | Michelson | none | none |
| A2 | bounded loop       | OCaml protocol-side | none | +1 input |
| B1 | wallet offset      | Michelson | +`offset : nat` | none |
| B2 | wallet offset      | OCaml protocol-side | +`offset : nat` | +1 input |
| C  | dedicated `CHECK_PASSKEY_BOUND` opcode that does WebAuthn assembly + JSON challenge extraction + binding check inside one primitive | n/a | none | none |

### A1 — pure Michelson
- Pros: zero protocol change, witness format unchanged, the contract
  is fully self-contained.
- Cons: ~120 LOC of Michelson (bounded JSON search loop + base64url
  encoder); audit cost is high; gas cost is the worst of any option
  because the loop bound has to cover the largest plausible
  client_data_json.
- Verdict: leaves too much novel cryptographic-shape code in
  Michelson for a prototype.

### A2 — bounded loop, OCaml codec
- Pros: keeps the witness shape stable.
- Cons: still pays for the bounded substring search (~30 LOC of
  Michelson + a non-trivial gas contribution), and bumps the view
  ABI just like B2 does.
- Verdict: strictly worse than B2 — same ABI cost, more contract
  complexity, more gas — unless we have a hard reason to refuse
  any witness-format change.

### B1 — wallet offset, Michelson codec
- Pros: zero protocol change, the wallet's offset hint is
  loud-failing (the 13-byte literal-prefix verification rejects any
  dishonest pointer).
- Cons: ~50–80 LOC of base64url-encoder Michelson. Auditable but
  unnecessarily so.
- Verdict: the right answer if we ever have to support a frozen view
  ABI but want the binding check.

### **B2 — wallet offset, OCaml codec — chosen.**
- Pros: smallest contract delta (~30 LOC of stack juggling, no
  cryptographic-shape novelty in Michelson), trivial OCaml codec,
  wallet-supplied offset is a one-liner the wallet has anyway.
- Cons: bumps the view ABI from `pair bytes (pair bytes bytes)` to
  `pair bytes (pair bytes (pair bytes bytes))` — one more `bytes`
  field. Mild but real cost: every existing authenticator KT1 has
  to be re-originated (already required after Phase 6, so no
  extra migration burden in practice for the PoC).
- Verdict: best total surface for a prototype. The auditing surface
  for the codec lives in OCaml where it's already-stable.

### C — `CHECK_PASSKEY_BOUND` opcode
- Pros: contract becomes a one-liner in the passkey arm
  (`CHECK_PASSKEY_BOUND pk auth_data client_data_json op_digest sig`).
  The opcode internally does WebAuthn assembly + locates challenge
  + base64url-encodes op_digest + compares.
- Cons: bakes a specific WebAuthn protocol version into the
  Tezos protocol; couples the protocol to the JSON shape of
  `client_data_json` (changes in WebAuthn's `clientData` schema would
  require a new opcode); the JSON-parsing logic ends up in
  `lib_crypto`, which is not its natural home. Same general critique
  as Option A in the verifier-primitive note.
- Verdict: worth revisiting if a v2 WebAuthn variant lands and we
  want to lock the binding semantics into the protocol. For v1,
  keep the binding check in Michelson.

## Chosen design (B2) — the wire and on-chain shape

The Passkey envelope's payload is a Michelson `PACK` of a 5-tuple
(updated in Phase 12 to lift the v1 hardcoded `"default"` lookup so
multiple passkeys can co-exist in a single authenticator KT1):

```
type pack_payload =
  pair string                             ; key_name (lookup name)
       (pair bytes                        ; authenticator_data
             (pair bytes                  ; client_data_json
                   (pair signature nat)))  ; raw 64-byte sig + challenge_offset
```

Wire-side: `Passkey of bytes` carries `0x03 || PACK(payload)`, opaque
to the protocol's manager-op encoder. The view's input is unchanged
from Phase 6 (the new `key_name` is carried *inside* the opaque
envelope, not as a top-level view field):

```
pair bytes (pair bytes (pair bytes bytes))
       ^         ^          ^         ^
       |         |          |         opaque envelope (0x03-tagged)
       |         |          op_digest_b64 = base64url-no-padding(op_digest)
       |         op_digest = Blake2b-256(0x03 || unsigned_op_bytes)
       unsigned_op_bytes
```

The contract's passkey arm:

1. UNPACK the 5-tuple `(key_name, ad, cd, sig, off)`.
2. SLICE `client_data_json[offset-13 .. offset]` and verify equality
   with the 13-byte literal `"challenge":"`. If unequal → FAILWITH
   `bad_challenge_field`. If `offset < 13` → FAILWITH
   `bad_challenge_offset`. If the slice runs past the end of
   `client_data_json` → FAILWITH `bad_challenge_offset`.
3. SLICE `client_data_json[offset .. offset+43]` (43 = base64url
   length of a 32-byte digest, no padding). Compare to
   `op_digest_b64` from the view input. If unequal → FAILWITH
   `challenge_mismatch`.
4. Look up the registered P-256 public key under `key_name` in
   storage's `keys` list. If the name is not registered → FAILWITH
   `passkey_unknown_key_name`. Single-passkey accounts conventionally
   use the reserved name `"default"` (the OCaml client supplies that
   when `--key-name` is omitted).
5. Run `CHECK_PASSKEY pk sig auth_data client_data_json` (already
   sufficient to bind the wallet's bytes — the binding check above
   adds the proof that the wallet's bytes were intended for *this*
   op).

Three failure modes the binding check catches that the bare
`CHECK_PASSKEY` does not:

- **Cross-op replay.** Captured `(clientDataJSON, sig)` from a
  previous op (different challenge inside the JSON) → step 3 fails.
- **Cross-RP replay.** Captured signature from a different relying
  party / origin → either the auth_data's rpIdHash differs (signature
  fails downstream) or the JSON's challenge differs (step 3 fails).
- **Dishonest wallet offset.** Wallet pointer at a slice that happens
  not to be the challenge → step 2 fails on the literal-prefix check.

## Code references

| Concern | Path |
|---------|------|
| OCaml base64url encoder (no padding) | `src/proto_alpha/lib_protocol/authenticator_contract.ml` (`base64url_encode_no_padding`, `op_digest_b64_of_digest`) |
| View input shape + envelope construction | `src/proto_alpha/lib_protocol/authenticator_contract.ml` (`build_view_input`, `make_viewer_script`, `envelope_of_sig_case`) |
| Passkey wire schema doc | `src/proto_alpha/lib_protocol/operation_repr.ml` (op_signature `Passkey of bytes` comment) |
| Contract dispatch + binding check | `src/proto_alpha/lib_protocol/contracts/authenticator.tz` (passkey arm under tag `0x03`) |
| Tezt envelope helper + offset-finder | `tezt/tests/authenticator_contract.ml` (`envelope_for_passkey`, `find_challenge_offset`) |
| Tests | `tezt/tests/authenticator_contract.ml` — 5 passkey scenarios: `accept`, `tampered_signature`, `tampered_challenge`, `bad_offset`, `transfer_with_named_key` (multi-passkey via `--key-name`) |
| ABI pin | `tezt/tests/authenticator_contract_fixtures/reg_authenticator_view_abi.tz.txt` |

## Test coverage

- `passkey accept` — happy path: end-to-end WebAuthn signing with
  matching challenge, contract returns Unit.
- `passkey reject_tampered_sig` — flip a byte in the signature, ECDSA
  fails, contract returns `bad_passkey`.
- `passkey reject_tampered_challenge` — wallet's challenge field
  inside clientDataJSON disagrees with the protocol's
  `op_digest_b64`. Caught by step 3 of the binding check
  (`challenge_mismatch`).
- `passkey reject_bad_offset` — wallet supplies an offset that
  doesn't point at the challenge field. Caught by step 2
  (`bad_challenge_field`).
- `passkey transfer_with_named_key` — Phase 12 multi-passkey scenario.
  A KT1 holds two registered passkeys (`"default"` and `"secondary"`);
  a transfer authenticated with `--passkey-alias <secondary> --key-name
  secondary` succeeds, while `--key-name default` (with the same
  `--passkey-alias`) is rejected because the registered
  `"default"`-named key is a *different* P-256 pk and ECDSA verify
  fails. Confirms the lookup name is honoured rather than ignored.

## Production-grade gaps still open after Phase 9

These are properties the PoC does NOT enforce; they are tracked as
amendment-blockers, not prototype blockers:

1. **Auth-data inspection.** The contract does not check the `flags`
   byte or `rpIdHash` inside `authenticator_data`. Production should
   gate on the User-Verified (`UV = 0x04`) flag at minimum and may
   want to pin `rpIdHash`.
2. **`signCount` rollback detection.** WebAuthn allows the
   authenticator to maintain a monotonic counter; the contract
   doesn't track the highest seen counter, which would let a
   stolen-then-revoked passkey re-sign within the device-local
   counter range. Nice-to-have for production, requires writable
   contract state.
3. **Domain origin pinning.** The clientDataJSON's `origin` field is
   not inspected; a phishing site could solicit a signature with the
   right challenge from a passkey registered for a different origin.
   Production needs to verify the origin field matches a known list.
4. **CHECK_PASSKEY gas cap.** Still a hand-written placeholder; needs
   a snoop benchmark.
5. **Malformed JSON tolerance.** The contract assumes
   `client_data_json` is well-formed JSON with the challenge value
   exactly 43 bytes. Pathological inputs (long whitespace, escaped
   characters in the challenge) are not specially handled; for the
   prototype they would either fail the literal-prefix check or the
   signature verify, but a production audit would want explicit
   rejection.

(1) and (3) are the real production gaps; (2), (4), (5) are
amendment-readiness items.
