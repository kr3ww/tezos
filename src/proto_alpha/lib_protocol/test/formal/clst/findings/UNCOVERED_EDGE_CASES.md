# Uncovered edge cases — clst

Per apparatus CMBT chain link 6 (added 2026-06-09 during the
criterion-#2 retrofit). Seeded from `STATUS.md §Known gaps`.

| # | Gap | Tier | Status |
|---|---|---|---|
| 1 | Cross-call floor-dust accumulation across multiple sequential redeems (pool = 0 invariant after full drain) — multi-call liveness, not modelled; single-call exactness IS proved (`last_redeemer_exact`) | scope | ACCEPTED (out of scope by design) |
| 2 | `redeem_complete` / `transfer_complete` backward-simulation exclusion — per-address balance guards (`ledger[addr] ≥ u`) are not tracked by `alpha` (aggregate-only abstraction drops `cs_ledger`), so spec transitions can hold without a concrete witness | proof | ACCEPTED (fundamental limitation of the aggregate abstraction, documented in `STATUS.md §Known gaps`; forward simulation covers all 6 transitions) |
