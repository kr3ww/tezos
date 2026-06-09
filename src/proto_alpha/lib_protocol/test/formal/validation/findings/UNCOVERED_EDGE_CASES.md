# Uncovered edge cases — validation

Per apparatus CMBT chain link 6 (added 2026-06-09 during the
criterion-#2 retrofit). Seeded from `STATUS.md §Known gaps`.

| # | Gap | Tier | Status |
|---|---|---|---|
| 1 | Typed addresses — model uses `address = Z`; typed Tezos keys (`Slot.t`, `Public_key_hash.t`, …) not modelled | abstraction | ACCEPTED (out of scope by design) |
| 2 | Arbitrary-subset soundness — `soundness_prefix` covers prefixes; permutation soundness (any co-valid subset in any order) needs a commutativity theorem | proof | OPEN (future work) |
| 3 | Content semantics — transaction/origination/delegation content post-conditions (code execution, storage, originated state) not modelled; coverage is fee-payment + conflict-detection layers | scope | ACCEPTED (out of scope by design) |
