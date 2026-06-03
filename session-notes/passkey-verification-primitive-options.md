# Passkey verification primitive — options for adding WebAuthn support

Captures the design question that surfaced while evaluating whether the
authenticator-contract PoC can be extended to support passkeys
(WebAuthn / FIDO2 over P-256). Companion to
`authenticator-contract-poc-spec.md`.

## The blocker

Tezos's `Signature.P256.check` (`src/lib_crypto/p256.ml:299-304`)
unconditionally Blake2b-hashes the message before doing the ECDSA
verification, even when no watermark is requested:

```ocaml
let check ?watermark pk signature msg =
  let msg =
    Blake2B.to_bytes @@ Blake2B.hash_bytes
    @@ match watermark with None -> [msg] | Some prefix -> [prefix; msg]
  in
  verify ~pk ~msg ~signature
```

Same shape in `secp256k1.ml:316-327`. Michelson's `CHECK_SIGNATURE` for
a P-256 key ends up calling this, so the primitive Michelson exposes is

```
verify(pk, sig, Blake2b-256(msg))
```

WebAuthn passkeys produce signatures of the form

```
verify(pk, sig, SHA-256(authenticatorData || SHA-256(clientDataJSON)))
```

Two ECDSA-P-256 verifications, but with **different inner hash
functions** (Blake2b vs SHA-256). Even if a contract carefully
reconstructs `authenticatorData || SHA-256(clientDataJSON)` in
Michelson (using `SHA256` and `CONCAT`, both available) and hands it
to `CHECK_SIGNATURE`, Michelson Blake2b-hashes that before the curve
check; the passkey signed over the SHA-256 hash of the same bytes; the
curve math doesn't agree. The signature won't verify, and there is no
input that makes it verify.

The "watermark" framing is a related-but-different layer. The
unconditional inner Blake2b is the actual blocker; the watermark is an
*additional* prefix that may or may not be added before that Blake2b.
Etherlink-style Secp256k1 verification has the identical issue.

## Three options

| ID | Shape | Where the work lives |
|----|-------|----------------------|
| A  | Dedicated `CHECK_PASSKEY` Michelson primitive | Native verification with WebAuthn shape baked into the protocol. Smallest KeyRing footprint. Reaches any Michelson-running rollup (TezLink, future Etherlink-on-Tezos-X) for free; for v1-launch Etherlink (EVM kernel) it would have to be bridged at the rollup-kernel level. |
| B  | Generic `CHECK_P256_RAW` (digest-in, no inner Blake2b) + Michelson WebAuthn reconstruction | Contract assembles `authenticatorData || SHA-256(clientDataJSON)`, extracts challenge, etc. Heavier KeyRing source (clientDataJSON parser in Michelson), audit risk on that parser. Same Michelson-vs-non-Michelson reach as A. |
| C  | `lib_crypto/passkey.ml` function + thin Michelson wrapper | OCaml-side primitive callable from non-Michelson contexts: v1-launch Etherlink (EVM kernel), and OCaml tooling (signer harnesses, conformance test runners). Same OCaml-layer optimisation as A. WebAuthn-shape commitment is localised in shared `lib_crypto` rather than in the Michelson protocol surface. |

## How they relate

A and B differ on **where WebAuthn semantics live** — protocol
primitive vs. Michelson contract code. C cuts orthogonally: it's about
**where the verification function is callable from**, not how it's
shaped at the Michelson layer.

C's lever is narrower than "L2 portability" in general: any
Michelson-running rollup gets A automatically. C specifically benefits
**v1-launch Etherlink (EVM, pre-Tezos-X) and non-protocol OCaml
callers**.

## Deciding question

Who else needs to verify passkey signatures off-Michelson at v1?

- If Etherlink wants native passkey support before it's on the
  Michelson path → C earns its keep.
- If not → A vs. B is a "primitive shape commitment now vs. Michelson
  parser audit later" trade. B is conservative on protocol surface; A
  is conservative on contract surface.

## Status

**Resolved on this branch — Option A landed.** A dedicated
`CHECK_PASSKEY` Michelson primitive was added that does the WebAuthn
assembly + raw P-256 verify in one cohesive `lib_crypto` function;
the contract calls it with `(pk, sig, authenticator_data,
client_data_json)`. The challenge-binding question (separate from
verifier-primitive selection) was solved in a companion design;
see `session-notes/passkey-challenge-binding.md`.

Code references:
- Verifier function: `src/lib_crypto/p256.ml` (`verify_passkey`)
- Opcode plumbing: `script_typed_ir.ml` (`ICheck_passkey`),
  `script_ir_translator.ml` (typer rule), `script_interpreter.ml`
  (step), `michelson_v1_primitives.ml` (`I_CHECK_PASSKEY`).
- Contract dispatch: `contracts/authenticator.tz` (passkey arm under
  envelope tag `0x03`).
