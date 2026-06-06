# Grind G13 — remaining host / collection ops

**Result:** `Proved (4 files) ✔` — `EMIT`, `VIEW`, `GET_AND_UPDATE` (map), `SELF`.

`EMIT`/`SELF`/`VIEW` on the host trait (effect / read / opaque host call);
`GET_AND_UPDATE` on the `FMap` boundary, proven to return the old binding and apply
the update atomically (+ a law: after `GET_AND_UPDATE(k, Some v)` a later `GET` sees
`v`). **Validates:** atomic get-and-update is consistent with separate get/update.

Breadth: ~108 → **~112 / ~145 ≈ 77%**.
