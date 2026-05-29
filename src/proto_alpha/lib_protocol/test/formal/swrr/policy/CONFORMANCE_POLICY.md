# Conformance Policy — Staking Formal Component

**Standing policy** (2026-04-21). This file is the single authority on what
qualifies as a conformance test in this project.

## The one rule

**A conformance test compares the extracted certified model (produced by
Rocq `Extraction` from the spec) against the live `proto_alpha`
implementation in `src/proto_alpha/lib_protocol/`.**

Nothing else counts.  A test that compares the model to a hand-computed
integer, to a direct OCaml formula, or to itself is NOT a conformance
test — it is a *model check*.

## Corollaries

### Label immunity

Every label used in this project — **conformance, differential, attack-mode,
boundary-probe, fuzz, diagnostic** — is a synonym for conformance in the
context of this project.  A test that wears any of these labels MUST
satisfy the one rule.  If it doesn't, it's mislabelled and belongs in
`model_checks/`.

### Directory discipline

Two sibling directories, each with a defined role and enforcement.

| Directory | What it contains | Enforcement |
|---|---|---|
| `test/` | Conformance tests only | Every `.ml` executable must import and call at least one `lib_protocol` symbol (see list below). |
| `model_checks/` | Legacy model-only + spec-only tests | Executables must NOT call `lib_protocol` symbols (they may link the shared helper library for convenience, but use only pure-model functions from it). |
| `test_helpers/` | Shared utilities (machines, generators, coverage probe) | Links `lib_protocol`.  Used by both of the above.  Not itself a test directory. |

**New files under `model_checks/` are forbidden going forward.**  The
directory exists for historical continuity; every new test lands in `test/`.

### Tool discipline

Every new conformance test uses one of these four PBT frameworks:

- **Monolith** (F. Pottier, coverage-guided when AFL is available)
- **QCheck2** (current default)
- **bam** / **tezt-bam** (Tezos-standard PBT)
- **Crowbar** (pure-function fuzzing, optionally AFL)

Hand-written Alcotest scripts are **not a valid tool** for new coverage.
Alcotest is acceptable as the *runner* of a PBT-driven test (e.g. via
`QCheck_alcotest.to_alcotest`), but the body must be PBT-driven.

**Exception** — regression tests for specific historic bugs may be
hand-written Alcotest cases living under `test/regressions/`.  These are
still conformance (they call `lib_protocol`), just lower-effort than
PBT.  Each regression file starts with a comment linking to the original
finding in `memory/project_<component>_differential_findings.md`.

## Exploratory screens must run the proto code being formalized (2026-05-29, cont. 74)

**Validation in this project is exactly two things, and an empirical sweep is
neither:**

1. **Certification** — the spec + axiom-free Rocq proof.
2. **Conformance at high coverage** — tests proving the extracted certified
   model and the `proto_alpha` implementation produce identical behaviour over
   the widest reachable input space (the "one rule" above).

An **exploratory screen / sweep** is a *third, lesser* artefact: a cheap
GO/NO-GO **proof-strategy triage** — "is this property even true on the
reachable orbit, so is the proof route worth the Rocq investment?"  It is
**not validation** and must never be cited as such.

**THE RULE.** Even a throwaway triage screen MUST step with the **actual
protocol code being formalized** — for SWRR, `Swrr_sampler` in
`src/proto_alpha/lib_protocol/` (the proto_alpha / active-dev version) — or
with the **certified extraction** whose conformance to that proto code is
itself established (`SwrrModel.tick`, which is `M.tick` from the spec
extraction).  **A hand-written "proto-style" reimplementation of the tick is
forbidden as a screening basis.**

