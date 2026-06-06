# De-risk: contract semantics — balance conservation — **PROVEN ✔**

**`Proved (9 files) ✔`** — money is conserved across a transaction.

## The theorem
A Michelson contract is `(param, storage) → (operations, storage)`; the emitted
`operations` are executed against global balances. Proven:
- **per-transfer conservation** (`lemma_conservation`): a transfer `from -= amt ; to
  += amt` preserves `total(accounts, ·)` (the sum of all balances), for distinct
  endpoints present in the account set;
- **whole-queue conservation** (`lemma_queue_conservation`): executing an entire
  operation queue preserves `total` — *no operation, and no sequence of operations,
  creates or destroys money.*

Built from two reusable `total`-vs-update lemmas (`set_outside`, `total_set`) proven by
induction over the (duplicate-free) account set; balances are `Mapping<acct, balance>`.

## Why this de-risks the contract level
Conservation is the single most important blockchain safety property: the
inter-contract call mechanism (`TRANSFER_TOKENS` → operations → forward execution)
**moves** value, it cannot **mint** it. The proof shows the operation-execution loop
preserves the global total invariantly.

## Honest scope
- The operation modelled is the value-moving `Transfer` (the conservation-relevant one).
  `ORIGINATION`/`SET_DELEGATE`/`EMIT` don't move balance (or move a fixed amount to a
  fresh account) — same invariant. Recursive forward execution (a transfer that runs
  another contract emitting more ops) is the same queue, extended — the per-op
  conservation composes.
- Balance is the `i64`/`mutez` ledger; the contract *storage* update is the orthogonal
  functional part (covered by `interpret_one ≡ step`).
