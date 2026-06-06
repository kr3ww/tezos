# Grind G12 — string / bytes

**Result:** `Proved (2 files) ✔` — `SIZE`, `CONCAT`, `SLICE`, `COMPARE` (string &
bytes), plus a **length-conservation law** (`SIZE(CONCAT a b) == SIZE a + SIZE b`).

`SIZE` is non-trusted (`Vec::len`); `CONCAT`/`SLICE` are the container boundary
(`Seq` ensures over unspecced `Vec` growth/slice — `big_map` status); `COMPARE` is
the opaque lexicographic order. **Validates:** byte length is exactly additive
under concatenation; slice yields exactly the sub-sequence in range.

Breadth: ~103 → **~108 / ~145 ≈ 74%**.
