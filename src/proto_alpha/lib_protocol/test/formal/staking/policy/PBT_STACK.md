# PBT Stack — Nightly / On-Demand Coverage

This directory's conformance tests are **not part of CI-default**; they run
on a nightly schedule or on developer demand.  This gives us 4–12 h/night
of wall-clock budget instead of the ~60 s CI cap.  This document describes
the tooling path that turns that budget into the strongest achievable
empirical coverage.

## Toolchain conclusions (after 2026-Q2 matrix)

The 2026-Q2 bakeoff (`report/BENCHMARKS.md`; 6-tool canonical matrix from
`policy/BENCHMARK_POLICY.md` + a 7th-tool generator-fairness extension =
28-row final result set across 4 durations) **revised
the prior `Monolith / Crowbar` recommendation** at the top of this
stack.  Empirical Pareto frontier on the staking workload:

| Layer | Tool | Verdict | Source |
|---|---|---|---|
| Random nightly | **monolith-native** | **Pareto-optimal at every duration band**.  524 eq_classes at 3600 s — +28 % over qcheck.  Uses Monolith's `declare` + `Monolith.main` + `Gen` /dev/urandom-driven PRNG. | `report/BENCHMARKS.md §2` |
| Random nightly (alt) | **qcheck (QCheck2)** | Runner-up at every band; joins the 3600 s frontier (410 eq at 1 s less than monolith-native). | `report/BENCHMARKS.md §2` |
| Random nightly (alt) | **monolith (random)** | "Monolith-tag" — stdlib `Random.int` under the hood.  Joins the 3600 s frontier at 399 eq.  Superseded by monolith-native (above) for new work; retained for back-compat / link-footprint methodology row. | `report/BENCHMARKS.md §1` |
| Random nightly (alt) | **bam** | Dominated in every band; cheap to keep for shrinker ergonomics. | `report/BENCHMARKS.md §2` |
| AFL-guided | **monolith-afl-seeded** | Strictly dominated by all four random rows at every duration; encoding tax + bitmap saturation.  Stability now ≥ 98 % via fork-exec, but eq_classes plateaus ~151. | `report/BENCHMARKS.md §1, §3` |
| AFL-guided | **crowbar** | Smallest corpus, weakest eq_classes (≤ 52).  Retain as the arithmetic-unit fuzzing tier; not a Level-B candidate. | `report/BENCHMARKS.md §3` |

The earlier `policy/PBT_STACK.md` recommendation (Monolith primary nightly,
AFL drives via coverage feedback) is **partly vindicated**: Monolith
IS the primary nightly winner — but in its random-mode generator form
(`stateful_monolith_native.exe`), not via coverage-guided AFL.  The
AFL-Monolith integration remains blocked by `Monolith.main`'s
`AflPersistent`-based AFL mode (see `report/BENCHMARKS.md §Open follow-ups #0`).
The canonical nightly stack is now **monolith-native (~30 min) +
qcheck (~30 min) for stateful conformance; Crowbar reserved for
arithmetic-unit fuzzing**.

See `report/BENCHMARKS.md §Methodology` for the AFL fork-exec stability fix
(40.7 % → 98 %) — the original methodology win of the matrix — and
`memory/feedback_afl_forkexec_stability.md` for the cross-project
lesson.  See `report/BENCHMARKS.md §Monolith-native design` for the typed-
primitive asymmetric ref/candidate pattern that closed the
generator-fairness gap and overturned the original "qcheck dominant"
headline.

## Layers

```
┌──────────────────────────────────────────────────────────────────┐
│  Proofs (G3 + G5 c):  spec ≡ model and spec ≡ protocol-arithmetic │
│  (ConsensusStakingRefinement.v + SharesProtocol.v)               │
│  — mathematical guarantee on the primitives                      │
├──────────────────────────────────────────────────────────────────┤
│  Monolith (nightly, ~4 h)                                        │
│  — AFL-guided differential fuzzing of stateful scenarios         │
│  — reference: extracted StakingModelZ; candidate: ValidationMach │
│  — discovers boundaries via coverage instrumentation             │
├──────────────────────────────────────────────────────────────────┤
│  Crowbar (nightly, ~30 min)                                      │
│  — arithmetic-unit fuzzing: shares_of_tez, do_slash_split, etc. │
│  — pure-function, no state machine                               │
├──────────────────────────────────────────────────────────────────┤
│  QCheck2 / Alcotest (pre-push sanity, ~24 s)                    │
│  — 13 stateful PBT cases (2 baseline + 1 differential_biased    │
│    + 10 differential_fixed_*)                                    │
│  — run locally before push; not CI-default                       │
│  — typed via phantom types (Mutez/Shares/Cycle/Pct)              │
└──────────────────────────────────────────────────────────────────┘
```

## Role of each layer

### Proofs (top, strongest)

- **G3 — `ConsensusStakingRefinement.v`** (done): forward simulation
  between Layer 1 (`ConsensusStakingSpec.v`) and Layer 2
  (`ConsensusStakingModel.v`).  Proves spec ≡ executable model.
- **G5 (c) — `SharesProtocol.v`** (in progress): mechanizes the
  protocol's mint/redeem/slash-split arithmetic as Rocq definitions and
  proves them extensionally equal to the spec's equivalents.  Current
  state: `mint_conforms`, `redeem_conforms` at Qed; slash-split pending
  section-var threading; adaptive slash percentage (double-attestation)
  and `allowed_staked_frozen` still to mechanize.

Every function proved here can be REMOVED from the empirical testing
budget — the Monolith/Crowbar work below focuses on the *un-proved*
parts (cycle-boundary logic, queue management, multi-step drift).

### Monolith (primary nightly runner)

