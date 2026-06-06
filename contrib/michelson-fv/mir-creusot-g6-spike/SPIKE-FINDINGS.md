# Grind G6 — lambdas

**Result:** `Proved (3 files) ✔` — `LAMBDA` (push a code closure), `APPLY`
(partial application: `a : lambda body : S -> lambda (Push a; body) : S`).

Value manipulation on the `Box` code model; `APPLY` builds the new closure with the
captured value prepended, proven `exec_one ≡ step`. `EXEC` (running a lambda) is the
fuel re-entry already proven in `fuelcorrect`; `LAMBDA_REC` is the same push with a
self-reference. **Validates:** closure construction/partial-application are exact.

Breadth: ~65 → **~67 / ~145 ≈ 46%**.
