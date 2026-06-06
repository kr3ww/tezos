# Grind G1 — comparison / boolean / coercion completion

**Result:** `Proved (3 files) ✔` — `NEQ`, `LE`, `GE`, `XOR`, `INT`, `ISNAT`.

Pure recipe reuse: compared-to-zero predicates (`nez`/`lez`/`gez`) on the `Mint`
`val: Int` boundary, `XOR` on concrete `bool`, `INT` a value identity, `ISNAT`
producing an `option` via the `Box` value model. Single shared proof hint.

Breadth: ~41 → **~47 / ~145 ≈ 32%**.
