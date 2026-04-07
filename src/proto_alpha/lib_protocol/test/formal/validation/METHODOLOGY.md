# Validation Formal Specification — Methodology

## Goal

Provide machine-checked assurance that the 4-pass conflict model of `validate.ml` /
`apply.ml` is sound (conflict-free lists are safe to apply), and that each operation
kind's preconditions guarantee the corresponding post-apply property
(fee deducted, tally updated, revelation tip credited) when validation passes.

## Assurance chain

```
validate.mli / apply.mli
  (spec source: interface contracts)
        ↓
ValidationTypes.v
  (abstract model: address, op_kind, 4-pass conflict_state / apply_state)
        ↓
ValidationProofs.v
  (soundness: co_valid → safe_to_apply)
        ↓
ValidationSemantics.v
  (semantic characterisation theorems — 4× per pass)
        ↓
ValidationConsistency.v
  (ground-term examples + Print Assumptions: zero axioms)
        ↓
ValidationExtraction.v
  (Rocq → OCaml)
        ↓
extraction/BinInt.ml + ValidationTypes.{ml,mli}
  (OCaml shim library: validation_model)
        ↓
test/test_validation_model.ml
  (QCheck PBT: 6 properties, 7000 iterations)
        ↓
test/integration/test_validation_conformance.ml
  (protocol conformance: C1–C6, all 4 conflict passes)
```

## Architecture: 6 layers

This spec formalises **five properties** of `validate.ml` / `apply.ml`:

### 1. Conflict-state restriction (ValidationTypes + ValidationProofs)

Each operation kind carries a key that must be unique within its pass.
`validate_op` rejects an operation whose key is already recorded in the
corresponding seen list.  `apply_op` enforces the same constraint at
application time.  The four passes are modelled symmetrically.

For manager operations this is the **1M restriction** (one manager operation
per source per block).

### 2. Conflict-free prefix implies safe application (ValidationProofs)

> `soundness_prefix : ∀ ops1 ops2, co_valid (ops1 ++ ops2) → safe_to_apply ops1`

Any prefix of a conflict-free operation list can be applied without failure.

### 3. Fee-payment soundness for manager operations (ValidationManagerOp)

When a manager operation passes validation, fee payment **always succeeds**.
This requires three per-operation preconditions to be modelled:

| Precondition | What validate.ml checks | Why fee payment needs it |
|---|---|---|
| Counter correctness | `op.counter = account.counter + 1` | Ensures the operation is not a replay |
| Balance sufficiency | `0 ≤ op.fee ≤ account.balance` | Fee is deducted unconditionally at apply time; balance must not go negative |
| Gas announcement | `0 ≤ op.gas_limit ≤ block.gas_remaining` | Block gas budget is consumed unconditionally; must not go negative |

The main theorem is:

> `validate_manager_fee_ok : wf_account acc → wf_gas gas →`
> `  validate_manager_pre acc op gas →`
> `  wf_account (apply_manager_fee acc op) ∧`
> `  (apply_manager_fee acc op).counter = acc.counter + 1 ∧`
> `  wf_gas (consume_gas gas op)`

The batch extension `validate_manager_batch_fee_ok` lifts this to lists of
manager operations, chaining counter increments and gas consumption.

### 4. Voting-operation soundness (ValidationVotingOp)

When a voting operation passes validation, the vote tally is **always updated
correctly**.  This requires two per-operation preconditions:

| Precondition | What validate.ml checks | Why tally soundness needs it |
|---|---|---|
| Period kind | `Proposals` only in `Proposal` period; `Ballot` only in `Exploration` or `Promotion` | Votes outside the valid period must not be counted |
| Voting power | `delegate.voting_power > 0` | A delegate with zero rolls has no standing |

The main theorem is:

> `validate_voting_ok : wf_tally t → validate_voting_pre period power op →`
> `  wf_tally (apply_voting_op power t op) ∧`
> `  (relevant tally field increased by exactly power) ∧`
> `  (other tally field unchanged)`

### 5. Nonce-revelation soundness (ValidationAnonymousOp)

When a nonce revelation passes validation, the revealer's tip is **always
credited**.  This requires two per-operation preconditions:

| Precondition | What the protocol checks | Why tip soundness needs it |
|---|---|---|
| Revelation window | `window_open ≤ nonce_cycle < window_close` | Nonces outside the window are rejected |
| Nonce match | `nonce_to_hash(nonce) = committed_hash ∧ ¬already_revealed` | Only the correct nonce unlocks the tip |

The main theorem is:

> `validate_anonymous_ok : wf_rev_account acc → validate_anonymous_pre w entry n_cycle n →`
> `  wf_rev_account (apply_revelation acc) ∧`
> `  (apply_revelation acc).(rev_balance) = acc.(rev_balance) + revelation_tip ∧`
> `  (mark_revealed entry).(already_revealed) = true`

