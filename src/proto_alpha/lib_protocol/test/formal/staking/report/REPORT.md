# Staking Formal Verification — Progress Report

**Date**: 2026-04-21
**Branch**: `zaynah@formal-experiments2`
**Scope**: consensus staking mechanism of `proto_alpha`
**Authors**: (to be filled in)

## Executive summary

_(1–2 paragraph overview: 5-layer architecture complete, 0 Admitted, 63 Alcotest
cases pass, 3 divergence findings closed, workflow ready for validation on a
second component.)_

## 1. Goal and context

### 1.1 What is being proved

- Seven staking transitions (T1–T7) of `proto_alpha` preserve an 11-component
  well-formedness invariant (`wf_state`) and a strengthened 7-component
  `model_wf` invariant.
- Eleven correctness properties (P1–P11) — wf preservation, exchange-rate
  monotonicity, slash bounds, baking-power relations.
- The executable model is a **forward simulation** of the abstract relational
  spec (G3, identity abstraction).
- The extracted OCaml model is **extensionally equal** to the protocol's
  arithmetic on mint / redeem / slash-split / slash-percentage
  (G5(c), 8 Qed lemmas in `SharesProtocol.v`).

### 1.2 What is NOT proved (trust root)

- **Zarith / GMP** — the extracted model uses Zarith for arbitrary-precision
  arithmetic; GMP is treated as correct by assumption.
- **OCaml runtime, compiler, Rocq extractor** — standard trusted base.
- **`proto_alpha` as reference semantics** — the stateful PBT uses the
  protocol implementation as ground truth.  A protocol bug that matches a
  spec bug would go undetected by PBT alone; Layer 5 G5(c) conformance
  proofs close this for the arithmetic primitives.

## 2. Five-layer architecture

```
Layer 1  ConsensusStakingSpec.v         Abstract relational spec (T1–T7, P1–P11)
Layer 2  ConsensusStakingModel.v        Executable model with concrete wf
Layer 3  ConsensusStakingRefinement.v   Forward simulation spec ≡ model (Qed)
Layer 4  StakingModelExtraction.v       Zarith extraction + phantom-typed
                                         facade + 75 Alcotest cases
Layer 5  SharesProtocol.v (partial)     Mechanized protocol arithmetic
         (G5c)                           + 8 Qed conformance lemmas
```

**Note on "forward simulation" (Layer 3).** Both Layer 1 and Layer 2
share the same `staking_state` type — the abstraction function α is
the identity, and each `sim_step_do_T` is a one-line composition of
`do_T_model_wf` with `model_to_spec`.  Layer 3 is mechanistically an
**assumption-strengthening transfer theorem** (`model_wf → wf_state`
on the post-state), not a data-refinement pass.  The "forward
simulation" label is a correct category name but is NOT a CompCert-
style data-representation change — see `METHODOLOGY.md §Layer 3` for
the full discussion.

- **Zero `Admitted`** across all five layers.
- **Source of truth**: `StakingSpec.tex` (14 pages).  Rocq proofs are
  synced with the LaTeX (see `/formal-check` Step 3 for the consistency
  audit; last diff found + patched 2026-04-21: T1 forbidden guard).
- **Test intensity**: 75 Alcotest cases covering ~630 conformance
  scenarios against live `proto_alpha` (~9 K step-level projection
  checks) plus 1 M model-only liveness applications
  (see `STATUS.md §"Test intensity"` for the split, `report/BENCHMARKS.md`
  for the bake-off metrics).

Detailed per-layer description in `METHODOLOGY.md`.

## 3. Findings — the PBT stack caught real bugs

