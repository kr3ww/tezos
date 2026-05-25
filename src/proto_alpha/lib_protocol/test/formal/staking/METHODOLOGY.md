# Methodology — Consensus Staking Formal Specification

## Goal

Provide machine-checked assurance that the consensus staking mechanism of
`proto_alpha` — seven state transitions (T1 stake, T2 request-unstake, T3 reward,
T4 tick-cycle, T5 denounce, T6 finalize, T7 change-delegate) — preserves a
7-component well-formedness invariant (`model_wf`) under all protocol parameters,
and that the executable model is a correct refinement of the abstract relational spec.

Source of truth: `StakingSpec.tex`.

## Architecture: 4 core layers + G5(c) partial

```
Layer 1  ConsensusStakingSpec.v       Abstract relational spec (T1–T7, P1–P11)
Layer 2  ConsensusStakingModel.v      Executable model with concrete wf proofs
Layer 3  ConsensusStakingRefinement.v Forward simulation spec ≡ model (Qed)
Layer 4  Extraction (Zarith)          StakingModelExtraction.v → StakingModelZ.ml
                                       + phantom-typed facade StakingModel.ml
                                       + 63 Alcotest cases (all pass)
Layer 5  SharesProtocol.v (partial)   Mechanized protocol arithmetic + 8 Qed
         (G5c)                        conformance lemmas binding spec formulas
                                       to the protocol's Tez_repr/
                                       Staking_pseudotoken_repr/Percentage math
```

Trust root: Zarith (wraps GMP), OCaml runtime/compiler, Rocq extractor,
and `proto_alpha` itself as reference semantics for the stateful PBT.
See STATUS.md "Trust root" section.

`param_wf` (bounds on the spec's section variables — `1 ≤ D, R, Sp`;
`0 ≤ E ≤ 10⁹`; `p_db ≤ P ≤ 100`; etc.) was tacitly a trust root too
because every Layer-2 theorem carries it as a hypothesis.  As of
2026-04-22 it is closed by `SharesProtocol.v:
protocol_params_satisfy_param_wf` (Qed), which instantiates each
section variable with the deployed `proto_alpha` constant and
discharges every row by `lia`.  Layer-2 conditional theorems are
therefore unconditional at the deployed parameter set.

---

## Layer 1 — Abstract relational spec (`ConsensusStakingSpec.v`)

### Type abstraction

The proto_alpha staking storage uses:
- `(baker_hash, staking_parameters) big_map` for per-baker parameters
- `(cycle, tez) map` for slash-bucket histories and unstaked-frozen buckets
- `tez` for staked/frozen/self-stake/baker-edge amounts
- `staking_pseudotoken` for pseudotoken supplies per baker

We abstract to:
- `list (Z × Z)` for all maps (assoc lists; integer addresses/cycles and amounts)
- `Z` for all scalar amounts (mutez as integers)
- `address = list Z` for baker identities (matches project convention)

All amounts are in mutez (integer units). Section variables carry all protocol
parameters: `D R G L W K E P p_db N`.

### Abstract state and well-formedness

`staking_state` is a record with 11 fields:
`stk_staked_frozen`, `stk_self_stake`, `stk_baker_edge`, `stk_total_delegated`,
`stk_unstaked_frz`, `stk_initial_frz`, `stk_slash_hist`, `stk_cycle`,
`stk_pending`, `stk_queue`, `stk_forbidden`.

`wf_state` requires 11 conditions: non-negativity of all scalar fields,
non-negativity of all map values, forbidden-implies-empty-pending invariant,
queue cycle ordering, and budget accounting.

### Shared dependencies

`StakingTypes.v` provides `address = list Z`, `staker_map = list (address × Z)`,
`pt_state` (pseudotoken state record).

`Shares.v` provides the pseudotoken operations used by T1, T2, T5:
- `stake st delta` — mint pseudotokens for a deposit
- `request_unstake st pts` — burn pseudotokens for a withdrawal request
- `apply_slash st pct` — reduce the pool by a slash percentage

### Transitions and properties

