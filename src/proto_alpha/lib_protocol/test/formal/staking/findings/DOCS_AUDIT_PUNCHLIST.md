# Docs / hygiene audit — punchlist

Findings from the April 2026 audit of the staking formal component on
branch `zaynah@formal-experiments2`, scoped to what an external
reviewer would flag in the in-branch documentation and proof-structure
framing. Items are independent and can be landed in any order.

See also: `UNCOVERED_EDGE_CASES.md` (coverage gaps, separate concern)
and `COVERAGE_INSTRUCTIONS.md` (task mandates A/B/C).

## Summary table

| # | Item | Severity | Scope | Cost |
|---|---|---|---|---|
| D.1 | Stale "Admitted" comments contradicting the code | High | 3 comments in 3 .v files | 15 min |
| D.2 | "Layer 3 forward simulation" overstates architectural content | Medium | METHODOLOGY, STATUS, REPORT | 30 min |
| D.3 | `param_wf` is a trust root and missing from trust-root lists | Medium | docs + 1 new Qed lemma | 1 d |
| D.4 | `P12 ≡ P1/T7` — rename or retire | Low | METHODOLOGY, STATUS | 15 min |
| D.5 | Conditional/soft bridge lemmas vs strict-equality policy | Medium | CONFORMANCE_POLICY reconciliation OR tightened proofs | 1 d |
| D.6 | Extraction coverage 43 % on `StakingModelZ.ml` | Medium | bisect_ppx wiring + analysis | 1 d |
| D.7 | STATUS "Test intensity" headline conflates liveness with conformance | Low | STATUS rewrite | 20 min |
| D.8 | Separate "proof progress" from "tooling research" in reporting | Low | BENCHMARKS, JOURNAL convention | 20 min |

Items D.1, D.2, D.4, D.7, D.8 are documentation-only edits.
D.3, D.5, D.6 involve proof or test work.

Total to close all documentation-only items: ≈ 2 hours.
Total to close all items including proof/test work: ≈ 3 days.

---

## D.1 — Stale "Admitted" comments

**Severity:** High — reviewer-visible contradiction between comments
and code.

**Problem.** Three places in `theories/` claim proofs are Admitted that
are in fact closed at Qed. A reviewer reading the docstrings in
natural order registers "partial" before reading the proofs. `STATUS.md`
rows 42–46 already confirm all relevant lemmas are at Qed.

Locations:

- `ConsensusStakingSpec.v:1337` — inline comment *"P1 for T2–T7 — Left
  Admitted pending Layer 2 helper lemmas"*, followed immediately by
  `Lemma do_request_unstake_wf` closed at Qed on line 1431.
- `ConsensusStakingModel.v:3` — header docstring *"proves Admitted
  properties"*.
- `ConsensusStakingRefinement.v:24–27` — *"What G3 does NOT yet
  provide: Closure of the spec-level Admitted (P1/T2–T6, P3, P4, P6)"*.

