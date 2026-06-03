# `octez-client` passkey transfer support

Companion to `passkey-verification-primitive-options.md` and
`passkey-challenge-binding.md`. Documents the client-side path that
lets `octez-client transfer ... --passkey-alias <alias>` produce a
WebAuthn-shaped Passkey envelope and submit it via the standard
injection RPC.

## What this gives

`octez-client transfer 1 from <src> to <dst> --passkey-alias <p256_alias>`

- `<src>` is an implicit account whose authenticator KT1 has at least
  one P-256 public key registered. The client looks up the passkey
  under the name supplied via `--key-name`, defaulting to `"default"`
  when omitted. Since Phase 12, multiple passkeys can co-exist under
  distinct names in the same KT1 (use `set_keys` /`add_key` to
  register them; pass `--key-name <name>` at sign time to select).
  For single-passkey accounts the operator typically runs
  `octez-client set keys for <src> to default:<p256_alias>` once to
  swap the auto-originated default key with the passkey.
- `<p256_alias>` is a wallet alias whose secret key is a `p2sk...`
  P-256 secret key. The client signs at the raw Hacl level (NOT via
  `Tezos_crypto.Signature.P256.sign`, which Blake2b-wraps) over the
  WebAuthn-shaped digest
  `SHA-256(authenticator_data || SHA-256(client_data_json))`, builds
  the 5-tuple PACK envelope (`name, ad, cd, sig, off`), and emits
  `op_signature = Some (Passkey envelope)` for the standard
  wire-format machinery to splice into
  the operation.

## Why this is non-obvious

The natural-feeling implementation — extend `Client_keys.sign` to
take a `~webauthn:bool` flag — does not work, because
`Client_keys.sign` ultimately routes through
`Tezos_crypto.Signature.P256.sign` which applies a Blake2b wrapper to
the message before ECDSA-P256. The WebAuthn-mandated digest uses
SHA-256 throughout (no Blake2b). So the client must drop down to
`Hacl.P256.sign` directly.

Reaching `Hacl.P256.sign` requires raw 32-byte secret-key bytes; the
wallet stores keys as `Client_keys.sk_uri` (e.g.,
`unencrypted:p2sk...`). The prototype handles only the
`unencrypted:` scheme by stripping the URI scheme and
b58check-decoding the remainder; integration with hardware-backed
signers is a separate piece of work and is out of scope.

## Files touched

| File | What |
|------|------|
| `src/proto_alpha/lib_client/client_proto_args.ml(.mli)` | New `--passkey-alias` arg (`passkey_alias_arg`). |
| `src/proto_alpha/lib_client_commands/client_proto_context_commands.ml` | Plumb through the `transfer` command. The other 7 callers of `transfer_command` (call, multiple-transfers, etc.) pass `None` for `passkey_alias` for now. |
| `src/proto_alpha/lib_client/client_proto_context.ml(.mli)` | `transfer` and `transfer_with_script` get a new `?passkey_alias` parameter. |
| `src/proto_alpha/lib_client/injection.ml(.mli)` | `inject_manager_operation`, `inject_operation_internal`, and `preapply` get `?passkey_alias`. New helper `build_passkey_envelope` does the raw WebAuthn signing + PACK construction. `preapply` branches on `passkey_alias`: when present, it skips the standard `Client_keys.sign` path entirely. |

## Unrelated bug found and fixed in passing

While debugging the client integration, the RPC round-trip through
the preapply endpoint was returning the operation with
`signature = For_auth "<envelope-bytes-as-string>"` instead of
`Passkey <envelope-bytes>` — even though the protocol's binary
encoding splits and reassembles `Passkey of bytes` correctly.

Root cause was in `apply_results.ml`'s `op_signature_encoding`. The
JSON form of `Data_encoding.union` tries cases in list order:

```ocaml
union [
  case (Tag 0) ~title:"signature_alone" Signature.encoding ...;  (* JSON: b58 string *)
  case (Tag 1) ~title:"for_auth"        (string Plain) ...;      (* JSON: any string *)
  case (Tag 2) ~title:"passkey"         (bytes Hex) ...;         (* JSON: hex string *)
]
```

The encoder picks correctly: `Passkey b -> Tag 2 -> JSON "0x<hex>"`.
But the **decoder** tries cases in order: Tag 0 fails (not b58),
Tag 1's `string Plain` accepts any string and **wins** before Tag 2
ever runs — so a Passkey JSON form decodes back as
`For_auth "<the-hex-bytes-as-string>"`.

The hash of that "wrong-tag" op is different, so the client's
`Operation.equal sent_op received_op` returns `None` and the client
fails with `Unexpected result`.

**Fix**: wrap Tag 2 in `obj1 (req "passkey" (bytes Hex))` so its
JSON form is `{"passkey": "0x<hex>"}` rather than a bare string,
making it disjoint from `Tag 1`'s plain-string form. Also list
`Tag 2` before `Tag 1` in the case list so JSON-decode tries the
typed shape first. Binary tag numbers are unchanged (still 0/1/2),
so on-wire compatibility is preserved.

This bug only surfaced for JSON-encoded round-trips — the binary
path was always correct. Tezt's earlier view-direct tests didn't hit
it because they call `octez-client run view ... --input '...'` with
hand-built Michelson, never going through the preapply RPC's JSON
serialization.

## Tests

`tezt/tests/authenticator_contract.ml` —
`Alpha: authenticator_contract: octez-client transfer
--passkey-alias works end-to-end`.

End-to-end: generate a fresh tz1 source + a P-256 passkey, fund and
reveal the source, swap the auto-originated authenticator's
`default` entry with the passkey via
`Client.set_keys ~src ~keys:[("default", passkey.public_key_hash)]`,
then run `Client.spawn_command ... transfer 1 from src to bootstrap2
--passkey-alias passkey.alias`, bake, assert the source's counter
advanced by 1.

This exercises the entire pipeline: client-side passkey lookup +
WebAuthn signing + envelope construction + RPC injection;
protocol-side wire decoding + authenticator-hook invocation +
view-based passkey verification + binding check + ECDSA verify.

## Production-grade gaps

- `--passkey-alias` only accepts wallet aliases backed by the
  `unencrypted:` signer scheme. Real passkey UX needs an OS-level
  authenticator backend (libfido2 / WebAuthn API).
- The `rpId` and `origin` fields embedded in the synthetic WebAuthn
  payload are placeholders. The contract doesn't inspect either
  today, but production should pin both.
- Other manager-op commands (`call`, admin entrypoints, batch
  transfers) were left unmodified and pass `None` for
  `passkey_alias`. Symmetric integration is a follow-up.
- (Phase 12 lifted the earlier `--key-name` + `--passkey-alias`
  mutual-exclusion: the two now compose, with `--key-name` selecting
  which registered passkey in the source's KT1 storage to verify
  against, defaulting to `"default"`. See the
  `transfer_with_named_key` Tezt scenario for the multi-passkey
  positive/negative paths.)