Seven functions `T1–T7 : ... → option staking_state` define the allowed state
transitions (None = guard failure).  Eleven named properties P1–P11 cover wf
preservation, exchange rate monotonicity, pseudotoken conservation, slash bounds,
and baking power arithmetic.

| Property | Statement | Status |
|----------|-----------|--------|
| P1/T1 | `do_stake` preserves `wf_state` | ✅ Qed |
| P1/T2 | `do_request_unstake` preserves `wf_state` (+ `0 <= cycle`) | ✅ Qed |
| P1/T3 | `do_reward` preserves `wf_state` (+ `param_wf`) | ✅ Qed |
| P1/T4 | `do_tick_cycle` preserves `wf_state` | ✅ Qed |
| P1/T5 | `do_denounce` preserves `wf_state` | ✅ Qed |
| P1/T6 | `do_finalize` preserves `wf_state` (+ `budget_ok`, `hist_nn`) | ✅ Qed |
| P2 | pseudotoken supply conservation | ✅ Qed |
| P3 | exchange rate non-decreasing under reward | ✅ Qed |
| P4 | exchange rate non-increasing under slash | ✅ Qed |
| P5 | last-redeemer exactness | ✅ Qed |
| P6 | slash history cap ≤ 100 (+ `hist_le` hyp) | ✅ Qed |
| P7 | finalization delay ≥ D+R cycles | ✅ Qed |
| P8 | baker edge non-negative | ✅ Qed |
| P9 | baking power ≤ voting power | ✅ Qed |
| P10 | voting power monotone | ✅ Qed |
| P11 | slash percentage ≤ P | ✅ Qed |

---

## Layer 2 — Executable model (`ConsensusStakingModel.v`)

### model_wf — strengthened invariant

`model_wf` extends `wf_state` with six additional components:

```
model_wf sigma :=
  wf_state sigma        (* 11-component structural wf *)
  /\ param_wf           (* protocol parameter bounds *)
  /\ budget_ok sigma    (* per-cycle bucket accounting *)
  /\ 0 <= stk_cycle sigma
  /\ Forall (fun p => 0 <= snd p) (stk_slash_hist sigma)   (* C5: hist_nn *)
  /\ Forall (fun mp => 0 <= snd mp) (stk_pending sigma)    (* C6: pending_nn *)
  /\ Forall (fun p => snd p <= 100) (stk_slash_hist sigma) (* C7: hist_le *)
```

Order of C5–C7 matters: `pending_nn` must precede `hist_le` so proofs that
pass both unchanged can use `exact Hpend` to fill the tail conjunction at once.

### Transition wf lemmas

All eight proved lemmas follow the same pattern:
```
Lemma do_X_model_wf : ... → model_wf sigma → do_X ... sigma = Some sigma' → model_wf sigma'.
```

Key helper lemmas: `slash_buckets_nonneg`, `do_slash_split_a_own_le`,
`do_slash_split_a_ext_le` (case-split on `0 ≤ a_tot` vs `a_tot < 0`),
`do_eff_pct_le_100`, `Forall_cmap_set_le`.

---

## Layer 3 — Forward simulation (`ConsensusStakingRefinement.v`)

### What this layer is (and is not)

"Forward simulation" is used here in its minimal textbook sense —
both layers share the same `staking_state` type, the abstraction
function `α` is the identity, and each `sim_step_do_T` is a one-line
composition of `do_T_model_wf` with `model_to_spec`.  There is **no
data-representation change** between Layer 1 and Layer 2; calling
Layer 3 "forward simulation" is accurate as a category label, but it
invites comparison to CompCert-style data-refinement passes, which
is not what this layer does.

Mechanistically, Layer 3 is an **assumption-strengthening transfer
theorem**:

```
Layer 2:   model_wf σ  ──do_T──>  model_wf σ'
               │                       │
               α = id                  α = id
               ↓                       ↓
Layer 1:   wf_state σ  ──do_T──>  wf_state σ'
```

where `model_wf ≡ wf_state ∧ param_wf ∧ budget_ok ∧ 0 ≤ stk_cycle ∧
hist_nn ∧ pending_nn ∧ hist_le`.  `model_to_spec` projects the first
conjunct; each `sim_step_do_T` invokes the Layer-2 `do_T_model_wf`
lemma and applies `model_to_spec` to the result.

