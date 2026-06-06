# Grind G4 — stack completion

**Result:** `Proved (4 files) ✔` — `DIG n`, `DUG n`, `DROP n`.

Pure rearrangements → stack modelled as `Seq<TypedValue>` directly (no value
model). `DIG`/`DUG` via `Vec::remove`/`insert` (specced in creusot-std, **no
`#[trusted]`**); `DROP n` a verified pop loop (invariant
`self@ == old.subsequence(0, len-i)`). The `concat`-form `step` matches the Vec
specs by `Seq` ext_eq.

**Validates:** generic-depth stack rotations are exact `Seq` identities, fully
verified down to the std `Vec` operations.

Breadth: ~58 → **~61 / ~145 ≈ 42%**.
