# Coverage instructions — task templates

Drop-in task mandates for a coding-agent session (Claude or other) tasked
with strengthening coverage of the staking formal component. Each
mandate is independent after its prerequisites are satisfied and can
run in its own session / worktree / commit.

Before any mandate, the session MUST have read `AGENT_PREAMBLE.md`.

## Three mandates

| Mandate | Purpose | Blocks |
|---|---|---|
| **A — Enablers** | Fixture change + harness extensions that unlock large groups of scenarios | B, C |
| **B — Regressions** | Hand-written Alcotest regressions under `test/regressions/` for specific edge trajectories | — |
| **C — Bake-off coverage** | Generator and encoding changes that grow bam/Monolith eq-class coverage | — |

A must land first. B and C can run in parallel after A.

---

## Mandate A — Enablers

Three standalone tasks. Land each as its own commit; do not bundle.

### A.1 — S16 fixture (`p_db = 100`)

Goal: make 100%-single-Denounce slashes reachable so that Tier 1 edge
states become exercisable inside existing machinery. No generator
rewrites. No spec changes.

Task:
1. In `test_helpers/staking_machine.ml`, where `params` default is
   constructed (around line 120), add a second fixture:
   ```
   let params_pdb100 : params = { params_default with p_db = Pct.of_int 100 }
   ```
   Add a corresponding `env_pdb100` following the existing `env` pattern
   (check whether `env` is a record constructed from `params` + baker
   addresses, or a function — match the current shape).
2. Under `test/`, add `test_staking_pbt_pdb100.ml` — same body as
   `test_staking_pbt.ml` but bound to `env_pdb100`. Keep the same 200 ×
   15 `ValidationMachine` cadence.
3. Wire into `test/dune`.
4. `dune build && dune exec .../test_staking_pbt_pdb100.exe`.

Expected outcomes:
- GREEN: document in `report/BENCHMARKS.md` §"Parameter-edge coverage" and
  proceed to A.2 or B.1.
- RED: this is a spec-vs-proto divergence at the `p_db = 100` boundary.
  Fill the Finding template per `policy/CONFORMANCE_POLICY.md` §"Finding
  template", stop, alert user.

Scope discipline: do NOT touch files under `theories/`, do NOT modify
any other test, do NOT add this to `test_staking_pbt.ml` as a second
run (keep fixtures isolated for bisect cleanliness).

### A.2 — Graduate `ChangeDelegate` to `ValidationMachine`

Goal: make `ChangeDelegate` a real conformance step against live
`proto_alpha`. Currently symbolic-only per `staking_machine.ml:412–416`
and `METHODOLOGY.md` §"How coverage is broadened".

Read first:
- `staking_machine.ml:412–416` — the `raise` in
  `ValidationMachine.apply_step` for `ChangeDelegate`.
- `staking_machine.ml:296–301` — `SymbolicMachine.apply_step` for
  `ChangeDelegate`.
- `src/proto_alpha/lib_protocol/staking.ml` (and `staking.mli`) — find
  the concrete op. Likely `Op.delegation` with `delegate=None` or
  `Op.set_delegate`. Verify against `StakingSpec.tex` §change-delegate.

The documented reason `ChangeDelegate` is symbolic-only reads:

> "after Op.delegation removes the staker's delegation, subsequent
> ExternalStake by that account would diverge from the model in the
> concrete machine"

First verify this still holds against current `proto_alpha`. If it is
an artefact of an earlier harness, the block may no longer apply.

Two approaches — pick after reading `proto_alpha`:

(a) **Straight graduation.** Extend `ValidationMachine.apply_step`
    with a real `Op.delegation`, rebuild the context, project. Add a
    post-`ChangeDelegate` guard in the generator that disables further
    `ExternalStake` from the same `staker_addr` unless a new delegate
    is first set.

(b) **Graduation with re-delegate.** Implement `ChangeDelegate` as
    `Op.delegation(S, Some B')`, where `B'` is a second baker. This
    requires additional multi-baker machinery (the existing
    `second_baker` for Denounce forks is a starting point).

