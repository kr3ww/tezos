# Grind G2 — hard numerics

**Result:** `Proved (3 files) ✔` — `EDIV`, `LSL`, `LSR`, `AND`/`OR`/`XOR` (nat), `NOT` (int).

- `EDIV` (Euclidean → `option (pair int int)`) and `NOT` (`-a-1`) have closed forms,
  proven exactly (`Int::div_euclid`/`rem_euclid`).
- `LSL`/`LSR` (`pow2`) and bitwise `AND`/`OR`/`XOR` (`band`/`bor`/`bxor`) use opaque
  logic symbols — the reference *defines* the op by the symbol (like a hash), so the
  `#[trusted]` handler and `step` agree by construction.

Breadth: ~47 → **~54 / ~145 ≈ 37%**.