### Why the layer is worthwhile

Even though α is identity, the layer earns its place:

- It records that every Layer-2 wf-preservation theorem implies the
  corresponding Layer-1 theorem without re-doing the proof.  A reader
  who only reads Layer 1 gets `wf_state σ' → wf_state σ` closure
  by applying `sim_step_do_T` to the Layer-2 evidence.
- It documents the precise extra hypotheses (`param_wf`, `budget_ok`,
  etc.) required to discharge the Layer-1 obligations — these are
  otherwise invisible if you read Layer 1 in isolation.
- It is the natural extension point if a later protocol bump
  introduces a genuine data-refinement (e.g. switching from `list
  (Z × Z)` to a finite map representation); the existing
  `simulation_holds` record would then carry a non-trivial `α`.

### What this layer is NOT

- It is not a proof that the **extracted OCaml** model implements
  the spec — that correspondence is witnessed by Rocq's extractor
  (trust root) plus Layer 5 (`SharesProtocol.v`) arithmetic lemmas.
- It does not transfer any safety property beyond `wf_state`
  preservation; per-property transfers (P2–P11) are not part of the
  simulation record.

---

## Key Rocq proof techniques

### Rocq 9.1 tactic replacements

| Coq 8.x / Lean | Rocq 9.x replacement |
|----------------|----------------------|
| `nlinarith` | not always available; use `nia` or `Z.mul_nonneg_nonneg` + case splits + `lia` |
| `nia` | **available in Rocq 9.1** via the Micromega plugin (`From Stdlib Require Import Lia.` auto-imports it).  Used in `SharesProtocol.v` for mul-equality reasoning.  Still fails on some `Z.div`/`Z.mod` nonlinearities — combine with explicit `Z.div_mod` or a `replace + lia` hop. |
| `linarith` (alone) | use `lia` (strictly stronger, always available) |
| `Z.div_nonneg` | `Z_div_nonneg_nonneg` |
| `Z.mod_nonneg` | `Z.mod_pos_bound` (gives both bounds `0 ≤ r < b`) |
| `Z.le_or_lt` | `Z.le_gt_cases` |

Pattern for `0 ≤ n * n`:
```rocq
destruct (Z.le_gt_cases 0 n) as [Hn|Hn].
- apply Z.mul_nonneg_nonneg; exact Hn.
- replace (n * n) with ((-n) * (-n)) by ring.
  apply Z.mul_nonneg_nonneg; lia.
```

### Let-binding contamination (Rocq 9.1 section variables)

When a lemma is proved with `lia` inside a section containing `Let` bindings
(e.g., `Let K_eff := Z.min (G * 1000000) K`), Rocq generalises the exported
lemma over the free variables of those bindings, adding extra explicit `Z`
parameters.

**Symptom**: `apply lemma in H` silently creates unsolved Z evars; `Qed` reports
"remaining open goals" with no earlier tactic error.

**Diagnosis**:
```rocq
Set Printing Implicit.
Check @ConsensusStakingSpec.ltb_false_nonneg.
(* If it starts "Z -> Z -> Z -> ..." those are the contamination params *)
```

**Fix**: provide the extra parameters explicitly:
```rocq
(* Bad — creates 3 shelved Z evars *)
apply ltb_false_nonneg in Hrho.

(* Good — G K N are the model section's own Variables *)
apply (ltb_false_nonneg G K N) in Hrho.
```

### `set` vs `fold` in hypotheses

`set (x := e)` only substitutes in the **goal**, not in hypotheses. After `set`,
use `fold x in H` explicitly before any `rewrite H` or `apply` that mentions `x`.

### `destruct e eqn:H` substitutes into all hypotheses

`destruct e eqn:H` replaces all definitionally-equal occurrences of `e` in
hypotheses immediately (via kernel conversion).  If you need the equation form
later, save with `pose proof H as Heq` before the destruct — `rewrite eqn in H`
will fail because the substitution was already done.

### `cbv iota` (not `simpl`) for if-reduction

