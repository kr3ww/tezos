# Creusot spike — success-path functional correctness (`Applied` carries the transition)

**Date:** 2026-06-14
**Gap:** NAC proves **safety-under-failure** (a caught revert restores the
pre-state) but the **success path was vacuous**. The atom-spike's `serve` proves
conservation (`Σ`) and stack/receipt framing for *all* outcomes, and the transfer
primitive proves `result == false ==> no mutation` — but **nothing** says an
`Outcome::Applied` *produced the intended state transition*. So "the transfer
succeeded" carried no positive meaning: a `serve` that returned `Applied` while
doing nothing (or the wrong move) would still satisfy the spec as long as `Σ` held.

**Verdict:** `Proved (5 files) ✔` — no `#[trusted]`. (Extended 2026-06-14 with
fee-transfer functional correctness + a two-step cumulative composition.)

## What is proved

- **`Ledger::transfer` positive functional spec** (the omitted half):
  `result ==> state'[from] == state[from] - amt ∧ state'[to] == state[to] + amt ∧
  ∀ i∉{from,to}. state'[i] == state[i]` — the **exact** intended transition, not
  merely conservation; plus `!result ==> state' == state` and length preserved.
- **`serve_transfer` — `Applied` is no longer vacuous**: the outcome's
  postcondition ties `Outcome::Applied` to the exact post-state (from debited, to
  credited, all else unchanged) and `Outcome::Reverted` to no durable change. So
  "the cross-runtime transfer succeeded" now *means* the balance moved exactly as
  intended — the positive complement to safety-under-failure.
- **`serve_transfer_conserves_pair`** — corollary: on `Applied`,
  `state'[from] + state'[to] == state[from] + state[to]` (the debit/credit are
  equal and opposite) — the functional-correctness route to the local
  conservation the global `Σ` theorem asserts.
- **`transfer_with_fee` (multi-leg) positive functional spec**: on success,
  `from` debited by `amt + fee`, `to` credited `amt`, `collector` credited `fee`,
  every other cell unchanged (the atom-spike's `ledger_transfer_with_fee` proved
  only `Σ` + no-op-on-fail).
- **`serve_two` — cumulative success-path content**: a two-step CRAC program
  (`a→b` then `c→d`, pairwise-distinct accounts) commits only if *both* legs'
  guards hold (checked upfront, so atomic with no rollback). On `Applied` the
  final state reflects **both** transitions (composition); on `Reverted` the
  state is unchanged (atomicity). The first multi-step lift of the
  `Applied`-carries-the-transition shape. Relies on `transfer`'s new
  result-iff-guard ensures (`result == funded ∧ no-overflow`).

## Verify

```
cd contrib/nac-fv/nac-creusot-success-path-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1200 cargo creusot 2>&1 | tail -6
# → Proved (3 files) ✔
```

## Scope / fidelity

Tier B: the ledger as a `Vec<u64>` of balances — the same shape as the
atom-spike's `EvmJournalModel.state`; `u64` covers the reachable range (cf. the
wei-range conservation spike H2). This is the **functional-correctness
counterpart** to the existing safety/conservation theorems — the first
success-path content, at the transfer-primitive level.

**Remaining (this front):** lift the `Applied`-carries-the-transition shape
through the **multi-step `serve` dispatch loop** (so a whole CRAC program's
`Applied` carries the cumulative intended effect), and to the **fee/multi-leg**
and **Michelson** transfer paths. The single-transfer theorem here is the
building block.
