# Uncovered edge cases — token

Per apparatus CMBT chain link 6 (added 2026-06-09 during the
criterion-#2 retrofit). Seeded verbatim from `STATUS.md §Known gaps`,
which remains the narrative source; this file is the tracked ledger.

| # | Gap | Tier | Status |
|---|---|---|---|
| 1 | Conformance PBT amounts capped at 1000 mutez — overflow territory (`total_supply` near 2^62) unexercised empirically | boundary | OPEN (mitigated: `no_overflow` theorems delimit the faithful-extraction regime in Rocq) |
| 2 | `Z → int` extraction faithfulness outside `total_supply ≤ 2^62` — documented regime, not tested beyond it | extraction | OPEN (documented trust-root) |
| 3 | `transfer_n` multi-giver conformance — Rocq proofs cover `do_transfer_n`; integration tests only single-giver (multi-entry giver lists are awkward through the production API) | conformance | OPEN |
| 4 | `address = Z` abstraction drops Tezos address encoding — address-type-specific restrictions out of model scope | abstraction | ACCEPTED (out of scope by design) |
| 5 | Gas accounting — `token.ml` context operations consume gas; gas-failure paths not modelled | scope | ACCEPTED (out of scope by design) |