`cbv iota` reduces `if true/false then X else Y` without delta-unfolding
transparent set-variables.  `simpl` unfolds transparent definitions and can
cascade through `set`-variables, causing goals to expand unexpectedly.

### `change` for definitional equality

`change <goal>` accepts the new form via kernel definitional equality, even when
the current goal has an expanded form.  Useful to fold back after `unfold`
cascades.  Example:

```rocq
unfold remaining.
apply Forall_filter_subset.
change (Forall (fun mp => 0 <= snd mp) (stk_pending s2)).
rewrite Hpend_s2.
exact Hpend.
```

### Conjunction goals

Rocq's `/\` is right-associative: `A /\ B /\ C /\ D = A /\ (B /\ (C /\ D))`.
Use `refine (conj _ (conj _ ...))` to generate a fixed number of subgoals, or
`repeat split` followed by bullets.  Count conjuncts carefully before choosing
a proof shape.

### `simpl.` before `repeat split` in Forall goals

After `constructor.` in a Forall proof, the first subgoal is a beta-redex like
`(fun r => 0 <= ureq_tez r /\ ...) h`.  `lia` cannot fire on projected terms
without first running `simpl.` to reduce the application.

---

## Extraction to OCaml (Layer 4)

### `List.fold_left` argument order

Rocq's `List.fold_left` has signature `(A → B → A) → list B → A → A`
(list before accumulator), while OCaml's `List.fold_left` has
`('a → 'b → 'a) → 'a → 'b list → 'a` (accumulator before list).

**Wrong** (type error on generated code):
```rocq
Extract Inlined Constant List.fold_left => "List.fold_left".
```

**Correct** (swap list/accumulator arguments):
```rocq
Extract Inlined Constant List.fold_left =>
  "(fun f l a -> List.fold_left f a l)".
```

### `Z.compare` vs comparison-type pattern matches

Do NOT extract `Z.compare => "Int.compare"` (returns `int`) if any function
in the dependency chain pattern-matches on the `comparison` variant (`Eq | Lt | Gt`).
The generated code will produce a type error (`int` where `comparison` expected).

Instead, inline the specific comparison predicates you need:
```rocq
Extract Inlined Constant Z.geb => "(fun x y -> x >= y)".
Extract Inlined Constant Z.gtb => "(fun x y -> x > y)".
```

### `nat` for fuel counters

Functions that use `nat` for fuel (like `slash_buckets_n`) should be mapped to `int`
for efficiency:
```rocq
Extract Inductive nat => "int" ["0" "(fun x -> x + 1)"]
  "(fun fz fs n -> if n = 0 then fz () else fs (n - 1))".
Extract Inlined Constant Z.to_nat =>
  "(fun z -> if Big_int_Z.sign_big_int z <= 0 then 0 else Big_int_Z.int_of_big_int z)".
Extract Inlined Constant Nat.add  => "(+)".
```

### Zarith extraction (2026-04-21)

The extraction target was switched from OCaml `int` to `Big_int_Z.big_int`
(Zarith) by importing `ExtrOcamlZBigInt`.  Motivation: the extracted
slash arithmetic `a_tot * self_stake` silently overflowed OCaml's 63-bit
`int` at ~15B mutez, causing model/protocol divergence.  Zarith uses
arbitrary-precision integers, eliminating that class of bug.

The hand-written facade `extraction/StakingModel.ml` converts
`Big_int_Z.big_int` ↔ OCaml `int` at the consumer boundary, with a
runtime bounds check (`[min_int, max_int]`) that raises on any value
outside the expected domain.

### Phantom-typed facade (2026-04-21)

On top of the Zarith extraction, the facade also exposes domain values
as `private int` phantom types:

| Phantom | Purpose | Used for |
|---------|---------|----------|
| `Mutez.t` | monetary amounts | `stk_self_stake`, `stk_staked_frozen`, `stk_baker_edge`, `stk_delegated`, `ureq_tez`, `stk_initial_frz` values, `stk_unstaked_frz` values |
| `Shares.t` | pseudotoken counts | `stk_total_shares`, ledger values, `staker_lookup` return, `do_mint`/`shares_of_tez` return |
| `Cycle.t` | cycle numbers | `stk_cycle`, `ureq_cycle`, cycle-map keys |
| `Pct.t` | slash/edge percentages | `stk_slash_hist` values, `stk_pending` values, `do_slash_pct` return |