Acceptance:
- `test_staking_pbt.ml` runs with `ChangeDelegate` emitted in
  `gen_steps` (not only `gen_steps_sym`), lockstep projection passes.
- Update `METHODOLOGY.md` §"How coverage is broadened" to drop the
  "symbolic-only" caveat for `ChangeDelegate`.
- Update `STATUS.md` §"Test intensity" step-vocabulary row.

On any projection mismatch: Finding template, stop.

### A.3 — Multi-staker harness

Goal: replace the hardcoded single external staker
(`staker_addr = [2]`, `staking_machine.ml:40`) with a small pool so
Tier 2 scenarios become reachable.

Task:
1. Replace `staker_addr` with
   ```
   let staker_addrs : address list = [[2]; [3]]
   ```
   Keep `[2]` as the default "first" staker so existing tests do not
   change behaviour.
2. Generator: `genopt_external_stake`, `genopt_external_unstake`,
   `genopt_change_delegate` take a `staker : address` argument. The
   `gen_steps` wrapper samples one staker uniformly per step.
3. Thread `staker` through `SymbolicMachine.apply_step` and
   `ValidationMachine.apply_step`. `ValidationMachine` keeps a map
   `address → Account.t` for the real protocol accounts.
4. Projection: run the three projection checks for **each** staker
   in `staker_addrs` after every step.

Acceptance:
- Existing `test_staking_pbt.ml` passes unchanged (single-staker
  behaviour preserved by default).
- New `test_staking_pbt_multi.ml` runs 200 × 15 with two stakers, all
  pass.
- Add `report/BENCHMARKS.md` note: per-staker projection is a new coverage
  axis.

Land as a standalone commit.

---

## Mandate B — Regressions

Hand-written Alcotest scenarios under `test/regressions/`, each tied to
a specific edge trajectory. Template below, then per-scenario specifics.

### Template (per scenario)

Goal: add a fixed regression for `<scenario id>`.

Read:
- `test/regressions/test_staking_finding_4.ml` — file shape to follow.
- `findings/UNCOVERED_EDGE_CASES.md` entry for `<scenario id>` — property and
  expected yield.
- `StakingSpec.tex` §relevant — source of truth.

Scenario: `<list of steps with cycle numbers>`.

Property to check: `<one line>`.

Assertions: strict equality, after every step, on the three projection
fields. If the scenario involves `ChangeDelegate`, depends on **A.2**
having landed. Otherwise land symbolic-only with a header comment
stating the dependency.

On RED: Finding template (symptom, classification placeholder,
side-by-side Rocq / proto), stop, alert user.

Update `STATUS.md` §"Test intensity" and `history/JOURNAL.md`.

### B.1 — S3: finalize after cross-cutting slash

Prerequisites: A.1 (if 100% slash is needed) OR acceptable at
`p_db = 50` boundary.

Scenario:
```
step 0: setup — baker B with sufficient self-stake, staker S external
step 1: ExternalStake(S → B, X)
step 2: TickCycle × (d + 1)                ; snapshot the stake
step 3: ExternalUnstake(S, all of S's shares)
step 4: TickCycle × 1                       ; request queued, not matured
step 5: Denounce(B, cycle_of_step_3)        ; slash pool including S's bucket
step 6: TickCycle × (d + r)                 ; request reaches maturity
step 7: Finalize(S)                         ; assert redeemed tez
```

Property: S's post-Finalize balance matches `proto_alpha`'s
`finalize_unstake` entrypoint exactly.

File: `test/regressions/test_staking_finding_<N>_slash_crossing_unstake.ml`.

### B.2 — S10: Denounce on last block of cycle

Scenario: bake until one block before cycle end, `ExternalStake`, bake
last block, `Denounce(cycle_just_closed)`, tick, assert projections.

File: `test/regressions/test_staking_finding_<N>_denounce_last_block.ml`.

### B.3 — S11: stake-at-boundary + Denounce-for-that-cycle

