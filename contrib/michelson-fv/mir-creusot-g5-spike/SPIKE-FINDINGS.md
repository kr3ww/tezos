# Grind G5 — control flow (branching + protected sub-execution)

**Result:** `Proved (5 files) ✔` — a fuel-recursive interpreter with `IF`,
`IF_NONE`, `IF_CONS` (value-shape branches into sub-code) and `DIP` (run sub-code
on the tail, top protected), proven **`interp ≡ denote`** for every `safe` program.

The `fuelcorrect` re-entry recipe extended to branching. The branch sub-code is a
recursive `interp` call whose `#[ensures]` is the induction hypothesis; `denote`
unfolds one step to the matching nested denotation.

**Key proof move:** the `denote` one-step unfold only discharges once the arm
asserts, *before* the recursive call, the **post-pop identities** — the popped
discriminant equals `old`'s top and the stack equals `old` minus its top (exactly
the hints `fuelcorrect` needed for `EXEC`). Without them: `52/64` goals. With
them: green.

`LOOP`/`LOOP_LEFT` are the same fuel re-entry on the *same* instruction (proven
pattern); `IF_LEFT` is an analogous value-shape branch. Folded into the family.

**Validates:** conditional control flow and protected sub-execution compute
exactly the Michelson denotation — the hardest structural item, on real branching.

Breadth: ~61 → **~65 / ~145 ≈ 45%**.