**Abstract parameters**: `revelation_tip` and `nonce_to_hash` are declared as
`Parameter` values.  The spec is sound for *any* positive tip and *any* hash
function — parametricity matches the protocol's configurable constants.

### Out of scope (intentional)

**Signature validity** — `validate.ml` also checks that each manager operation
carries a valid signature.  Signature validity is orthogonal to the three
preconditions above and does not affect whether fee payment succeeds (fee
payment occurs unconditionally after signature verification passes).  It is
not modelled here.

**Arbitrary-subset soundness** — the validate.mli interface documents the
invariant that *any subset* of a validated batch can be applied.  This is
strictly stronger than prefix soundness and would require a permutation
theorem (commutativity of conflict-state update).  `soundness_prefix` captures
the ordered prefix case; permutation soundness is left as future work.

---

## Model layers

### Layer 1 — Types (ValidationTypes.v)

The model identifies five operation kinds matching the five validation
passes in `validate.mli`.  All keyed operations (`OpConsensus key`,
`OpVoting key`, `OpAnonymous key`, `OpManager src`) carry a key that must
be unique within their respective pass.  `OpNoop` is always allowed.

`conflict_state` is a 4-field record with one seen list per pass.
`validate_op` prepends the key to the appropriate seen list on success,
or returns the matching `*Conflict` error if the key is already present.

### Layer 2 — Proofs (ValidationProofs.v)

The main theorem is:

> `soundness : ∀ ops, co_valid ops → safe_to_apply ops`

The proof goes through five key lemmas:
1. `validate_all_X_ok` (X = consensus, voting, anonymous, managers): if
   `validate_all cs ops = inr cs'`, then the X-keys in `ops` are pairwise
   distinct (`NoDup`) and disjoint from `cs.X_seen`.
2. `apply_all_nodups_ok`: if `NoDup` + disjoint hold for **all four passes**,
   then `apply_all st ops = Some _`.

### Layer 3 — Semantics (ValidationSemantics.v)

Characterises per-operation behaviour for each of the four passes:
- `validate_op_X_conflict_iff`: X-conflict ↔ key already in X_seen
- `validate_op_X_extends`: success prepends key to X_seen

### Layer 4 — Consistency (ValidationConsistency.v)

13 ground-term examples verified by `reflexivity`, covering:
- Each of the four conflict error constructors (`ConsensusConflict`, etc.)
- Mixed valid sequences using all four passes
- apply_all success and failure

`Print Assumptions` on 7 theorems confirms zero axioms beyond the global context.

### Layer 5 — Extraction + QCheck (extraction/ + test/)

The extracted OCaml functions are identical to the Rocq definitions.
QCheck exercises 7000 randomly generated op lists against 6 proved
properties, including one property per conflict pass.

### Layer 6 — Integration conformance (test_validation_conformance.ml)

C1–C6 link the model to the running protocol:
- C2 (manager): `Manager_restriction` matches `ManagerConflict`
- C4 (consensus): `Conflicting_consensus_operation` matches `ConsensusConflict`
- C5 (voting): `Conflicting_proposals` matches `VotingConflict`
- C6 (anonymous): `Conflicting_nonce_revelation` matches `AnonymousConflict`

## Trust base

Trusted: Rocq kernel, OCaml type system, protocol tests harness.

Zero `Admitted`:
```
Print Assumptions soundness.                        (* Closed under the global context *)
Print Assumptions soundness_prefix.                 (* Closed under the global context *)
Print Assumptions validate_op_consensus_conflict_iff. (* Closed *)
Print Assumptions validate_op_manager_conflict_iff.   (* Closed *)
Print Assumptions apply_op_manager_conflict_iff.      (* Closed *)
Print Assumptions co_valid_nil.                       (* Closed *)
Print Assumptions validate_all_suffix_ok.             (* Closed *)
```

## Known gaps

**Abstract addresses** — the model uses `Z` (integers) as keys; the protocol
uses typed keys (`Slot.t`, `Public_key_hash.t`, `Raw_level.t`, etc.).  The
conformance tests (C1–C6) cover structural properties without encoding keys
numerically.

**Signature validity** — not modelled; see Scope §out of scope above.

**Arbitrary-subset soundness** — prefix soundness is proved; full permutation
soundness is future work.

## Key proof engineering lessons

1. **`simpl` normalises `Z.eqb` to `Zeq_bool`** in Rocq 9, breaking
   `rewrite`-based proofs.  Use `cbn [specific_fun]` instead.

2. **4 separate `validate_all_X_ok` lemmas** scale better than one combined
   induction: each lemma handles exactly one pass as the "own" case and
   defers to `validate_op_X_ok` for the field-equality transfer in the
   "other pass" cases.

3. **`apply_all_nodups_ok` with 8 hypotheses** (NoDup + disjoint × 4 passes):
   use `cbn [apply_all apply_op]` then `rewrite HnotX` (the not-in result
   from the relevant `apply_op_X_ok` lemma) to step through each apply.