Scenario:
```
step 0: setup
step 1: ExternalStake(S, X)  ; at cycle c, last block
step 2: TickCycle             ; cycle c closes, snapshot taken
step 3: Denounce(B, c)        ; targets cycle c including the just-added stake
step 4: TickCycle × (d + 1)   ; slash applies
step 5: assert slashed fraction is exactly the model's
```

File: `test/regressions/test_staking_finding_<N>_boundary_stake_denounce.ml`.

### B.4 — S13: slash-history cap-crossing

Scenario: repeated Denounces across cycles (use `p_db` high enough or
`do_denounce` directly) driving cumulative slash to the 100% cap, then
one more Denounce. Assert cap is enforced identically in model and
protocol.

File: `test/regressions/test_staking_finding_<N>_slash_hist_cap.ml`.

### B.5 — S14: Denounce on deactivated baker

Scenario: drive baker to deactivation (follow the path in
`test_staking_finding_4.ml`), then inject a Denounce. Model should
return `None`; protocol should reject.

File: `test/regressions/test_staking_finding_<N>_denounce_deactivated.ml`.

---

## Mandate C — Bake-off coverage

Generator and encoding changes that grow bam/Monolith eq-class coverage
at S2-T3. This is NOT the same as adding fixed regressions: the goal is
to make an edge state **reachable by a random or coverage-guided walk**,
not to pin a specific trajectory.

### Template (per scenario)

Goal: strengthen bam/Monolith stateful bake-off coverage on
`<edge state>` (currently unreached in S2-T3 random walks).

Read first:
- `policy/CONFORMANCE_POLICY.md` §"The one rule", §"Tool discipline"
- `report/BENCHMARKS.md` §"S2 — Level B stateful bake-off", §"Coverage metrics"
- `test/bakeoff/bakeoff_stateful.ml` — shared harness, step-code decoder
- `test/bakeoff/stateful_bam.ml`, `stateful_monolith.ml` — per-tool drivers
- `test_helpers/staking_generator.ml` — step guards
- `test_helpers/staking_differential.ml` — boundary pools
- `test_helpers/coverage_probe.ml` — 9-dim eq-class hash

Current S2-T3 signal (last measured values from `report/BENCHMARKS.md`):
- bam: 898 eq_classes
- Monolith (random): 922
- Monolith (AFL): 38† via 112 paths

Target eq-tuple(s) NOT reached: `<specify 9-dim signature>`, e.g.

```
(self_stake_bucket = 15, sf = 0, ts > 0, forbidden = false,
 pending? = false, queue? = true, fully_slashed = true, cycle_block = N)
```

Task:

1. **Reachability.** Make the target tuple reachable in ≤ 15 steps of
   random walk. Typical levers:
   - New fixture (e.g. `p_db = 100`) if current params forbid the state.
   - Remove an over-conservative generator guard that early-returns on
     a legal state.
   - Add a dedicated `genopt_*` that constructs the state when the
     walker is near it.

2. **Boundary-value injection.** In
   `test/bakeoff/bakeoff_stateful.ml`, the arg-code → mutez decoder
   typically covers `[1, 2, k-1, k, ...]`. Add boundary values that
   steer the target tuple:
   - `baking_safe_minimum_mutez + 1`
   - `k / 2 - 1`, `k / 2 + 1`
   - full-redemption deltas for the current `sf`/`ts`
   - `0` where legal (explicit no-op steps)

3. **Verification.** Run each non-AFL tool for the S2-T3 budget
   (30 min at 100 steps/scenario per `report/BENCHMARKS.md`):
   ```
   dune exec .../stateful_bam.exe -- --budget 1800 --steps 100
   dune exec .../stateful_monolith.exe -- --budget 1800 --steps 100
   ```
   Check `coverage_probe` log: target tuple present? If not after 30
   min of bam, reachability analysis was wrong — bisect guards.

