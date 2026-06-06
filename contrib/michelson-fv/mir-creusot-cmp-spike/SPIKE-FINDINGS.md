# Spike findings — comparison / boolean / unary arithmetic

**Result:** `Proved (3 files) ✔` — `exec_one ≡ step` for **9 instructions** in one
batch: `COMPARE`, `EQ`, `LT`, `GT`, `AND`, `OR`, `NOT`, `NEG`, `ABS`.

## What this confirms

Pure breadth, no new structural difficulty — every instruction lands in an
already-proven recipe:
- `COMPARE`/`EQ`/`LT`/`GT`/`NEG`/`ABS` reuse the `#[trusted]` `Mint` bignum
  boundary (new axioms `compare`/`eqz`/`ltz`/`gtz`/`neg`/`abs`, each one line).
- `AND`/`OR`/`NOT` are on concrete `bool` — **SMT-trivial**, no axioms at all.

## Notable

A **single** shared `proof_assert!(model_stack(self_@).ext_eq(step(...)))` after the
`match` discharged **all nine** arms at once. Adding an instruction here is: one
`step` arm + one `wf` arm + one `match` arm (+ one `Mint` axiom if numeric) — and
no per-arm proof hint. Confirms the per-instruction cost is genuinely ~constant and
the batch scales by accumulation, not by growing proof complexity.

## Coverage delta

- Instruction-class exemplars: **8/11** (adds comparison/boolean).
- Raw breadth: ~12 → **~21 / ~145 ≈ 14%**.
- Structural feasibility: unchanged at **100%** (nothing new was needed).
