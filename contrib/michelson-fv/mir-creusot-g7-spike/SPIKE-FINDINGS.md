# Grind G7 — crypto / hashing

**Result:** `Proved (3 files) ✔` — `BLAKE2B`, `SHA256`, `SHA512`, `SHA3`, `KECCAK`,
`HASH_KEY`, `CHECK_SIGNATURE`, `PAIRING_CHECK` (8 instructions).

Each primitive is the bls boundary: an opaque logic symbol is the spec, a
`#[trusted]` handler is assumed to implement it. The reference *defines* each hash
by its symbol, so handler and `step` coincide by construction.

**Validates (form):** the crypto handlers feed exactly the input byte-view into the
named primitive and push exactly its output — the wiring is exact; the primitive's
internals are the trusted boundary (satisfied by the real hash lib).

Breadth: ~67 → **~75 / ~145 ≈ 52%**.
