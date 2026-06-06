# Grind G10 — tickets

**Result:** `Proved (5 files) ✔` — `TICKET`, `READ_TICKET`, `SPLIT_TICKET`,
`JOIN_TICKETS`, all real (no `#[trusted]`), plus the **conservation theorem**:
split→join recovers the original amount + ticketer + content.

**Validates (security-critical):** tickets cannot be inflated. `SPLIT` partitions
the amount (`a + b == amount`, same ticketer/content), `JOIN` sums it, and the
round-trip is amount-preserving.

Gotchas: amounts are `nat` (need `>= 0` preconditions — `i64` alone allows
negatives, breaking `amount != 0 ⇒ amount > 0` and overflow guards); a function's
`None => true` postcondition is vacuous, so callers can't conclude `Some` — state
the actual failure condition (`None => a<=0 || b<=0 || a+b != amount`).

Breadth: ~96 → **~100 / ~145 ≈ 69%**.
