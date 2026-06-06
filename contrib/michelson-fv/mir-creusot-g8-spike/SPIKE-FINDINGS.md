# Grind G8 — domain / context completion

**Result:** `Proved (11 files) ✔` — `CHAIN_ID`, `LEVEL`, `TOTAL_VOTING_POWER`,
`MIN_BLOCK_TIME`, `VOTING_POWER`, `SELF`/`SELF_ADDRESS`, `ADDRESS`,
`IMPLICIT_ACCOUNT`, `SET_DELEGATE`, `CREATE_CONTRACT` (10 instructions).

Host-trait recipe: reads return the host's logical view; `VOTING_POWER` is a host
lookup; `ADDRESS`/`IMPLICIT_ACCOUNT` are value projections; `SET_DELEGATE`/
`CREATE_CONTRACT` emit operations (proven to append exactly the requested op + a
composite in-order law). **Validates:** every context read/effect returns/records
exactly the host value — no `#[trusted]` on the instructions, the host trait is the
single declarative boundary.

Breadth: ~75 → **~85 / ~145 ≈ 59%**.
