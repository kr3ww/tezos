# CLST Formal Specification — Methodology

## Goal

Provide machine-checked assurance that the CLST token contract transitions
(T1 Deposit, T2 Reward, T3 Redeem, T4 Finalize, T5 Slash, FA2.1 Transfer)
preserve supply-conservation and non-negativity invariants under a
**variable exchange rate**, and that the executable rate-aware model is a
correct refinement of the abstract relational spec.

## Architecture: 4 layers

```
Layer 1  CLSTSpec.v       Abstract relational spec
Layer 2  CLSTModel.v      Rate-aware executable model
Layer 3  CLSTRefinement.v Forward simulation proof (alpha abstraction)
Layer 4  PBT + conformance Property-based and protocol conformance tests
```

---

## Layer 1 — Abstract relational spec (`CLSTSpec.v`)

### Type abstraction

The proto_alpha CLST contract uses:
- `(address, nat) big_map` for the token ledger
- `(cycle, nat) big_map` for frozen redemption buckets
- `nat` for supply, staking pool, and finalizable counters

We abstract to:
- `list (Z × Z)` for both maps (assoc lists; integer addresses/cycles and amounts)
- `Z` for all counters (supply, staking, finalizable)

All amounts are in mutez (integer units).

### Shared ledger helpers

Six lemmas about `ledger_get`, `ledger_set`, `ledger_sum`, `nonneg_ledger`:
- `ledger_get_set_same` / `ledger_get_set_other` — read-after-write
- `ledger_get_nonneg` / `ledger_get_le_sum` — bounds
- `nonneg_ledger_set` — non-negativity preserved by set
- `ledger_sum_set_update` — sum after update = old sum − old val + new val

### Rate helpers

Three pure arithmetic helpers define the exchange-rate semantics:

| Function | Formula | When |
|----------|---------|------|
| `mint_tokens L S delta` | `if L=0 then delta else delta * S / L` | T1 Deposit |
| `token_to_tez L S u` | `if S=0 then u else u * L / S` | T3 Redeem |
| `slash_bucket v L penalty` | `if L=0 then v else v*(L-penalty)/L` | T5 Slash |

The boot case (`L=0 → delta`) matches the protocol's `init_of_tez` path in
`Staking_pseudotokens_storage.compute_pseudotoken_credit_for_tez_amount`.

### Abstract state and well-formedness

`spec_state` has four fields: `sp_staking`, `sp_supply`, `sp_frozen`,
`sp_finalizable`.  `spec_wf` requires four conditions:
1. `0 ≤ sp_staking`
2. `0 ≤ sp_supply`
3. `0 ≤ sp_finalizable`
4. `nonneg_ledger sp_frozen`

Note: the zero-supply floor invariant (`S=0 → L=0`) is **not** included because
`spec_reward` increases `L` while leaving `S` unchanged — reward on an
empty-supply pool breaks the floor invariant.

### Relational transitions and wf-preservation

Six `Inductive` propositions (`SpecDeposit`, `SpecReward`, etc.) define the
allowed state transitions.  Five `spec_X_wf` lemmas prove each transition
preserves `spec_wf`.  The lemma `deposit_rate_error_bound` bounds the
floor-division rounding error in minting:

```
|mint_tokens L S delta * L − S * delta| < L
```

Proof pattern for the error bound: `cbv zeta` (unfold let bindings) →
`set q := delta * S / L` → `Z.div_mod` (quotient-remainder identity) →
`Z.mod_pos_bound` (0 ≤ r < L) → `ring` (polynomial identity) → `lia`.

---

## Layer 2 — Executable model (`CLSTModel.v`)

`clst_state` adds `cs_staking : Z` to hold the tez backing the token supply.
`wf_state` has 7 conditions (C1–C7): the same 6 as the legacy model plus
`C7: 0 ≤ cs_staking`.

All six transitions are deterministic functions returning `option clst_state`
(or `clst_state` for total `do_finalize`).  Deposit and redeem are now
rate-aware:
- `do_deposit s addr delta` mints `mint_tokens L S delta` tokens
- `do_redeem s addr u cycle` freezes `token_to_tez L S u` tez