**Why (the cont. 73/74 incident).**  All 33 `experiments/a2_sweep/` screens
re-rolled their own `proto_tick`; none called proto or even `SwrrModel.tick`.
The reimpls disagreed with each other (`A^{(1)}/S0 → 1.25` vs a sibling
screen's `→ 2`) and were never checked against proto.  A reimpl-based probe
gives **false GO/NO-GO signals**: cont. 70–73 re-targeted the entire
credit-bound attack onto a "knife-edge A^{(2)}, 0.34 slack" framing built on a
reimpl number, and ~22 of the 33 sweeps were spent on local-invariant routes
`notes/F02_explanation_fr.md` §6.10–6.12 had already ruled out.  Triage on the
wrong dynamical system is worse than no triage.

**Enforcement (`/formal-check`).**  Every `.ml` under `experiments/` must, in
its step/tick path, either (a) call a `Swrr_sampler` symbol, or (b) call
`SwrrModel.tick` / `SwrrModel.precompute_cycle`.  A local `let … tick`/`step`
that recomputes credit-increment-then-argmax-then-deduct by hand is a
`SCREEN-FIDELITY ALERT` → quarantine the screen and disregard its numbers
until re-pointed at proto or the extraction.

## What counts as a `lib_protocol` symbol

For a staking-component test to qualify as conformance, its body (not
imports) must include at least one of these, directly or through a
helper that does:

- `Block.bake`, `Block.t`, `Block.By_account_with_minimal_round`, …
- `Context.Contract.*`, `Context.Delegate.*`, `Context.get_alpha_ctxt`, …
- `Tez.*`, `Tez_repr.*`
- `Staking_pseudotoken_repr.*`
- `Percentage.*`
- `Alpha_context.*`
- `Op.transaction`, `Op.double_baking`, `Op.delegation`, …

A test that only uses `StakingModel.*` is a model check, not conformance.

## Supervisor enforcement

`/formal-check` Step 2b scans every `.ml` executable in `test/` for at
least one of the symbols above.  Absent → `CONFORMANCE ALERT` →
forces **Pivot** recommendation (never Continue).  The reverse check on
`model_checks/` flags any `lib_protocol` symbol usage → forces Pivot
(move the file to `test/` or remove the call).

See `.claude/commands/formal-check.md` Step 2b for the exact check
commands.

## Failure triage (v3, 2026-04-21)

Rationale: strong confidence in `proto_alpha ≡ certified model` requires
every divergence to terminate in a concrete fix on one specific side.
Silent workarounds erode confidence; tracked divergences preserve it.

### Model check fails (`model_checks/`)

Root cause is always in the Rocq layer.

1. Verify generator inputs are legal. If not, the **generator** is the
   bug — fix it.  (Correcting test infrastructure is not "hiding a
   failure".)
2. If inputs are legal, the spec/model/extraction is wrong.  Fix at
   Rocq, re-extract, re-run.
3. Record as a Finding only if the bug was non-obvious or cost more
   than one session.

**Gates are forbidden in `model_checks/`.**  No `return None` that
skips a legal-input failure.

### Conformance test fails (`test/`) — two-phase triage

**Phase 1 — rule out harness bugs first (autonomous).**

Conformance failures are spec-vs-proto *only after* the harness is
proven faithful.  Check:
- Generator inputs legal under both spec and proto preconditions.
- SymbolicMachine pre-processing faithful to the spec's input contract.
  (Findings 2 & 3 were double `shares_of_tez` in the harness.)
- Projection function compares the right fields.
- **Fixture parameters synced on both sides.** When a fixture changes a
  model parameter (e.g. `params_pdb100.p_db = Pct.of_int 100`), the
  corresponding proto-side constant must be changed too (e.g.
  `test_constants.percentage_of_frozen_deposits_slashed_per_double_baking
  = Percentage.p100`).  Changing only the model side leaves proto on its
  default and produces a harness-internal divergence that masquerades as
  (a')/(a)/(b).  Mandate A.1 (2026-04-22) hit this exact trap.
- **Proto-as-oracle scope (from session 34 audit, 2026-04-27).** The
  harness may query proto for two purposes only: (i) **boundary
  seeding** — at `build()` time, project proto state into the
  initial model state so subsequent transitions run off the model;
  (ii) **projection / lockstep** — observe proto's current state to
  compare against the model's current state.  The harness must
  **NOT** query proto to compute, substitute, or pre-correct values
  the model is responsible for at runtime.  Phase 6.6.5 violated
  this when it queried `Stake_repr.t` to compute `to_spendable` and
  pre-subtracted from `rho` before invoking `do_reward_net`; the
  audit's resolution lifted the responsibility into the model
  (`stk_delegated` field; `apply_reward` credits `to_spendable` to
  it directly).  Symptom: code in the harness that reads proto data
  AND writes a derived value into the model state mid-scenario
  (rather than at `build()`) is a likely violation.  Closure path:
  identify the missing model field, lift it, retract the query.
  If lifting is genuinely deferred, document as a
  `STATUS.md §"Trust root"` entry with `Remove when:` predicate —
  do not silently retain the proto-as-oracle.

If any is "no", classify as **(c) harness**, fix autonomously, rerun.
(c) is recorded as a Finding but is **not** a conformance divergence.

**Claim-must-cite-test rule (standing guardrail, from Finding 5,
2026-04-22).**  Comments in `theories/*.v`, `test_helpers/*.ml`, or
`extraction/*.ml` that assert a specific proto behaviour
(`"proto does X on this path"`, `"matches proto's semantics where
..."`, etc.) **MUST cite the test that exercises that path**.  A
citation looks like `(* verified by test_staking_proto_conformance
TC_P6 *)` or `(* see test/regressions/test_staking_finding_N.ml *)`.

Uncited claims are **un-verifiable assertions about proto** — exactly
the class of error that surfaced Finding 5 (Finding 4f's
`do_reactivate` comment mis-claimed proto's behaviour with no test to
catch the mistake; it was discovered accidentally by an unrelated
scenario 1 session later).  `/formal-check` should surface uncited
proto-behaviour claims as warnings (Step 2f — future enforcement
addition).

**Bridge-layer port discipline (standing guardrail, from session 34
audit, 2026-04-27).**  Hand-written OCaml under `extraction/` whose
docstring claims "mirror of `theories/X.v`" / "line-by-line port" /
"equivalent to the spec by inspection" is the **claim-must-cite-test
antipattern at the spec↔OCaml boundary** — the equivalence is
asserted but unverifiable.  The audit caught this with the original
`extraction/AdaptiveIssuance.ml` (Phase 6.6.3.d) and the original
`extraction/BakingRights.ml` (Phase 6.6.4).

Every OCaml file under `extraction/` whose body implements something
defined in `theories/` must satisfy at least one of:

- **Auto-generated** by `Rocq Extraction` from the spec
  (`Extraction "FooZ" symbol1 symbol2 ...` in
  `theories/StakingModelExtraction.v`), with a thin int-facing
  facade if the harness wants labelled args / OCaml-int cycle
  indices (mirrors the `StakingModelZ` → `StakingModel` pattern).
  This is the preferred route — equivalence is by construction.
- **Bound to the spec by a Qed Conforms lemma** in a sibling
  `theories/*Conforms.v` file (analogous to `SharesProtocol.v` for
  share arithmetic and `AdaptiveIssuanceConforms.v` for AI
  arithmetic).  The hand-written OCaml's docstring must cite the
  conformance theorem
  (e.g. `(* Spec equivalence: see AdaptiveIssuanceConforms.v
  ai_coefficient_full_conforms *)`).

Hand-written OCaml without either route is an open trust gap and
must be tracked as a TODO + `Remove when:` predicate in
`STATUS.md §"Trust root"`.  `/formal-check` Step 2h (future
enforcement) should flag any `extraction/*.ml` file whose docstring
contains "mirror"/"port"/"equivalent" without a `Conforms.v`
citation or a `Rocq Extraction` provenance line.

**Phase 2 — classify spec-vs-proto divergence (user-gated).**

The supervisor (Claude) produces the diagnosis.  **The user classifies.**
Under no circumstances does the supervisor install a gate, fix the
spec, file a protocol MR, or mark a test as expected-failure before
the user has reviewed the filled Finding template.

**Phase 2 trigger — surfaced OR analytically discovered.**  A
spec-vs-proto divergence triggers this workflow whether it was
surfaced by a failing test OR discovered by *analysis* during scope-
bounded implementation (e.g. a mandate implementer notices a
divergent edge while reading proto).  Documenting the edge in a
code comment or commit message is **not** a resolution — it is the
uncited-claim antipattern (see §Phase 1 claim-must-cite-test rule)
by another name.  The policy-mandated sequence below runs for
analytically-discovered divergences identically to test-surfaced
ones; the reproducing regression is the artefact that moves the
claim from uncited to cited.  (Rule added from Mandate A.2,
2026-04-22: the post-ChangeDelegate ExternalStake edge was
"documented but not filed" before this rule was landed.)

Workflow:

1. Reproduce as a fixed scenario under `test/regressions/`
   (hand-written Alcotest, per the Exception in the Tool discipline
   section above).
2. Side-by-side the spec (Rocq + LaTeX) against the proto source.
3. Fill the Finding template (see below): Symptom, Side-by-side,
   proposed classification *or* UNCLASSIFIED with reasoning.  Leave
   Gate / Upstream / Resolution blank.
4. **Stop.  Alert the user.  Present the filled template.**
5. User decides: classification + whether a gate is acceptable + next
   action (fix Rocq, file protocol MR, gather more data, consult team).
6. Only then does the supervisor execute.

Categories, reference = the LaTeX spec (`StakingSpec.tex` etc.) when
reviewed, else the documented behavior from prior protocol version /
governance:

- **(a) spec wrong** — Rocq+LaTeX formalize the wrong thing.  Fix:
  update LaTeX + Rocq + re-extract + re-prove refinement.  LaTeX
  update is mandatory (enforced by `/formal-check` Step 3) and must
  conform to Resolution-quality rule 3 (self-contained spec; no
  finding / session / mirror-proto refs).
- **(a') spec imprecise** — spec is silent; proto picks a resolution.
  Fix: extend LaTeX + Rocq to specify.  Same Resolution-quality
  rule 3 constraint on the LaTeX shape.
- **(b) proto wrong** — proto deviates from intended semantics.  Fix:
  file protocol MR; Finding stays OPEN with `Upstream:` link;
  regression test stays in place.

### Resolution-quality rules

Two rules governing how a Finding is closed, accumulated from
Findings 5–6 (2026-04-22/23).

**1. Fix-first, document-last (default preference).**
Documentation-only resolutions (entry under §"Acknowledged bridge
gaps" with `Remove when:` predicate) are **last resort**, acceptable
only when:
- a spec fix (extend LaTeX + Rocq) is provably impossible without
  team expertise or external input (e.g. governance question about
  intended protocol semantics), OR
- a spec fix was attempted and rejected (either too invasive
  relative to value, or introduces a deeper divergence), with the
  rejection documented in the Finding template.

The default resolution for (a)/(a') is **fix the spec**.  If the
implementer proposes an acknowledged-gap resolution, the Finding
template must include a `Why not fix:` paragraph.  Rule added from
Finding 6 (2026-04-22): my initial recommendation was acknowledged-
gap; user overrode to spec extension, which closed the divergence
properly.

**2. Scope-restriction retraction on closure.**  When a Finding's
resolution removes the *cause* of an earlier scope restriction
(e.g. "X is NOT in the generator because of divergence Y"), the
resolution commit (or a prompt follow-up) **must** either (i) retract
the restriction (re-enable the scope-restricted code), or (ii)
explicitly document why the restriction persists post-fix.  Leaving
an obsolete scope-restriction comment in place re-creates the
uncited-claim antipattern: the code carries a justification that no
longer holds.  Rule added from Finding 6 closure audit (2026-04-23):
the A.2 comment in `staking_machine.ml` was not updated when
Finding 6 landed, leaving a false claim about post-undelegation
proto behaviour and an obsolete "not in `genopt_step`" restriction
that blocked random-PBT validation of the spec extension.

**3. LaTeX reads as a self-contained specification.**  The paper
specification (`StakingSpec.tex` and any analogue in another formal
project) describes *what the spec is*, not *how it got there* nor
*how it tracks proto*.  Every LaTeX edit landed by a Finding closure
must conform to all of:

  - **No finding / session / amendment refs.**  No `Finding N`,
    `Mandate X.Y`, `Phase 6.6.Z`, `Stage A+C`, `(2026-MM-DD)`,
    `(session N)`, `RESOLVED` / `Remove when:` in the rendered text.
    Closure history belongs in `STATUS.md`, `history/JOURNAL.md`, and the
    commit message — not in the spec.
  - **No "mirroring proto" / "matches proto's X" explanations.**
    The LaTeX defines spec semantics directly.  Justifications of
    the form "the spec uses ceil because proto does so" are
    development commentary, not specification content.
  - **No proto file/line pointers.**  No `slash_percentage.ml:30-34`,
    `stake_context.ml:70`, `delegate_storage.ml:142-148`, etc.
    Same for proto-internal identifiers used purely to point at the
    implementation: `Stake_storage.add_delegated_stake`,
    `Frozen_staker_repr.Baker_edge`, `Token.transfer`,
    `Cannot_stake_on_fully_slashed_delegate`,
    `set_self_delegate`, etc.  The exception is the spec's
    *parametric* protocol-constant names — when the LaTeX names
    a section-variable (e.g.\ "$P \in (0, 10000]$
    `max_slashing_per_block`"), the protocol-side name identifies
    *what the variable is*, not *how the spec mirrors it*.
  - **No Resolved-Questions / Q&A artifact sections** ("Resolved",
    "Open questions", development trace, etc.).  Open questions
    belong in `history/JOURNAL.md`; resolved ones stop being mentioned.
  - **Forward references to the mechanisation are allowed, but
    sparingly.**  A pointer like "lemma `slash_pct_da_conforms` in
    `theories/SharesProtocol.v` establishes the spec--proto
    equivalence" is acceptable when it tells the reader *where the
    formal proof lives*.  It is not acceptable when used to
    motivate the spec's design (which is forbidden by the previous
    bullets).

Rule added 2026-05-06 (session 59) after the post-Finding 7m
cleanup of `StakingSpec.tex`: the document had accumulated dozens of
`Finding 7\textsc{X}` annotations, "mirroring proto's
`Foo_bar.baz`" prose, and proto file-line refs across multiple
sessions, which made it read as a development log rather than a
specification.  Closing Finding 7m exposed the accrual; the cleanup
removed ~150 lines without losing any spec content.

The pattern: every Finding closure that touches LaTeX is tempted to
add a "Finding N closure (session M)" paragraph "for traceability".
Resist.  Traceability lives in version control, in `STATUS.md` /
`history/JOURNAL.md`, and in the commit message — not in the spec.

### Gate lifecycle

A gate is a temporary bridge while an (a)/(a') Rocq fix is in flight.
Every gate must:

1. Be tagged **inline** with `Finding N` + a one-line reason.
2. Have a `Remove when:` predicate in the Finding entry.
3. Be listed in `STATUS.md`'s **Known gates** section.
4. Be re-surfaced by `/formal-check` Step 2d on every invocation until
   closed.

Gates for (b) are NOT permitted — if proto is wrong, the regression
must stay visible.  Gates are NEVER installed autonomously by the
supervisor — only on explicit user approval after the filled template
has been reviewed.

### UNCLASSIFIED findings

If Phase 2's side-by-side does not yield a confident (a/a'/b):

- `Classification: UNCLASSIFIED` in the Finding.
- The failing scenario stays in `test/regressions/` as a **red** test
  (no gate, no expected-failure marker).  The test suite reports the
  failure on every run until the user classifies.
- The supervisor must not apply any workaround.  Next-step decision
  is the user's.

### Finding template (standardized)

```
**Finding N — <title> (<STATUS> <date>).**
- Symptom: <one-liner>
- Classification: (a) | (a') | (b) | (c) | UNCLASSIFIED
- Side-by-side:
    - Spec:  <Rocq fn + location, paraphrased semantics>
    - Proto: <file + fn + location, paraphrased semantics>
- Regression: test/regressions/test_<component>_finding_N.ml
- Gate: <inline location>, remove when: <predicate>   (blank until user approves)
- Upstream: <MR link, if (b)>                          (blank until user files)
- Resolution: <fix description + commit, filled on close>
```

### Enforcement additions to `/formal-check`

- **Step 2c** — scan `model_checks/*.ml` for `return None`-style gates;
  warn on any.
- **Step 2d** — scan `test/*.ml` and `test_helpers/*.ml` for
  `Finding N` markers; cross-check against `STATUS.md` Known gates and
  open Finding entries; warn on orphans (gate with no Finding, Finding
  with no gate, closed Finding with leftover gate).
- **Step 3b** — for every OPEN (a)/(a') Finding, verify LaTeX was
  touched alongside Rocq in the fixing commit.
- **Step 3c** — scan the rendered LaTeX (`pdftotext StakingSpec.pdf -
  | grep -iE ...`) for the forbidden tokens enumerated in
  Resolution-quality rule 3.  Warn on any match.  The greppable
  blocklist is:
  ```
  mirror | proto's | Mandate | Finding [0-9] | session [0-9]
  | 2026-[0-9]{2}-[0-9]{2} | Phase 6 | Stage [A-Z]
  | \.ml:[0-9] | Stake_storage | Contract_delegate
  | Frozen_staker | Cannot_stake | set_self_delegate
  | Delegate_cycles | Active_delegates | Token\.transfer
  | Op\.stake | Resolved Questions
  ```
  Section headers and protocol-constant name labels in
  `\noindent\textbf{...}` or definition itemise (e.g.
  `K \in \Z_{\ge 0}\quad \texttt{limit_of_staking_over_baking_millionth}`)
  are exempt because they identify the parametric constants the spec
  is over, not proto-mirror commentary.

### Dual-axis coverage (2026-04-23, session 27)

**Coverage has two orthogonal axes and BOTH must be measured + reported**
when comparing tools or evaluating coverage deltas from a generator /
decoder / fixture change:

1. **Domain-space coverage** — `test_helpers/coverage_probe.ml`'s
   9-dimensional eq-class hash.  Answers "which edge tuples did the
   walker reach?"  Fast, built-in, tracked by existing bakeoff
   executables.  Metric: `eq_classes`.
2. **Source-code coverage** — `bisect_ppx` line/branch coverage of
   `proto_alpha/lib_protocol/*.ml`.  Answers "which implementation
   lines executed?"  Authoritative for reviewers.  Metric: per-file
   `covered / total` from `bisect-ppx-report summary --per-file`.

The two axes can move independently: C.1 pdb100 raised eq_classes
98 → 177 (domain) AND raised `delegate_slashed_deposits_storage.ml`
coverage 15.85 → 70.49 % (source).  A coverage claim that only
reports one axis is incomplete.

**Mandatory reporting format** for any C-series or generator-level
coverage change:

```
Before: eq_classes=X / staking-file coverage ∈ [Y%, Z%]
After:  eq_classes=X' / staking-file coverage ∈ [Y'%, Z'%]
        (list per-file deltas > 5 pp)
```

**Recipe.**  See report/BENCHMARKS.md §"Source-code coverage via `bisect_ppx`"
for the local measurement workflow (includes the OCaml-4.14 workaround
for `lib_smart_rollup_wasm_in_memory`).  CI-side runs via
`./scripts/with_coverage.sh` + `make coverage-report` are canonical
for published numbers.

## Policy-accrual discipline (meta-rule)

**After every new situation not covered by an existing policy rule,
pause and ask: should this be enforced by policy?**

The rationale is workflow automation: the policy should accrue rules
derived from real cases, so future agents follow the accumulated
discipline without having to re-derive it each time.  Each iteration
that adds a rule makes the next iteration faster and less drift-
prone.

Concretely, after resolving any new kind of situation (novel Finding
class, novel mandate outcome, novel harness / generator pattern, etc.),
the implementer answers one of:

- **Yes, codify** — land a one-paragraph rule in the relevant
  `policy/CONFORMANCE_POLICY.md` section, ideally in the same session or as
  an immediate follow-up commit.  Cite the triggering case so the
  rule's origin is traceable (e.g. *"(from Finding 5, 2026-04-22)"*).
- **No, context-specific** — briefly note in the session journal why
  the case doesn't generalise.  Prevents future agents from re-asking
  the same question.

Examples landed via this rule:
- Fixture-sync rule (§Phase 1, from Mandate A.1).
- Claim-must-cite-test (§Phase 1, from Finding 5).
- Latent-divergence rule (§Phase 2, from Mandate A.2).
- This meta-rule itself (from the Mandate A.2 reflection).
- Bridge-layer port discipline (§Phase 1, from session 34 audit
  2026-04-27 — hand-written `extraction/AdaptiveIssuance.ml` +
  `extraction/BakingRights.ml`).
- Proto-as-oracle scope (§Phase 1, from session 34 audit
  2026-04-27 — Phase 6.6.5 `to_spendable` shortcut in
  `inject_block_reward`).
- Policy-aligned next-step proposals (§Next-step discipline below,
  from session 38 reflection 2026-05-01).

A `/formal-check` Step 2g (future) may audit the journal for
"new situation → no policy addition" entries and require the
implementer to name the reason, closing the loop.

### Next-step discipline (2026-05-01, session 38)

**When the user asks "what's next?" or the supervisor proposes a next
step, the proposal MUST be ordered against the policies below before
any options are presented.**

Triggering case: at the end of session 38 (post-Stage-D(b)), the
supervisor's initial "what's next" framing surfaced four roughly co-equal
options (assertion-polarity flip, push, merge, new project area)
without weighing them against the open-findings table.  The user asked
"what do our policies and workflow say?", which forced a re-derivation.
Codifying prevents the same drift in future sessions.

**The check, in order:**

1. **Open findings table** (`STATUS.md §Open findings`).  Any OPEN
   `(a)`/`(a')` finding has higher priority than discretionary work.
   The supervisor presents the *Remove when:* predicate as the next
   step, not as one option among others.  Resolution-quality rule 1
   (fix-first, document-last) defaults to spec fix; acknowledged-gap
   requires explicit user override with `Why not fix:` paragraph.
2. **Known gates** (`STATUS.md §Known gates`).  Active gates are
   tracked workarounds awaiting their `Remove when:` predicate.  An
   open gate has higher priority than coverage / benchmark work.
3. **Phase 2 triggers** (§Phase 2 trigger above).  If recent work
   surfaced a spec-vs-proto divergence (analytically or by failing
   test), the Phase 2 workflow runs to completion before any
   discretionary work resumes.  The supervisor must not propose
   coverage / benchmark / new-area work that bypasses an unresolved
   Phase 2.
4. **Sequencing guidance** (`findings/UNCOVERED_EDGE_CASES.md §Suggested
   sequencing`, `STATUS.md §Phase roadmap`).  Within "no open finding"
   territory, follow the documented sequencing.  Coverage tiers and
   bakeoff refreshes are interleaved per findings/UNCOVERED_EDGE_CASES.md, not
   sequential blocks.
5. **Discretionary work last.**  Push to remote, merge to target
   branch, start a new project area — these come AFTER 1–4 are
   clean.  The supervisor may surface them as parallel options once
   the policy-mandated steps are complete or scheduled.

**Output shape.**  When proposing next steps, the supervisor MUST:

- Cite which policy section governs the proposal (e.g. *"Per §Open
  findings, Finding 7b is OPEN with `Remove when:` = …; per
  Resolution-quality rule 1 the default is spec fix"*).
- Order proposals by policy priority, not by appeal or estimated
  effort.
- Flag any policy-discretionary option as such, distinct from
  policy-mandated steps.

**What this rule rejects.**  A "menu of options" framing where the
supervisor lists policy-mandated and discretionary work side-by-side
without surfacing the difference.  The user retains final discretion;
the supervisor's job is to make the policy-mandated steps visible.

## Acknowledged bridge gaps

The policy's "strict integer equality" rule is load-bearing.  Two
mechanized bridge lemmas in `SharesProtocol.v` historically gave
weaker guarantees than strict equality; D.5 (2026-04-22) reconciled
them as follows.

### `shares_of_tez_conforms` — cap-active regime (CLOSED 2026-04-22)

- **What the gap was.**  The spec's `shares_of_tez` caps its
  intermediate `u0 = min(ceil_div(τ·ts, sf), ts)`; the protocol's
  `staking_pseudotokens_storage.request_unstake` does not cap at `ts`
  (it caps at the staker's own balance instead).  In the cap-active
  regime (`ceil_div(τ·ts, sf) > ts`) the two formulas genuinely
  diverge.  Previous `shares_of_tez_conforms` only covered the cap-
  inactive regime.
- **Closure.** `SharesProtocol.v:shares_of_tez_conforms_reachable`
  (Qed) proves the cap-active regime is **unreachable** through
  `do_request_unstake`'s Sub-case C.  Argument: Sub-case C fires only
  when `(bal · sf) / ts > τ`, and the staker-balance invariant
  `bal ≤ ts` forces `τ < sf`, which implies
  `ceil_div(τ·ts, sf) ≤ ts`.  Every call-site of `shares_of_tez`
  inside `do_request_unstake` therefore satisfies the cap-inactive
  precondition; spec = proto in the reachable domain.
- `Remove when:` — n/a (gap closed).

### `slash_pct_da_bounded` — 1-unit rounding gap (RESOLVED as (a') acknowledged design, 2026-04-22)

- **What the gap is.**  The spec's `do_slash_pct (Double_attestation n)`
  computes `(n² · P) / T_thrs²` with FLOOR integer division.  The
  protocol's `Percentage.mul_q_bounded ~round:\`Up` computes the same
  quotient with CEIL.  When `(n² · P) mod T_thrs² ≠ 0`, the two differ
  by exactly 1 unit in `Percentage.t` encoding (= 0.01 % of stake).
  `SharesProtocol.v:slash_pct_da_bounded` (Qed) proves
  `proto_val − spec_val ≤ 1` but does NOT provide equality.
- **Why this isn't closable by proof alone.**  The divergence is
  structural: proto deliberately rounds up (to avoid
  under-penalisation of attackers); the spec deliberately floors (for
  cumulative-slash accounting stability — the sum of floor-rounded
  slashes never exceeds the ceiled cap, preserving the 100 % total-slash
  invariant without a separate saturation rule).  Closing via path (b)
  (match one side to the other) would be a spec-level semantic
  decision, not a proof exercise.
- **Existing acknowledgment.**  `TC_P5` in
  `test/test_staking_proto_conformance.ml` encodes the 1-unit gap at
  the test level via the `floor(proto_pct_as_q × 100) = model_pct`
  idiom (scaled equality).  `slash_pct_da_bounded` is the formal
  ground truth for that idiom.
- **Classification (user-set 2026-04-22):** **(a') spec imprecise,
  resolved as acknowledged permanent design.**  No gate installed; no
  workaround applied.  The floor/ceil divergence is documented in
  `StakingSpec.tex §"Adaptive slash percentage"` as intentional.
- **Resolution.**  `slash_pct_da_bounded` is the final guarantee for
  this formula.  No further Rocq work.  The entry is retained in this
  section as a permanent **design record**, not as an open gap.
  `/formal-check` Step 2e (future) may choose to omit (a')-resolved
  entries from its "orphan gap" warning list.

## History

This policy was made explicit after a multi-session drift where
several tests claimed the "conformance" label without going through
`lib_protocol`:

1. `test_staking_conformance.ml` (pre-existing): hand-computed expected
   ints.  **Renamed + moved** to `model_checks/test_staking_model_arithmetic.ml`.
2. `test_staking_monolith.ml` (added 2026-04-21): direct OCaml formula
   as candidate.  **Renamed + moved** to
   `model_checks/test_staking_model_monolith.ml`.
3. `test_staking_monolith_sym.ml` (added 2026-04-21): model vs model
   with a `wf_check` runtime assertion.  **Renamed + moved** to
   `model_checks/test_staking_model_invariant_probe.ml`.
4. `test_staking_pbt.ml / sym_no_crash` case: model-only liveness
   check.  **Split out** to
   `model_checks/test_staking_sym_liveness.ml`; the remaining PBT
   cases (validation_conformance + differential_*) stay in `test/` as
   real conformance.

Root causes of the drift (retained here so future maintainers see the
pattern):

- Inherited names (`test_staking_conformance.ml`) were not challenged.
- PBT-framework vocabulary ("differential testing") was imported
  without filtering through this project's policy.
- The supervisor's Step 2b used `dune`-global checks, not per-file
  checks.
- Memory notes existed but were not promoted to a gated policy file at
  the project root — making them easy to reinterpret session-by-session.

This file closes all four gaps.  See also
`memory/feedback_conformance_pbt_policy.md`.