Each module exports `of_int`, `to_int`, `zero`, the comparison operators
(`<`, `<=`, `>`, `>=`, `=`), and per-type arithmetic.  Because the types
are `private int`, runtime cost is zero — only the type-checker sees the
distinction.  This prevented Finding-3-class bugs (shares passed where
tez was expected) after a historical test-harness bug produced ~4M mutez
of drift (see differential-findings memory).

---

## Layer 5 (G5c) — mechanized protocol arithmetic (`SharesProtocol.v`)

Bridges the gap between the Rocq model's arithmetic primitives and the
actual protocol's OCaml arithmetic, function-by-function, with Qed proofs.

| Lemma | Claim |
|-------|-------|
| `mint_conforms` | `do_mint δ sf ts = floor(ts·δ / sf)` equals `Staking_pseudotoken_repr.mul_ratio ~rounding:`Down ts ~num:δ ~den:sf` (under `0 < sf, 0 < ts`) |
| `redeem_conforms` | `do_redeem u sf ts = floor(u·sf / ts)` equals `Tez_repr.mul_ratio ~rounding:`Down sf ~num:u ~den:ts` (under `0 < ts`) |
| `shares_of_tez_conforms` | spec's tez→shares for unstake matches the protocol's ceil-based formula **when the spec's `Z.min (ceil_div …) ts` cap is inactive** (i.e. `ceil_div (τ·ts) sf ≤ ts`) |
| `allowed_ext_conforms` | spec's `allowed_ext G K σ = min(stk_staked_frozen, self·K_eff/10⁶)` matches `Full_staking_balance_repr.allowed_staked_frozen` |
| `slash_split_conforms` | spec's `do_slash_split` matches the protocol's `share` split (`mul_ratio` with `Towards_baker` rounding + `min own_frozen` cap) |
| `slash_pct_db_conforms` | double-baking slash percentage is the stored `p_db` on both sides |
| `slash_pct_da_exact` | double-attestation slash pct: spec (floor) = proto (ceil) when `(n²·P) mod T² = 0` |
| `slash_pct_da_bounded` | general case: `proto_val - spec_val ≤ 1` (at most 1 unit of percentage = 0.01% under proto's Percentage.t) |

All eight at Qed, zero `Admitted`.  Gate dropped in the test generator
(`genopt_denounce_val`) after these proofs were in place.

---

## Testing Strategy (Layer 4)

Layer 4 provides executable assurance through three complementary test suites,
each with a distinct purpose and coverage scope.

### Conformance shape — what every test asserts

Every conformance test — Alcotest, protocol conformance, stateful PBT, S1/S2
bake-off — has the same logical shape:

```
given   scenario S
compute mod_out  = extracted_model.apply(S)
        impl_out = live_proto_alpha.apply(S)    (or manually computed, for Alcotest)
assert  mod_out = impl_out                      # strict integer equality
```

The comparator is **strict equality** on integer-valued fields
(`Mutez = int64`, `Shares = Z`) — no tolerance, no similarity, no rounding
slack.  The extracted model and the protocol operate on the same exact-integer
types, so any mismatch is a real spec/implementation divergence.  The single
exception is **TC_P5** (slash percentage): the spec uses 1 %-granularity,
`proto_alpha` uses 0.01 %, compared via `floor(proto * 100) = model` — still an
exact, scaled equality.

For stateful tests the assertion is applied **after every step**, not only at
the end: a scenario `S = [step₁; …; step_N]` must keep `σᵢ` in lockstep with
`blkᵢ` for all `i`.  See `report/BENCHMARKS.md §Test-shape primer` for pseudo-code by
tier.

### Alcotest conformance tests (`test_staking_conformance.ml`)

Hand-written deterministic scenarios that pin exact arithmetic formulas.  Each
test constructs a concrete `staking_state`, calls one or more model functions,
and checks specific field values against manually computed expected values.

**Purpose**: catch formula regressions and document the exact arithmetic
(slash percentages, pseudotoken mint/redeem rates, queue-entry contents).

**Coverage**: TC1–TC3 slash formula; TC4–TC5 stake field updates; TC6–TC7
reward split; TC7–TC8 unstake/finalize queue; TC9 denounce pending; TC10
change_delegate redeem; TC11–TC12 multi-step flows; TC13 max-slash
staked_frozen reduction; TC14 two denounces applied in one tick; TC15
change_delegate → finalize full lifecycle.

### Protocol conformance tests (`test_staking_proto_conformance.ml`)

Tests that call live `proto_alpha` functions and compare against the extracted
model on the same inputs.  Unlike Alcotest tests, expected values are *not*
hardcoded — they come directly from the protocol.

**Purpose**: certify that the model's arithmetic agrees with the protocol
implementation on every formula that appears in both (pseudotoken mint/redeem,
slash percentage, multi-step scenarios).

**Coverage**: TC_P1–TC_P5 arithmetic (mint, boot mint, redeem, slash
formulas at/below threshold); TC_P6–TC_P10 multi-step scenarios
(stake→reward→unstake, denounce→tick→slash, cumulative slash cap,
change_delegate redeem).

### Stateful PBT (`test_staking_pbt.ml`)

QCheck2 property-based tests that generate thousands of random multi-step
scenarios and check two distinct properties.

**Why two machines:**

The *SymbolicMachine* (50,000 runs × 20 steps) operates entirely on the
extracted OCaml model — no protocol context, no `Lwt`.  It checks that the
model never crashes on any reachable state: every generated step passes the
model guard before being emitted, so a `None` return from the model indicates a
logic error in the generator.  Property: *no crash*.  Fast (~1 s) and explores
a vast portion of the reachable state space.

The *ValidationMachine* (200 runs × 15 steps) runs the *same* step sequence
through both the model and `Block.bake` (the real protocol) in lockstep.
After every step it checks that three projection fields agree:
`stk_self_stake = own_frozen(baker)`,
`stk_staked_frozen = external_frozen(baker)`,
`stk_total_shares = staking_denominator(baker)`.
Property: *model tracks protocol on reachable trajectories*.  This is the
direct conformance claim.  It is expensive (~20 s for 200 scenarios) because
each step involves a full consensus round.

**How coverage is broadened**: adding new step *types* to the generator reaches
new transitions.  Denounce was added in v2 as a real ValidationMachine step
(fork blocks + `Op.double_baking`; see Finding 4 / 4f resolutions).
**ChangeDelegate** was graduated in v4 (Mandate A.2, 2026-04-22): it is now a
real ValidationMachine step via `Op.delegation staker None`, verified by
`test/regressions/test_staking_a2_change_delegate_conformance.ml`.  The step
is NOT added to the random `genopt_step` generator because a subsequent
`ExternalStake` from the same undelegated staker succeeds in the spec but
errors in proto (the staker has no delegate) — a legitimate spec-vs-proto
divergence at the undelegated state.  Regression tests that do not chain
`ChangeDelegate` with `ExternalStake` exercise it as a faithful conformance
step; a follow-up mandate can wire in the full re-delegate variant
(approach (b) in `COVERAGE_INSTRUCTIONS.md §A.2`) for random-walk coverage.
ValidationMachine coverage: SelfStake, ExternalStake, SelfUnstake,
ExternalUnstake, TickCycle, Finalize, Denounce, Reactivate, **ChangeDelegate**.
SymbolicMachine covers the same plus the symbolic-only cases.

**Generator design**: the generator state IS the `staking_state` — every
candidate step is validated against the model before being emitted.  Shrinking
removes tail elements (any prefix of a valid scenario is also valid).  Key
guard: `genopt_external_stake` checks `sf > 0 || ts = 0` to avoid `do_mint`
division-by-zero when slashing reduces `stk_staked_frozen` to 0 while shares
remain outstanding.  `genopt_denounce_val` additionally gates on
`self_stake ≥ baking_safe_minimum_mutez` (= 15B) so the two-baker test
setup can reliably find round-0 slots for Denounce forks within
`default_max_round = 64`.

### Differential-mode suite (`staking_differential.ml`)

Boundary-biased generators + 10 hand-crafted fixed scenarios target
specific divergence classes (dust rounding, cycle-transition timing,
maturity boundary off-by-one, slash + drain, share round-trip, etc.).
Ran after the baseline PBT in the same executable; +11 Alcotest cases
(1 biased PBT + 10 fixed scenarios).

### Runtime `model_wf` check

`ValidationMachine.apply_step` calls `check_model_wf n'` after every
step.  This asserts the run-time correspondence of the Rocq `model_wf`
invariant: non-negativity of `stk_staked_frozen`, `stk_total_shares`,
`stk_self_stake`, and `current_cycle` (the latter on the network record,
post-Stage-A+C 2026-04-30; previously checked as `stk_cycle` on the
per-pool state); `ts = 0 → sf = 0` (correct direction — the reverse
fails for the fully-slashed case, which the spec's `do_request_unstake`
Sub-case A handles explicitly); `stk_slash_hist` values in `[0, 100]`;
non-negative `stk_pending` and unstake-queue entries.  Loud failure via
`QCheck2.Test.fail_reportf` if violated.

---

### Section variables as leading OCaml arguments

After `Section ConsensusStaking` closes, each exported function gains
the section variables it uses as leading arguments.  Stage A+C
(2026-04-30) lifted `stk_cycle` off the per-pool state to the
network-level `current_cycle`, so cycle-aware transitions take
`cycle : Z` as an explicit (non-section-var) parameter.  Stage B
(2026-05-01) lifted `stk_active_stake_snap` to the network-level
`net_selection`, so reward transitions take `snap : Z*Z` as an explicit
parameter (the cycle/RightsDelay-based lookup happens at network level
in `do_reward_net`).  Current shapes:

| Function | Leading OCaml int args (section vars) | Then |
|----------|---------------------------------------|------|
| `do_stake` | `k` | `delegate caller delta sigma` |
| `do_request_unstake` | (none) | `delegate caller tau cycle sigma` |
| `do_reward` | `g k e` | `snap rho sigma` |
| `tick_pool_cycle_end` | `rights_delay tolerable_inactivity g k e` | `snap cycle rho sigma` |
| `do_denounce` | `r p p_db n` | `m mb cycle sigma` |
| `do_finalize` | `d r sp` | `staker c cycle sigma` |
| `do_change_delegate` | (none) | `caller cycle sigma` |
| `do_reactivate` | (none) | `cycle sigma` |
| `do_set_delegate` | (none) | `delegate caller sigma` |
| `apply_one_pending` | `g k` | `sigma mp` |
| `do_slash_pct` | `p p_db n` | `mb` |
| `do_reward_net` (network) | `rights_delay g k e` | `b rho n` |
| `do_global_tick` (network) | `rights_delay tolerable_inactivity g l w k e` | `rho n` |
| `net_sel_lookup` (network) | (none) | `b n` |
| `net_sel_set` (network) | (none) | `b c v n` |

Stage A+C removed `do_tick_cycle` (renamed → `tick_pool_cycle_end`, no
internal cycle bump); `do_global_tick` is the network-level replacement
that bumps `current_cycle` and fans out the per-pool tick.  Stage B
extends `do_global_tick` to atomically refresh `net_selection` for every
baker during the fan-out (matches proto's
`Stake_distribution.snapshot_at_cycle_end`).  Note that `do_global_tick`
keeps L/W in its leading args (still needed inside the fan-out for
`do_apply_limits` when computing the new snap pair); only the per-pool
`tick_pool_cycle_end` drops L/W since it no longer writes the snap.

For `wf` lemmas that take `param_wf` as a hypothesis (`do_reward_wf`,
`tick_pool_cycle_end_wf`, etc.), Section abstraction keeps all 13
protocol section vars (D R Sp RightsDelay TolerableInactivity G L W K E
P p_db N) — `param_wf`'s definition references all of them.  Local
Notations in the network theory files supply all 13 to these wf lemmas
even though the underlying transition only references a subset.