**Fix.** Delete the vestigial comments (or rewrite in the past tense:
"The Layer-1 proofs originally required `param_wf`; they are now
discharged directly without it"). No proof changes.

**Acceptance.** `grep -nE "Admitted" theories/*.v` returns only the
legitimate uses (Finding 22 counterexample theorem, and any comments
that reference `Admitted` historically but are clearly dated).

---

## D.2 — "Layer 3: Forward simulation" overstates content

**Severity:** Medium — naming issue that invites the wrong comparison.

**Problem.** `ConsensusStakingRefinement.v:6` itself documents:
*"both layers share `staking_state`, α is the identity"*. Each
`sim_step_do_T` is a one-line `model_to_spec ∘ do_T_model_wf`. The
`simulation_holds` record is a bundle; `staking_simulation` closes
with `refine {…}. Qed.` — pure bookkeeping.

What is actually happening: Layer 2 is a **strengthened hypothesis**
(`model_wf = wf_state ∧ param_wf ∧ budget_ok ∧ hist_nn ∧ pending_nn ∧
hist_le`), not a new representation. The "refinement" theorem
transfers `model_wf` → `wf_state` on the post-state.

This is fine engineering; the wording invites comparison to CompCert-
style data-refinement passes, which is not what is there.

**Fix.** In `METHODOLOGY.md §"Layer 3"` and `STATUS.md §"Assurance
chain"` and `REPORT.md §"2. Five-layer architecture"`, rename or
reframe. Options:

- "Layer 3: Assumption-strengthening transfer theorem" (descriptive).
- "Layer 3: `model_wf → wf_state` post-state transfer" (mechanistic).
- Keep "forward simulation" but add a one-paragraph note disclosing
  `α = id` and that both layers share `staking_state`.

**Acceptance.** A reader of `METHODOLOGY.md §"Layer 3"` alone
understands that no data-representation change occurs between Layers 1
and 2.

---

## D.3 — `param_wf` is an unacknowledged trust root

**Severity:** Medium — the conditional-vs-unconditional distinction
matters for the project's headline claim.

**Problem.** `METHODOLOGY.md:28–30` and `STATUS.md:143–155` list the
trust root as (Zarith/GMP, OCaml runtime/compiler, Rocq extractor,
`proto_alpha` as reference semantics). Neither lists `param_wf`.

Every Layer-2 theorem carries `param_wf` as a hypothesis. `param_wf`
asserts `1 ≤ D, R, Sp`, `0 ≤ E ≤ 10^9`, `p_db ≤ P ≤ 100`, etc. These
are not proved from protocol constants. If the protocol ships a
parameter set outside these bounds, none of the `model_wf` theorems
apply.

**Fix (two parts):**

1. **Docs.** Add `param_wf` to the trust-root lists in
   `METHODOLOGY.md` and `STATUS.md`, with a one-line statement of what
   it asserts.

2. **Proof.** Write a new lemma
   `protocol_params_satisfy_param_wf : param_wf` that instantiates
   `param_wf` with the real `proto_alpha` constants and closes it at
   Qed. This promotes every Layer-2 conditional theorem to an
   unconditional theorem at the deployed parameter set. Wire this
   lemma as a sanity check at the top of
   `test/test_staking_proto_conformance.ml`.

**Acceptance.** `protocol_params_satisfy_param_wf` closes at Qed; the
trust-root lists mention `param_wf` with its role; `test_staking_proto_
conformance.ml` calls the extracted evidence at startup.

**Note.** If the instantiation does NOT close trivially (some protocol
parameter is outside `param_wf`'s range), that is itself a Finding —
classify per Phase 2.

---

## D.4 — `P12 ≡ P1/T7`

**Severity:** Low — numerical inflation.

**Problem.** `ConsensusStakingSpec.v:2085`:
```
Lemma change_delegate_wf : ...
Proof. exact do_change_delegate_wf. Qed.
```
`METHODOLOGY.md:98` self-admits: *"P12 | T7 wf (duplicates P1/T7) |
Qed"*. The headline "12 properties" is really 11 with a rename.

**Fix.** Either:

- Rename `P12` to something substantive (a distinct property that
  currently does not have a letter), OR
- Drop `P12` from the P-series, reduce headlines to "11 properties".
  Retire the `change_delegate_wf` alias or keep it purely as
  forward-compatible API.

**Acceptance.** `METHODOLOGY.md §Layer 1 table` and
`STATUS.md §"Goal status"` no longer list a duplicated property.

---

## D.5 — Conditional / soft bridge lemmas vs strict-equality policy

**Severity:** Medium — tension between a committed policy rule and the
proof obligations in `SharesProtocol.v`.

**Problem.** `CONFORMANCE_POLICY.md §"The one rule"` declares strict
integer equality, exempting only `TC_P5` (slash percentage scaled by
×100). But `SharesProtocol.v` contains two bridge lemmas that do NOT
provide strict equality in all regimes:

- `shares_of_tez_conforms` — conforms *"when the spec's `Z.min
  (ceil_div …) ts` cap is inactive"*. Under cap-active, the spec and
  proto formulas diverge and there is no Qed'd bridge.
- `slash_pct_da_bounded` — proves `proto_val − spec_val ≤ 1` (≤ 0.01 %
  under `Percentage.t`), not equality.

A reader of the policy would not expect these gaps; they are
discoverable only by reading the `SharesProtocol.v` tables.

**Fix (two paths, pick one):**

(a) **Name the gaps explicitly in `CONFORMANCE_POLICY.md`** under a
    new §"Acknowledged bridge gaps" section. Each named gap must have
    a `Remove when:` predicate (like the `Known gates` table in
    `STATUS.md`). Every protocol bump re-reviews the gaps.

(b) **Close the gaps.** Prove the cap-active branch of
    `shares_of_tez_conforms` with a dedicated lemma (likely requires a
    case split on `ceil_div (τ·ts) sf ≤ ts`). Prove
    `slash_pct_da_exact` for the general case (currently only the
    mod-free case is exact).

Path (a) is a policy edit + STATUS table entry, ~half a day. Path (b)
is proof work, ~2 days for cap-active, ~unknown for full DA exact.

**Acceptance (path a).** Both gaps listed in the new policy section
with `Remove when:` predicates; `STATUS.md §"Known gates"` has
corresponding entries; `/formal-check` Step 2d does not flag either as
orphaned.

**Acceptance (path b).** `SharesProtocol.v` lemma names no longer end
in `_bounded`; every bridge lemma is an unconditional equality.

---

## D.6 — Extraction coverage 43 % on `StakingModelZ.ml`

**Severity:** Medium — opacity about what fraction of the certified
code is actually exercised.

**Problem.** `BENCHMARKS.md` §"Code coverage" reports:

- Facade `StakingModel.ml`: 85.17 %
- Auto-extracted `StakingModelZ.ml`: **43.23 %**
- Total: 52.05 %

Over half the auto-extracted logic paths are not exercised. The
bisect_ppx recipe in `BENCHMARKS.md §2 Code coverage` is still marked
*"needs one-time setup"*; the current numbers were measured ad-hoc.

**Fix (three parts):**

1. Wire `bisect_ppx` into `extraction/dune` and `test/dune` as a
   build-time instrumentation backend. Recipe is in `BENCHMARKS.md §2`;
   execute it.
2. Re-measure coverage after the full test suite runs, including the
   bake-off drivers. Split the report into "dead after extraction"
   vs "reachable but not hit".
3. For dead-after-extraction paths: eliminate via
   `Extract Inlined Constant` or refactor the spec to remove the dead
   arm. For reachable-but-unhit: add boundary values to the generator
   (Mandate C work).

**Acceptance.** `BENCHMARKS.md §"Code coverage"` drops its *"needs
one-time setup"* note and replaces with a per-run coverage row.
Headline changes from "52 %" to two separate numbers (facade, model),
with the gap between measured-reachable and measured-hit classified.

---

## D.7 — STATUS "Test intensity" headline conflates liveness with conformance

**Severity:** Low — misleading headline for readers who only read the
summary.

**Problem.** `STATUS.md §"Test intensity"` headlines *"~52 000 scenario
instances / ~1 M model-step applications"*. Decomposition:

- 1 M = 50 K × 20 from `staking_sym_no_crash` (pure model, no
  reference). Tests *the extraction does not crash* under random
  inputs. Value: catches overflow, not conformance.
- 3 K = 200 × 15 from `ValidationMachine` against live `proto_alpha`.
  Load-bearing conformance number.
- 1.5 K = 100 × 15 boundary-biased differential.
- 24 + 10 + 10 fixed Alcotest / proto-conformance / differential.

A reader sees "1 M" and overestimates the degree of spec-vs-proto
validation by 300×.

**Fix.** Rewrite the `STATUS.md §"Test intensity"` intro paragraph so
the first number is the lockstep conformance count (3 K steps at 15-
step depth). Follow with the decomposition. Keep the 1 M as a
secondary "symbolic-only reach" metric.

**Acceptance.** The §"Test intensity" paragraph opens with the
conformance-against-proto number. The 1 M pure-model number is clearly
labelled as liveness / reach, not conformance.

---

## D.8 — Separate "proof progress" from "tooling research" in reporting

**Severity:** Low — process / reporting convention.

**Problem.** The commits of the last ~10 days are dominated by S1 /
S2-T1 / S2-T2 / S2-T3 bake-offs — QCheck2 / bam / Crowbar / Monolith /
Monolith-AFL tool comparisons on the same conformance machine. These
do not extend theorem count, invariant count, or conformance coverage.
Weekly reporting that treats them as "staking progress" overstates
proof advancement.

**Fix.** Introduce a commit-prefix convention:

- `Proto/Formal/Staking:` — proof / test / component advancement.
- `Proto/Formal/Staking/methodology:` — tooling comparisons, bake-off
  rounds, instrumentation, reporting changes.

Apply retroactively to the last ~10 bake-off commits if git policy
allows (amendments may be disallowed on shared branches). For future:
add to the cross-mandate checklist in `COVERAGE_INSTRUCTIONS.md §"Cross-
mandate checklist"` that methodology commits use the separate prefix.

**Acceptance.** `git log --oneline --grep="methodology"` surfaces
bake-off work distinctly from proof advancement work.

---

## Recommended landing order

For a documentation-only pass (≈ 2 h total):

1. **D.1** (15 min) — zero-risk, removes contradictions.
2. **D.4** (15 min) — same file family, natural companion to D.1.
3. **D.7** (20 min) — rewrites one paragraph.
4. **D.8** (20 min) — convention add, retroactive amend optional.
5. **D.2** (30 min) — rename + one new paragraph.

For the proof/test items (≈ 3 d together):

6. **D.3** (1 d) — most concrete payoff (promotes Layer 2 to
   unconditional). Runs any time after D.1.
7. **D.5** path (a) (half a day) — policy reconciliation. Or path (b)
   as a separate proof project if scheduled.
8. **D.6** (1 d) — bisect_ppx wiring + the first honest coverage
   report.

Each item is a single-concern commit. Suggested commit-message prefix
(per D.8): `Proto/Formal/Staking: docs — D.<n> <one-line>`.

On any item that surfaces an unexpected proof failure (D.3 non-trivial,
D.5 path (b) reveals a gap wider than expected, D.6 reveals dead code
that is actually reachable): fill the Finding template, stop, present.
This punchlist is not exempt from `CONFORMANCE_POLICY.md §"Failure
triage"`.