4. **(Optional) Seed the AFL corpus.** For Monolith-AFL, construct a
   hand-written `.bin` encoding the target trajectory. Place under
   `test/bakeoff/afl_corpus_seed/finding_<N>_<name>.bin`. Next
   Monolith-AFL run mutates around this seed.

5. **Report.** Append an addendum row to `report/BENCHMARKS.md`
   §"S2-T3 Level B bake-off" recording:
   - before: `<bam eq / Monolith eq>`
   - after: `<new numbers>`
   - newly-reached tuples: `<list>`
   - any divergences: Finding IDs

Scope discipline: do NOT add fixed scenarios to
`staking_differential.ml` under this mandate — those are regressions
(Mandate B), they do not strengthen random-walk coverage by themselves.
Do NOT touch `.v` files.

### C.1 through C.9

For each item in Tier 1–6 of `findings/UNCOVERED_EDGE_CASES.md` that is marked
P2/P3 and not requiring multi-staker, instantiate the template with:
- **C.1:** target the fully-slashed tuple (S2, S4, S5 unified). Lever:
  A.1 fixture must be in place.
- **C.2:** target cycle-boundary tuples (S10, S11). Lever: boundary
  values in the cycle-decoder.
- **C.3:** target slash-saturation tuples (S13). Lever: multiple
  Denounces inside the 15-step budget via boundary arg-values.
- **C.4:** target Denounce `n = N` (S17). Lever: generator variant
  that parameterises attester count.
- **C.5:** target `baker_edge = E` (S18). Lever: fixture variant.
- **C.6:** target same-cycle reward-then-Denounce (S19). Lever: new
  step-code pair that emits `Reward` + `Denounce` without a `TickCycle`.

Multi-staker items (S6–S9) depend on Mandate A.3 landing first; write
their C templates only after.

---

## Cross-mandate checklist

Before considering any mandate complete:

- [ ] `policy/CONFORMANCE_POLICY.md` §"What counts as a `lib_protocol` symbol" —
      every new `test/` executable calls at least one.
- [ ] `STATUS.md` §"Test intensity" updated.
- [ ] `report/BENCHMARKS.md` §"Coverage metrics" updated if eq-classes changed.
- [ ] `history/JOURNAL.md` one-liner for the session.
- [ ] Any new Finding has a template entry; any closed Finding has a
      resolution line.
- [ ] No new file under `model_checks/` (policy §"Directory discipline").
- [ ] No `return None`-style gate in `model_checks/`, no undocumented
      gate in `test/` (policy §"Gate lifecycle").
- [ ] No `.v` file modified unless the task is explicitly spec work.
- [ ] Commit-prefix matches the change class (see §"Commit-prefix
      convention" below).

## Commit-prefix convention

Weekly reporting and `git log`-based progress dashboards must be able
to separate *proof / test / conformance advancement* from *tooling
research* (bake-off rounds, instrumentation, reporting changes).  Both
kinds of work happen on this branch; they must not share a prefix,
otherwise "tooling research" commits inflate the apparent rate of
proof progress.

| Prefix | Scope |
|---|---|
| `Proto/Formal/Staking:` | Proof, test, conformance, or component advancement — anything that changes theorem count, invariant count, passing-test count, or extraction coverage. |
| `Proto/Formal/Staking/methodology:` | Tooling comparisons (S1 / S2-T* bake-offs), PBT-framework instrumentation, benchmark runners, CI plumbing, reporting convention changes, and the docs that describe them (report/BENCHMARKS.md, nightly-runner docs). |
| `Proto/Formal/Staking: docs — D.<n>` | Documentation-hygiene audit items (see `findings/DOCS_AUDIT_PUNCHLIST.md`). |

Rule of thumb: if the change would *not* close a row in
`findings/UNCOVERED_EDGE_CASES.md` or add a Qed'd lemma, it is methodology.

Retroactive relabelling of prior commits is NOT required (amending
merged history is disallowed on this branch).  The convention takes
effect for new commits landing from the commit that introduces this
section onward.  Audit via
`git log --oneline --grep="methodology"` to surface tooling work
distinctly.