`wf_empty_clst` is the base-case well-formedness lemma for the initial state.

---

## Layer 3 — Forward simulation (`CLSTRefinement.v`)

The abstraction function `alpha : clst_state → spec_state` projects the four
shared fields and drops `cs_ledger`.

Six lemmas prove that each executable transition refines its relational
counterpart:

```
do_X m ... = Some m'  →  spec_X (alpha m) (alpha m')
```

`redeem_refines` is the only lemma requiring `wf_state m` as a hypothesis:
to prove `u ≤ sp_supply (alpha m)`, we chain
`u ≤ ledger_get s.cs_ledger addr ≤ ledger_sum s.cs_ledger = s.cs_supply`
using `ledger_get_le_sum` and supply conservation from `wf_state`.

`alpha_empty : alpha empty_clst = empty_spec` closes the base case.

---

## Layer 4 — Testing

### QCheck PBT (`test/test_clst_model.ml`, 19 tests)

Four tiers:

**Invariant preservation** (1000 cases): all six transitions preserve supply
conservation and non-negativity.

**Failure guards** (500 cases): negative amount, balance too low, penalty >
staking each return `None`.

**Transition semantics** (1000 cases): supply grows by `mint_tokens` on
deposit, shrinks by `u` on redeem, unchanged on transfer; staking grows on
reward; frozen entries move to finalizable on finalize; supply unchanged by
slash.

**Rate monotonicity** (500 cases): reward never decreases the exchange rate
(verified by cross-multiplication `L' * S ≥ L * S'`).

State generation uses random deposits to build well-formed states with
non-trivial `cs_staking`, avoiding a separate well-formedness oracle.

### Alcotest conformance (`test/test_clst_conformance.ml`, 4+3 tests)

Links against `tezos-protocol-alpha.protocol`.  Four tests compare the formal
model's rate formulas against the protocol implementations:

| TC | Formula | Protocol function |
|----|---------|------------------|
| TC1 | `mint_tokens 0 0 delta = delta` | `Staking_pseudotoken_repr.init_of_tez` |
| TC2 | `mint_tokens L S delta = S*delta/L` | `Staking_pseudotoken_repr.mul_ratio ~rounding:\`Down` |
| TC3 | `token_to_tez L S u = L*u/S` | `Tez_repr.mul_ratio ~rounding:\`Down` |
| TC4 | `slash_bucket v L p = v*(L-p)/L` | `Tez_repr.mul_ratio ~rounding:\`Down` |

TC5–TC7 are `Alcotest.skip` stubs for end-to-end contract conformance tests,
pending the rate-aware deposit/redeem/reward entrypoints being fully wired in
proto_alpha.

---

## Key Rocq proof techniques

### Conjunction destructuring

Rocq's `/\` is right-associative.  `A /\ B /\ C /\ D` = `A /\ (B /\ (C /\ D))`.
Flat 4-element patterns `(H1 & H2 & H3 & H4)` work syntactically but fail with
"Expects a disjunctive pattern with 0 branches" when the count is off by one.
Use `refine (conj _ (conj _ ...))` to generate a fixed number of subgoals.

### Z arithmetic — Rocq stdlib names vs Coq 8.x

| Coq 8.x | Rocq 9.x |
|---------|---------|
| `Z.div_nonneg` | `Z.div_pos` |
| `Z.mul_nonneg` | `Z.mul_nonneg_nonneg` |
| `Z.mod_nonneg` | `Z.mod_pos_bound` (gives both bounds) |
| `nlinarith` | does not exist; use `assert ... by ring; lia` |

### `injection` direction in pair goals

`injection Heq as -> ->` on `Heq : (c, f w) = (k, v)` generates `c = k`
and tries to rewrite `c` in the goal — fails if `c` doesn't appear there.
Fix: `injection Heq as _ <-.` (discard key equation, rewrite backwards with
value equation).

### `cbv zeta` for let bindings

`cbv zeta` is the only tactic that reduces `let v := e` bindings in
hypotheses.  `simpl`, `cbn`, and `cbv iota beta` do not.  Required whenever
a transition function uses intermediate `let` bindings.