- Package: `monolith` (opam, available), author François Pottier (INRIA).
- Depends on `afl-persistent` (already in opam switch) and the `afl-fuzz`
  binary (install: `brew install afl++` on macOS, `apt install afl++` on
  Linux).
- Strategy: AFL fuzzes the extracted model with coverage feedback, so it
  discovers untested branches automatically — no hand-tuned boundary
  generators required.
- Stateful interface: declare each staking operation (stake, unstake,
  tick-cycle, denounce, finalize, change-delegate) as a Monolith "primitive"
  with its typed signature; Monolith generates sequences.
- Shrinking: AFL minimizes failing inputs; counterexamples typically
  ≤10 operations even from hour-long runs.

**Ergonomic enhancement — port bam techniques onto Monolith:**

| bam feature | Port path |
|---|---|
| `[@deriving gen]` ppx | write a ppx_monolith that emits Monolith primitive declarations from OCaml ADTs — ~200 lines, one-time |
| Hash-based flake detection | wrap Monolith's driver with our own `~hash` input logger |
| Tezt reporting | spawn Monolith as sub-process inside `Tezt.Test.register` for a given nightly tag |

### Crowbar (arithmetic-unit fuzzing)

- Package: `crowbar` 0.2.1 (already installed in the switch).
- Targets: the pure-arithmetic functions exposed by the extracted model
  and the protocol's `Staking_pseudotoken_repr` / `Tez_repr.mul_ratio`.
- Each test: `let prop (delta, sf, ts) = do_mint delta sf ts = proto_mint_shares delta sf ts`.
- Run budget: short (~30 min) — pure functions cover quickly.
- Crowbar's AFL mode also works; for the arithmetic layer, straight
  random is fine because the input space is 3-tuples of integers.

### QCheck2 + bam-style harness (local dev only)

- The existing 63-case Alcotest suite stays as the "local sanity" tier.
- No additional bam integration needed for nightly since Monolith
  supersedes it; keep bam's techniques (ppx, shrinkers) as
  fragments imported into the Monolith wrapper.

## Roadmap

| Step | Description | State |
|---|---|---|
| 0 | Rename to `differential`; Zarith widening | ✅ done |
| 1 | Seed `SharesProtocol.v` with mint+redeem equivalence | ✅ done (2 thm at Qed) |
| 2 | Add `allowed_ext_conforms` (section-var threading)  | ✅ done (Qed in `SharesProtocolLemmas` section) |
| 3 | Add `slash_pct_conforms` — Double_baking + Double_attestation (exact + ≤1-unit bound) | ✅ done — all at Qed |
| 3b | Also added `slash_split_conforms` in-section | ✅ done (Qed) |
| 4a | Toolchain validation: minimal Monolith test of pure arithmetic | ✅ done 2026-04-21 — 330 K ops/s, 0 divergences on do_mint/do_redeem; afl++ installed |
| 4b | Monolith on SymbolicMachine (scope revised after throughput analysis) | ✅ done 2026-04-21 — 55 K ops/s on stateful SM, 1 M scenarios in 30 s, 0 wf violations.  AFL mode requires Linux CI or `sudo afl-system-config` on macOS. |
| 5 | Write `ppx_monolith_gen` or use existing Monolith helpers | ✅ superseded 2026-05-12 (session 62) — the monolith-native row declares typed primitives directly via Monolith's `declare` API (`test/bakeoff/stateful_monolith_native.ml`); no ppx needed |
| 6 | Add Crowbar arithmetic tests: `test_shares_arith_crowbar.ml` | ✅ done — `test/bakeoff/test_shares_arith_crowbar.ml`; ran as the arithmetic-tier rows of the 2026-Q2 matrix (`report/BENCHMARKS.md §3`) |
| 7 | CI job: nightly Monolith (4 h), nightly Crowbar (30 min) | ⏳ infrastructure — needs nightly-runner buy-in (see §Open decisions #1); out of project scope, runs on-demand via `test/bakeoff/nightly.sh` meanwhile |
| 8 | Retire `genopt_denounce_val` overflow gate | ✅ done 2026-04-21 session 6 — gate removed after root-causing Finding 3 to a test-harness double-conversion bug in `SymbolicMachine.apply_step` (ExternalUnstake).  All 63 tests pass with gate removed and Denounce firing at genesis scale. |
| 9 | Phantom types (`Mutez.t`, `Shares.t`, `Cycle.t`, `Pct.t`) throughout the facade and consumer tests | ✅ done 2026-04-21 session 7 — compile-time enforcement of tez/shares/cycle/percentage distinction.  Finding-2/3-class bugs now impossible without explicit conversion. |

## Why this stack beats bam-alone

| Property | QCheck/bam alone | Proposed stack |
|---|---|---|
| Branch coverage | uniform random | AFL-guided (2–10× improvement per CPU-hour in similar domains) |
| Boundary discovery | manual (hand-tuned `boundary_small`) | automatic via coverage feedback |
| Arithmetic guarantee | probabilistic | formal proof for mint/redeem (extending to slash, pct) |
| Counterexample size | tail-drop shrinker | AFL minimization — typically much smaller |
| Nightly budget utilisation | iteration count scales linearly | AFL search scales super-linearly on new branches early |

## Open decisions (record before starting Step 4)

1. Do we install `afl-fuzz` on the nightly CI runner or use Monolith's
   non-AFL fallback (random mode)?  The former is better but needs
   infrastructure buy-in.
2. Do we want the Monolith spec to include all 7 transitions, or start
   with a subset (stake, unstake, tick_cycle, denounce) and extend?
3. What's the fail-loud threshold?  I'd suggest: any divergence found
   by Monolith opens a new Finding N entry and the scenario becomes a
   permanent regression test under `test/regressions/` (hand-written
   Alcotest per `policy/CONFORMANCE_POLICY.md` Exception).
