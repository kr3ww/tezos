# Grind G9 — mutez / timestamp + type-misc

**Result:** `Proved (5 files) ✔` — mutez `ADD`/`SUB_MUTEZ`/`MUL`, timestamp
`ADD`/`SUB`/`COMPARE`, `UNIT`, `CAST`, `RENAME`, `FAILWITH`, `NEVER` (11).

Numerics on the `Mint` `val: Int` boundary; **mutez overflow is a `wf`
precondition** (Michelson mutez `ADD`/`MUL` fail on overflow, so the success case
requires no carry); `SUB_MUTEZ` is total via `option`. `CAST`/`RENAME` are identity
coercions (pop-then-push-back == identity, a `Seq` ext_eq). `FAILWITH` never returns
normally (`Ok => false`); `NEVER` is `requires(false)` (uninhabited elimination).

Breadth: ~85 → **~96 / ~145 ≈ 66%**.