| # | Class | Scope | Fix | Prevention |
|---|---|---|---|---|
| 1 | Silent int63 overflow in slash arithmetic | Extraction layer | Zarith widening (`ExtrOcamlZBigInt`) | Arbitrary-precision internally; bounds check at facade |
| 2 | Post-Denounce ExternalUnstake drift | Test harness | Pass τ directly to `do_request_unstake` (don't pre-convert) | Phantom types `Mutez.t` ≠ `Shares.t` |
| 3 | Same root cause as #2 at genesis scale | Test harness | (same) | (same) |

Details and minimal reproducers in
`memory/project_staking_differential_findings.md`.  Key point: phantom
types now make finding-2/3-class bugs **compile-time impossible**.

## 4. Workflow — how conformance is kept strong

The workflow is what we want to reuse on future components.  It has
four pillars:

### 4.1 Layered proofs with Qed-only discipline

- Every lemma is either at Qed or labelled with an `Admitted.` that
  carries an inline rationale.
- `/formal-check` Step 2b refuses to issue a "Continue" recommendation
  while any protocol-conformance surface is untested, and Step 4b
  refuses while any doc drifts from the code.

### 4.2 Multi-layer testing pyramid

| Tier | Runner | Budget | Value |
|---|---|---|---|
| Pre-push sanity | QCheck2 + Alcotest (current) | ~24 s | fast signal on dev box |
| Deep nightly | Monolith (planned step 4) | ~4 h | AFL-guided coverage |
| Arithmetic fuzz | Crowbar (planned step 6) | ~30 min | pure-function exhaustion |
| Formal proof | Rocq (G1/G2/G3/G5c) | instant | closes entire slices |

Local-dev tier will be upgraded from QCheck to bam (planned post-step 7)
for ergonomics (`[@deriving gen]` ppx, flake detection, Tezt reporting).

### 4.3 Types that prevent bug classes

- **Zarith extraction** eliminates OCaml-int overflow as a divergence
  source.
- **Phantom types** (`Mutez.t`, `Shares.t`, `Cycle.t`, `Pct.t`;
  `private int`) make mutez/shares/cycle/percentage confusion a
  compile-time error.
- **Runtime `check_model_wf`** asserts `model_wf` invariants after every
  PBT step, belt-and-suspenders above the Qed proofs.

### 4.4 Supervisor skill + doc contract

- `/formal-start` / `/formal-check` / `/formal-close` / `/formal-differential`
  skills define the session cadence.
- `/formal-check` Step 4b content-sync verifies Admitted counts / theory
  file list / test counts / layer counts / phantom-type mentions / G5c
  mentions / findings-ledger currency — drift forces Pivot, never
  Continue.  This is what catches doc staleness before it spreads.
- `history/JOURNAL.md` entries carry a `**Duration:**` line and are required to
  be structural per `/formal-check` Step 4a.

### 4.5 Agent apparatus — installed (April 2026)

The four pillars above (4.1–4.4) describe discipline.  This subsection
records the **machine-enforced** surface that backs that discipline —
four automation pieces now committed under `.claude/` at the repo root.
Before these, the workflow was Level 2 ("documented policy, read by
whichever session runs next").  With these, the critical failure modes
either cannot happen (hook) or become immediately visible (nightly
schedule); the slash commands make the audit and the work-selection
cheap to invoke.

#### 4.5.1 Why these four

Three recurring failure modes in multi-session formal-verification work
motivate each piece:

- **Admitted-injection drift.**  A long proof refactor tempts a session
  to land a transient `Admitted.` "just to see the rest compile".  The
  headline claim of §1.1 ("0 Admitted across all .v files") then
  degrades silently between audits.
- **Coverage stasis.**  Bake-off eq-class counts flatten over weeks; no
  one notices until a regression surfaces an unreached boundary state
  that was already in the PBT reach on paper.
- **Policy drift under label aliasing.**  `policy/CONFORMANCE_POLICY.md §History`
  records four cases in which tests claimed the "conformance" label
  without calling `lib_protocol` at all — caught only by retroactive
  audit.

The four pieces address the first two failure modes directly.  The
third is partly covered by `/formal-check` and is the next build
priority (see §4.5.5).

#### 4.5.2 How each piece works

| Piece | Mechanism |
|---|---|
| **No-Admitted PreToolUse hook** | Shell script invoked by Claude Code on every `Edit` / `Write` / `MultiEdit` whose `file_path` matches `*/formal/*/theories/*.v`.  Parses the new content via `jq`, greps for anchored `Admitted.` / `Abort.` / `admit.`, exits 2 with a block message on match.  Binding: exit 2 prevents the tool call from completing. |
| **`/formal-check [component]` slash command** | Markdown instruction file under `.claude/commands/`.  When invoked, Claude runs an 11-step audit (directory discipline, no-Admitted, gates in `model_checks/`, Finding/gate cross-reference, LaTeX sync for open `(a)`/`(a')` findings, proof-statistics ledger, test-intensity ledger, tier-1 orphans, eq-class monotonicity, bootstrap completeness) and emits a PASS/WARN/FAIL table.  Read-only. |
| **`/coverage-next [component]` slash command** | Same mechanism.  Reads the per-component `findings/UNCOVERED_EDGE_CASES.md` priority table, the most recent bake-off rows, and `test/regressions/` filenames; filters for items whose prerequisites are satisfied and that are not already landed or in flight; emits a single scenario with the relevant mandate template instantiated.  Read-only. |
| **Nightly bake-off schedule** | Shell script that runs the four non-AFL bake-off drivers (QCheck2, bam, Crowbar, Monolith-random) at tier T3 (1800 s × 100 steps per tool), writes timestamped eq-class summaries under `staking/benchmarks_history/`, diffs against the previous run, and exits 3 if any tool's eq-class count dropped by more than 5 %.  Triggered by a `launchd` plist at 03:30 local daily. |

The hook runs out-of-process and is binding.  The slash commands are
in-session and advisory — Claude executes them using its normal tools.
The nightly runs headlessly on the local machine via `launchd`.

#### 4.5.3 Artifacts

Committed under `.claude/` at the repo root:

```
.claude/
├── README.md                    install + smoke-test guide
├── settings.json                PreToolUse hook registration
├── commands/
│   ├── formal-check.md          11-step audit definition
│   └── coverage-next.md         next-task proposer definition
├── scripts/
│   ├── check-no-admitted.sh     hook implementation (jq-based)
│   └── nightly-bakeoff.sh       nightly runner (dune + diff)
└── launchd/
    └── com.nomadic.staking-bakeoff.plist    macOS schedule
```

The hook was smoke-tested on five cases before deployment: passing
non-theories write, passing clean theories write, blocking `Admitted.`
in a Write, blocking `  admit.` in an Edit's `new_string`, and blocking
`Admitted.` hidden inside one of several `new_string`s of a MultiEdit.
Exit codes verified (0 for allow, 2 for block).

#### 4.5.4 Install actions (per machine, one-time)

1. **Verify executables and jq:**
   ```
   chmod +x .claude/scripts/*.sh
   which jq                  # install with `brew install jq` on macOS if missing
   ```

2. **Activate the hook.**  Claude Code reads `.claude/settings.json` on
   session start; no explicit enable is required.  If a session was
   already running before `settings.json` was committed, restart it.

3. **Install the nightly schedule (macOS):**
   ```
   cp .claude/launchd/com.nomadic.staking-bakeoff.plist ~/Library/LaunchAgents/
   launchctl load ~/Library/LaunchAgents/com.nomadic.staking-bakeoff.plist
   launchctl list | grep staking-bakeoff
   ```
   Edit the `--switch=tezos` string in the plist if the opam switch name
   differs.  On Linux / CI, invoke `nightly-bakeoff.sh` from cron /
   GitLab CI / GitHub Actions; the script is environment-neutral apart
   from the opam-activation wrapper in the plist.

4. **Confirm slash-command discovery:**
   - `/formal-check staking` — should emit the 11-step audit table.
   - `/coverage-next staking` — should emit a task proposal.

No ongoing maintenance.  The apparatus is silent in the happy path; it
speaks up only on policy violation (hook blocks), on coverage
regression (nightly exits 3), or on explicit invocation
(`/formal-check`, `/coverage-next`).

#### 4.5.5 Status and next priorities

BUILT (this release):

- `[x]` No-Admitted PreToolUse hook on `formal/*/theories/*.v`.
- `[x]` `/formal-check` slash command (11 numbered checks).
- `[x]` `/coverage-next` slash command.
- `[x]` Nightly bake-off via `launchd` + runner script.

DESIGN (prioritised in the local `AGENT_WORKFLOW.md` design note of that
session — a pre-apparatus artifact, since superseded by the
formal-apparatus skill):

- `[ ]` `/coverage-report` — weekly eq-class delta summariser.
- `[ ]` PreToolUse on `test/` — enforce `lib_protocol` symbol presence,
  directly addressing the policy-drift failure mode above.
- `[ ]` PostToolUse on `STATUS.md` — ledger consistency (Qed counts,
  `wc -l`, test-case counts).
- `[ ]` Subagent personas (`coverage-surveyor`, `regression-author`,
  `bake-off-bias-author`) — identity-level scope containment.
- `[ ]` On-push `/formal-check` — pre-commit hook or CI gate.

Each remaining item is estimated at 2 h – 1 d of authoring.  The four
built pieces close the highest-yield gaps first.

The `AGENT_WORKFLOW.md` / `.claude/README.md` artifacts referenced by
this section were local session files (never committed); their role —
cross-component framing, new-component bootstrap checklist, session
workflow, feedback discipline — is now carried by the
**formal-apparatus skill** (`~/.claude/skills/formal-apparatus/`;
standalone source repo `gitlab.com/nomadic-labs/private/formal-apparatus`
— the former in-repo `../_apparatus/` half was removed once the
standalone repo became the single source, apparatus v1.1.1).

## 4.6. Key Properties — Rocq evidence map

Each row pairs a §Key Properties entry of `StakingSpec.tex` with the
named Rocq theorem that discharges it.  All theorems pass
`Print Assumptions = Closed under the global context` (axiom-free).
See `STATUS.md §Next step — discharge the 16 unproven Key Properties
(GP phase)` for the open punch-list.

| # | LaTeX property | Rocq lemma | File:line |
|---|---|---|---|
| 1 | Last-redeemer exactness | `last_redeemer_exact` | `theories/ConsensusStakingSpec.v:2745` |
| 2 | Voting power monotone | T1 `stake_voting_monotone`; T2 `request_unstake_voting_preserves` (`:2933`); T3 `reward_voting_monotone` (`:2958`); T4 `apply_one_pending_voting_nonincr` (`:3001`); T5 `denounce_voting_preserves` (`:3033`) | `theories/ConsensusStakingSpec.v` |
| 3 | Rights fractions sum to 1 | `total_active_stake_eq_sum_weights` | `theories/BakingRights.v:293` |
| 5 | Denunciation dedup | `denounce_dedup` | `theories/ConsensusStakingSpec.v:2561` |
| 6 | Slashing window (upper bound) | `slashing_window_upper` | `theories/ConsensusStakingSpec.v:3189` |
| 7 | Cycle monotonicity (preserve / bump) | 11 × `do_*_net_preserves_cycle` + `do_global_tick_bumps_cycle` | `theories/NetworkStakingSpec.v:1381–1532` |
| 8 | Adaptive slash monotone in `n` | `slash_pct_monotone_da` | `theories/ConsensusStakingSpec.v:3122` |
| 9 | Self-denounce refund | `self_denounce_refund` | `theories/ConsensusStakingSpec.v:3160` |
| 10 | Batch slash uniformity | `do_denounce_batch_net_uniform_pct` (block: `do_denounce_combined_head`) | `theories/NetworkStakingSpec.v:1620` (block at `theories/ConsensusStakingSpec.v:2582`) |
| 11 | Reactivate guard | `reactivate_guard_active` | `theories/ConsensusStakingSpec.v:1512` |
| 12 | Consensus-key activation timing | `register_consensus_writes_activation_entry` + `historical_consensus_pre_activation` + `historical_consensus_at_activation` (no precondition) + `historical_consensus_post_activation` (`Forall (k ≤ activation_cycle)` precondition on prior history) | `theories/NetworkStakingSpec.v:1562, 1580, 1661, 1675` |
| 13 | Rights proportionality | `rights_proportional` | `theories/BakingRights.v:337` |
| 16 | `pending ≠ [] ⇒ forbidden = true` | `pending_implies_forbidden` | `theories/ConsensusStakingSpec.v:2778` |
| 4 | Reward conservation (per-cycle) | `reward_conservation_aggregate` (helper `sum_times_tas_le_R_times_sum`) | `theories/BakingRights.v:393` |
| 14 | Adaptive issuance fixed point | `ai_dead_zone_stationary_at_center` + `ai_has_stationary_point` + `ai_dead_zone_stationary` (full range `sr ∈ [cdz - rdz, cdz + rdz]`) | `theories/AdaptiveIssuance.v:400, 428, 453` |
| 15 | Reward conservation across the network | `reward_conservation_network` (corollary of #4 over `stake_distribution`) | `theories/BakingRights.v:443` |

**All 16 punch-list rows closed.**  GP phase complete 2026-05-18.

## 5. Metrics

Full tables in `report/BENCHMARKS.md`.  Highlights:

- **Iteration count**: ~52 000 scenario instances, ~1 M model steps,
  ~40 K protocol bakings at S0 (baseline).
- **Wall-clock**: per-row ledgers in `report/BENCHMARKS.md` +
  `coverage/bakeoff_2026Q2/ledger*.jsonl` (5-row 1 h canonical matrix
  + monolith-native extension).
- **Code coverage** (source axis): bisect_ppx blocked by a
  ppx-ecosystem issue (see `report/BENCHMARKS.md §Source coverage`);
  authoritative Linux measurement via Lima VM + ocaml-option-afl
  switch: union coverage across 12 staking files = **72.3 %**.
- **Domain-space coverage** (eq-class axis): instrumented via
  `test_helpers/coverage_probe.ml`; monolith-native reaches
  **524 eq_classes at 3600 s** (Pareto-optimal at every duration band —
  `report/BENCHMARKS.md §2`).

(The S1/S2/S3 stage predictions formerly listed here are settled —
outcomes recorded in `report/BENCHMARKS.md` and `policy/PBT_STACK.md`
§Toolchain conclusions.)

## 6. Validation plan

To demonstrate the workflow is **reusable**, not **staking-specific**,
we will apply it to a second component.

Candidates in `src/proto_alpha/lib_protocol/test/formal/`:
- `clst/` — complete per memory; best candidate to **upgrade** to the new
  standard (phantom types, differential PBT, doc-sync, SharesProtocol-
  style conformance).
- `validation/` — state unknown; worth auditing.
- `op_compare/`, `token/` — audit first to know scope.

Success criteria:
- The `/formal-check` skill runs on the new component with minimal
  tweaks.
- Phantom types port over cleanly (same four opaque-int modules).
- Differential-mode generator template requires only domain-specific
  boundary values, not structural rework.
- A SharesProtocol-equivalent conformance file (if arithmetic is
  present) can be written and closed at Qed with the same pattern.

## 7. Open work

- policy/PBT_STACK.md roadmap: steps 4 (Monolith), 5 (ppx), 6 (Crowbar),
  7 (nightly CI) pending.  Each blocked on local validation before
  CI land.
- QCheck → bam local-dev swap (post step 7).
- GR: team review of `StakingSpec.tex` (external dependency).
- Metrics baseline: code-coverage instrumentation (`bisect_ppx`) and
  domain-space probe (`coverage_probe.ml`) remain to be wired.
- Workflow validation on a second component (section 6).

## 8. Recommended next steps

In priority order, with time estimates:

1. **Finish S0 baseline** (~1 day): bisect_ppx instrumentation +
   domain-space probe + fill in `report/BENCHMARKS.md` S0 cells.
2. **Step 4 — Monolith adapter** (~3 days): install `afl++`, write the
   Lwt→pure wrapper for `ValidationMachine`, declare the 7 transitions
   as Monolith primitives.  Run one 4h local session, capture S1
   metrics, log any new findings.
3. **Validate workflow on `clst`** (~2 days, parallelisable): port the
   phantom-types pattern, upgrade to differential PBT if applicable,
   verify `/formal-check` runs cleanly.  S5 metrics.
4. **Step 6 — Crowbar arithmetic fuzzer** (~1 day): S2 metrics.
5. **Step 7 — nightly CI** (~1 day): wire after 3 successful local
   Monolith runs.  S3 metrics.
6. **QCheck → bam swap** (~1 day): local-dev ergonomics.  S4 metrics.

Total: ~10 engineering days until the full stack is in place, with
validation evidence on a second component and a complete before/after
metrics report.

## 9. Methodology reflections (session 28, 2026-04-23)

**Working draft for a future report on the CMBT workflow.  This section
crystallises the methodological lessons from 28 staking sessions into a
structured form that can later feed `dev/cmbt/cmbt.tex` (Experiment 5).
Target audience: reviewers evaluating whether certified model-based
testing is ready for production use on consensus-critical code.**

### 9.1 The conformance coverage problem

When a lockstep conformance test runs a certified Rocq model M against
a live protocol implementation I, the natural question is *what does
"coverage" measure and what does it buy us*?  Coverage serves two
**distinct but coupled goals** simultaneously.

#### 9.1.1 Goal A — Refine the spec

M encodes our current understanding of I.  It can diverge in four ways:

| Divergence kind | Signal |
|---|---|
| Under-specification (missing guard / invariant) | Model admits states proto rejects |
| Over-specification (spurious guard) | Model rejects states proto admits |
| Abstraction-level mismatch | Same invariant enforced via different layers (e.g. proto's "too many misbehaviours" forbid vs. model's `do_eff_pct` cap) |
| Latent (untested) gap | Test suite passes but divergent path wasn't hit |

Coverage tells us *where we haven't looked yet*.  Every newly-covered
file is another opportunity to surface a kind 1–3 mismatch.  Coverage
is the **control variable** for the rate of spec refinement.

#### 9.1.2 Goal B — Inherit certified properties in I

Properties P₁ … Pₙ (share supply conservation, slash cap, last-
redeemer exactness …) are machine-proved about M.  The inference chain
we actually want is:

> If M's properties hold (Qed), *and* I conforms to M on every
> reachable state (lockstep), *and* our scenarios cover the reachable
> state space (coverage), then **I inherits M's properties**.

Each qualifier is load-bearing.  Coverage is the only one measurable
empirically.  Without it, we have *proof about the model* — a formal
artefact disconnected from the code anyone runs.

#### 9.1.3 The coupling

Goals A and B are not independent:

```
high coverage ──► more divergences surfaced ──► spec refined
     ▲                                               │
     │                                               ▼
 confidence ◄── properties proved about refined M ◄── M becomes
    in I                                             more faithful
```

- **Early project phase**: coverage primarily drives Goal A.  Every
  new covered path is likely to reveal a spec gap.  Finding rate is
  high.
- **Late project phase**: coverage primarily drives Goal B.  Divergence
  rate approaches zero; each new covered line becomes additional
  witness that I exhibits M's certified properties.

The same measurement drives different decisions at different project
maturities.  For staking, we observed the Finding rate drop from ~1
per session (sessions 1–15) to <1 per 5 sessions (sessions 20–28),
while source-code coverage climbed from baseline ~57 % to ~72 %
(union across variants).

### 9.2 A single coverage number is misleading

Coverage has **two orthogonal axes** — reporting only one creates
false signals.

| Axis | Measures | Blind to |
|---|---|---|
| Domain-space (`coverage_probe.ml`, 9-dim `eq_classes`) | "Visited every interesting state tuple?" | Which source lines executed |
| Source-code (`bisect_ppx` per-file %) | "Hit every path in `lib_protocol/*.ml`?" | Whether states were structurally novel |

Empirical evidence from session 28's 15-variant matrix (all 3 random
tools × 5 fixture/decoder variants, 120 s each, step_budget=15):

| Lever | Domain gain | Source gain | Assessment |
|---|---:|---:|---|
| Baseline random | — | 57 % avg | Reference |
| C.1 pdb100 | +60 % eq_classes | +10 pp avg | Unlocks slashing-ledger code |
| C.2 cycle-boundary | **+150 % eq_classes** | +12 pp avg | Biggest domain gain; unique on `forbidden_delegates_storage` |
| C.5 baker_edge | 0 | 0 | Dormant — needs Reward step variant |
| C.multi-staker | 0 | **+15 pp avg** | Unique on per-delegator code paths |
| AFL 1800 s | **−30 %** | 0 | Net loss at Level B |

**No single lever wins on both axes.**  C.5 looked promising a priori
(different reward-split arithmetic) but moved neither axis — because
the bakeoff's `do_tick_cycle rho = 0` never triggers reward paths.
Only the **dual-axis composition** revealed "C.5 is waiting for C.6"
as a concrete actionable next step.

Reporting only one axis would have called C.5 "no gain"; reporting
only the other would have said the same; but *together* they point
to a specific missing step-variant.  This is why the dual-axis rule
is now codified in `policy/CONFORMANCE_POLICY.md §Dual-axis coverage` as a
reporting mandate, not an optional convention.

### 9.3 AFL on a typed-step workload — stability and the encoding tax (2026-Q2 matrix)

A 24-row library bakeoff (6 tools × 4 durations, see `report/BENCHMARKS.md`)
revisited an earlier session's conclusion that "AFL is ineffective at
Level B."  Two findings, one methodological win and one substantive
limit.

**Methodological win — AFL fork-exec lifts stability 40.7 % → 98 %.**
The legacy `stateful_monolith_afl.exe` used `AflPersistent.run` so a
single AFL child handled many inputs back-to-back.  The model harness
accumulates state across iterations even when each test logically
resets, so AFL's bitmap stability collapsed to ~40.7 % — every
mutation's effect was drowned in cross-iteration noise.  Dropping
`AflPersistent.run` and letting `main()` exit per scenario makes
afl-fuzz fork-exec a fresh child per input; stability lifts to
~98 % across all three AFL rows (seeded, unseeded, Crowbar) and
holds across 300 / 900 / 1800 / 3600 s durations.  The throughput
penalty (~15 % slower per iteration) is recovered many times over
by the now-honest mutator gradient.  Recorded in
`memory/feedback_afl_forkexec_stability.md`.

The earlier "AFL stability 0.08 % at 1 h" measurement quoted in
session 29 stands; the fix was to switch off persistent mode, not
to extend the duration.

**Substantive limit — even with stability fixed, random walks
dominate AFL on this workload.**  At 3600 s the four random rows
reach 395–524 eq_classes; the three AFL rows reach 46–151.  AFL rows
are strictly dominated at every duration band.  Two mechanisms in
the matrix explain why:

| Mechanism | Evidence |
|---|---|
| **Encoding tax** | A scenario is 50 step codes × 5 bytes/step = 250 bytes of significant input.  AFL's uniform bit-flip + havoc mutations rarely produce step-code sequences our `Coverage_probe` rewards.  Random tools call the harness's typed generator directly and pay no tax. |
| **Bitmap saturation** | All three AFL rows reach ~19 400 `edges_found` within 300 s and stay there through 3600 s; `bitmap_cvg` is flat at 0.23 %.  Most edges are in shared bake-up / commitment code that any non-trivial scenario crosses.  AFL's feedback gradient is exhausted early. |

The takeaway is *not* "AFL is broken" but "AFL pays its way only
when the workload encoding admits productive mutations and the
edges-found gradient stays informative through the run."  Our
50-step typed harness violates both.  A future variant could swap
the step encoding for one AFL is more comfortable mutating
(length-prefixed type-tag) or move to Monolith's native typed
driver — both deferred to later cycles.

The exercise was worth running for two reasons.  First, it produced
an honest stability number (98 %) that lets us trust *any* future
AFL row's signal — without the fork-exec fix we'd never know if
0.23 % bitmap_cvg meant "saturated" or "drowned in noise."  Second,
the matrix Pareto frontier provides the per-CPU-hour evidence base
for routing future nightly budget toward random tools, not coverage-
guided fuzzers, on this class of workload.

**Generator fairness gap — the headline qualification.**  The initial
24-row matrix had three Monolith configurations but **none used
Monolith's typed-primitive generator framework**: the "Monolith-tag"
row was stdlib `Random.int` under the Monolith linker footprint;
the AFL rows used a hand-byte-stream decoder driven by `afl-fuzz`'s
mutator.  A follow-up Monolith-native extension row was added in
random mode using `Monolith.main` + declared typed primitives +
`Gen` /dev/urandom-driven PRNG — the same library-as-intended
shape that bam / qcheck / crowbar exercise through their respective
APIs.

The result **overturned the headline**: `monolith-native` reaches
524 eq_classes at 3600 s (+28 % over qcheck's 410, +18–32 % across
all four duration bands).  Monolith's `Gen` draws from /dev/urandom
directly rather than via a linear-congruential generator seeded
once, so its byte stream produces less correlation between
consecutive scenarios — which translates into faster discovery of
new equivalence-class signatures on a stateful step-code workload.
qcheck remains the runner-up; `bam` is dominated in every band.

Three architectural constraints surfaced while building the
Monolith-native row: (i) `Monolith.main`'s declared-primitives API
expects a reference and a candidate with comparable observable
results; our stateful conformance harness has no such split, so we
use an asymmetric pattern (ref = `nop`, candidate =
`apply_step_silently`) that suppresses harness-acceptable
rejections.  (ii) AFL mode is unreachable through `Monolith.main`:
Engine.run_afl uses `AflPersistent.run`, reverting to the 40 %
stability ceiling — see §Open follow-ups in `report/BENCHMARKS.md`.
(iii) `Monolith.main`'s `--timeout` granularity (1000 scenarios)
is too coarse for our ~0.7 s/scenario throughput, so we use an env-
var budget and an explicit SIGTERM handler to bypass Lwt's
signal-absorbing behaviour after `Lwt_main.run` completes.

These are workload-shape constraints, not Monolith bugs.  The
methodology lesson: **a library bakeoff is only fair when each
library is exercised through its intended generator framework**.
Without the monolith-native row, the matrix would have shipped
"qcheck Pareto-optimal" — a true claim about the *configurations
measured* but a false one about the *underlying library capability*.


### 9.4 Finding triage has a stable structure

Every spec–proto divergence falls into one of four categories:

| Tag | Meaning | Resolution |
|---|---|---|
| (a) | Spec is wrong (bug in the model) | Tighten spec; Rocq re-proof |
| (a') | Spec under-specified (missing guard / invariant) | Extend spec with new clause |
| (b) | Proto is wrong (bug in the implementation) | Report upstream |
| (c) | Abstraction-level mismatch (both correct, different layers) | Document, don't fix |

This 4-way triage was accreted over sessions (Finding 1–7+) and made
each subsequent Finding actionable in ≤ 1 session instead of an
open-ended debate.  Its cost is policy overhead; its benefit is
**eliminating "what do we do?" as a class of questions**.

The triage is paired with two procedural rules:

- **Fix-first, document-last.**  Don't write up a gap before
  attempting a fix.  Forces clarity: is it a bug or a feature?
- **Scope-restriction retraction.**  When a test is "too complex to
  write", first assume the scope restriction is wrong and the test
  is important — only then defer.  Multiple Findings (Finding 6,
  multi-staker assumption) hid behind "not in scope" until
  retraction.

### 9.5 Mandate structure externalises priority

- **A-series** (harness infrastructure): A.1 pdb100 fixture, A.2
  ChangeDelegate graduation, A.3 multi-staker.  Prerequisite for B
  and C — enables new scenarios / measurements.
- **B-series** (targeted regressions): hand-crafted scenarios pinning
  specific `findings/UNCOVERED_EDGE_CASES.md` items.  B.1 through B.5 (5 of
  5 effectively done).
- **C-series** (coverage growth): generator / decoder / fixture
  variants that make random walks reach previously-unreached states.
  C.1, C.2, C.5, C.multi done (4 of 7); C.3 blocked by proto forbid;
  C.4, C.6 need harness extensions.

"What's next?" is a 5-minute lookup against this structure, not an
open debate.  Policy persisted in `COVERAGE_INSTRUCTIONS.md`.

### 9.6 AI-assisted workflow: three layered roles for Claude

The methodology assigns Claude to three distinct tasks, each with an
explicit handoff back to the human:

#### 9.6.1 Mechanical scaffold (10× speedup on rote work)

- Rocq proof boilerplate: destruct chains, Qed-closing tactics, `_wf`
  lemma shape, mechanical cases.
- Cross-file propagation: renaming a Rocq record field → updating
  ~20 record literals + extraction facade + tests + LaTeX +
  regression tests in one pass.
- Build / script / measurement boilerplate: `dune` stanzas,
  bisect runner scripts, JSON parsing, coverage tables.

Human role: *what* to prove, not *how*.

#### 9.6.2 Discipline carrier (policy as code)

Every project artefact (`policy/CONFORMANCE_POLICY.md`, `CLAUDE.md`,
`MEMORY.md`, `history/JOURNAL.md`) encodes workflow rules.  Claude
maintains these automatically and **blocks itself** from shortcuts:

- Dual-axis coverage reporting is mandatory, not optional.
- Findings must be classified (a/a'/b/c) before any fix lands.
- Scope-restriction retractions are explicit ("this is NOT a gap
  because …"), not tacit.
- Fix-first enforcement: refuses to write a gap doc without a
  prior fix attempt.
- Policy accrual meta-rule: every novel situation → "should this
  become a written rule?".  Prevents discipline decay across
  sessions / team members.

Human role: adjudicate novel situations; Claude proposes policy
rules, human accepts/rejects.

#### 9.6.3 Strategic option-presenter (reasoning transparency)

For every non-trivial decision, Claude presents options (typically
A / B / C) with tradeoffs and picks a recommendation but expects
the human to potentially override.  Examples from session 28:

| Decision | Options presented | Human chose |
|---|---|---|
| Spec-proto alignment on Denounce repeat | (A) add Guard 5; (B) document asymmetry | A |
| AFL measurement on macOS | (A) rebuild local switch; (B) accept prior Linux data; (C) Lima VM | C |
| C.4 Double-attestation | (A) concrete dispatch; (B) symbolic-only; (C) defer | C |
| Finding 6/7 classification | (a) fix spec; (a') extend spec; (c) acknowledge | a' |

Human role: bring context Claude lacks (timelines, upstream
priorities, risk appetite, organisational constraints).  Claude
role: enumerate the option space honestly, surface tradeoffs,
recommend explicitly.

### 9.7 Limits of the methodology — worth stating honestly

- **Abstraction-level mismatches are unaudited by design.**  When
  proto enforces an invariant via a different layer (e.g.
  `forbidden` status preventing repeat denunciations vs.
  `do_eff_pct` arithmetic cap), lockstep still passes but we're not
  testing the same invariant.  Found by reasoning, not measurement.
- **Coverage converges below 100 %.**  Some paths are cross-protocol
  (upgrade migrations, RPC-only, alternative protocol versions) and
  aren't reachable from the staking harness.  Union coverage on 12
  staking files plateaus around 72 %.  That's a ceiling, not a
  failure.
- **AFL at Level B is useless.**  Resolved (Level A only).
- **Single-delegate scope.**  The spec is single-delegate;
  multi-delegate interactions (a staker staking on two delegates
  simultaneously, protocol-level but not semantically relevant)
  would need a meta-spec or scope extension.

### 9.8 Core messages if this feeds a report

In priority order:

1. **Formal methods in production is feasible.**  28 sessions, 94
   tests, 72 % source coverage on critical staking code, 7+ bugs
   caught, one production protocol.  The methodology transfers
   across components (tokens, op-ordering, validation, CLST, now
   staking = 5 experiments).
2. **Coverage needs two axes.**  Domain + source.  Report both or
   don't report.
3. **Tool choice matters less than you think.**  Random tools
   converge at Level B; AFL is Level A only.  Focus effort on
   harness / fixtures / generators.
4. **Spec-proto divergence is classifiable and cheap to resolve.**
   4-way triage + fix-first discipline = ~1 session per Finding.
5. **Measurable conformance drives decisions.**  When
   `slash_percentage.ml` shows 0 % source coverage, that's a red
   flag an entire code path is untested.  Union coverage is the
   honest summary number.
6. **AI-assistance gives 10× on rote work + policy enforcement;
   humans stay strategic.**  Three-role separation (scaffold /
   discipline / strategy) makes the handoff explicit and
   auditable.

## References

- `STATUS.md` — current state, proof statistics, assurance chain
- `FILES.md` — file map and dependency graph
- `METHODOLOGY.md` — per-layer design and proof techniques
- `policy/PBT_STACK.md` — nightly PBT strategy roadmap
- `report/BENCHMARKS.md` — quantitative metrics per stage (including session-28 Linux matrix)
- `history/JOURNAL.md` — session-by-session log
- `policy/CONFORMANCE_POLICY.md` — policy rules including `§Dual-axis coverage`
- `COVERAGE_INSTRUCTIONS.md` — mandate A/B/C templates
- `memory/project_staking_differential_findings.md` — findings ledger
- `memory/feedback_dual_axis_coverage.md` — coverage-axis rule rationale
- `memory/feedback_afl_vs_random_level_b.md` — when AFL wins vs. loses
- `.claude/commands/formal-*.md` — supervisor skills
