# Grind G11 — sapling / timelock

**Result:** `Proved (3 files) ✔` — `SAPLING_EMPTY_STATE`, `SAPLING_VERIFY_UPDATE`,
`OPEN_CHEST`.

ZK / timelock primitives on the opaque crypto boundary: the verifier is an opaque
logic symbol, the `#[trusted]` handler implements it. **Validates (form):** the
handler returns exactly the verifier's verdict (`Some/None`, `Ok/Err`) with the
right payload wiring; the ZK proof / VDF check is the trusted boundary, satisfied
by the real prover.

Breadth: ~100 → **~103 / ~145 ≈ 71%**.
