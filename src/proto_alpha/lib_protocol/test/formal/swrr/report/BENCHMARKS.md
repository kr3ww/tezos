# SWRR — Benchmarks

Dual-axis coverage measurements. Required schema per apparatus
`docs/coverage.md` §Dual-axis report table.

## Definitions

- **Eq-classes**: count of distinct domain tuples recorded by
  `test_helpers/coverage_probe.ml` (7-dim — see
  `COVERAGE_INSTRUCTIONS.md`)
- **Source-cov %**: line coverage from `bisect_ppx` on
  `lib_protocol/swrr_sampler.ml` (when feasible)
- **Pareto**: a row is Pareto-optimal if no other row strictly dominates it
  on (eq-classes, source-cov %)
- **Divergences**: count of differential failures (model output ≠ proto
  output)
- **Stability**: AFL bitmap stability (% — n/a for non-AFL tools)

## Coverage table

<!-- Update after every bake-off run. -->

| Row | Tool | Duration | Eq-classes | Source-cov % | Divergences | Notes |
|---|---|---|---|---|---|---|
| 1 | QCheck2 (quick) | 3000 rand + 6000 det | 212 | 13% best-effort (see §Source-cov) | 0 | `test/swrr_pbt.ml` — family grammar × proven-invariant + metamorphic oracles on the certified extraction.  Pure model; CI-fast tier.  Grammar incl. the M3 Tier-4 families (`large_power_law` D≥51, `bimodal` ~49% whale). |
| 2 | Monolith-native (long) | **1 h random run (254 909 scenarios)** | 288 | — (same model) | 0 | `test/bakeoff/swrr_monolith_native.ml` — same grammar + oracles, coverage-guided under AFL.  1-hour run (pre-lock coverage boost): 254 909 scenarios, 0 divergences, 288 eq-classes.  Explores more of the entry-config space than QCheck2 (288 > 212). Pure model. (Throughput ~71 scen/s: the D≥51 Tier-4 shapes are heavier than the small-D families.) |
| 3 | model-vs-proto differential | 49 reps (1 per clean eq-class) | 49 | — (proto path; not instrumentable here) | 0 | `test/swrr_model_proto_diff.ml` (M1f+M3) — extraction `precompute_cycle` vs real `Swrr_sampler.select_bakers_at_cycle_end` on tie-break-robust quantities (win counts = s_i/gcd; return-to-0 credits).  Clean, proto-feasible (S0 ≤ 380, D ≤ 60) eq-classes; incl. the Tier-4 50+-delegate power-law + ~49%-whale bimodal reps. |

Pareto: rows 2 and 1 are eq-class-comparable on the same model (Monolith
dominates QCheck2 on the structural axis); row 3 is a different axis (proto
differential, not pure-model breadth) and is non-dominated.  All three rows
report **0 divergences / 0 oracle violations**.

## Plateau status

- Most recent eq-class count: **288** (Monolith-native 1-hour run,
  254 909 scenarios, 0 divergences); 212 (QCheck2 quick); 49
  (proto-differential, clean proto-feasible subset).
- Plateau evidence: the Monolith count is DECELERATING toward saturation —
  258 (12 s) → 275 (40 s) → **288 (1 h / 254 909 scenarios)**, i.e. +17 then
  +13 over a ~90× longer run, consistent with near-saturation of the
  generator's reachable entry-config eq-class space.  0 oracle violations /
  divergences across all runs.  (A strict 3-run-±2%-same-duration plateau
  sweep remains the formal `/formal-check` step-5 gate; the 1-hour run is the
  pre-lock coverage boost and the strongest single long run.)
- Generator-update timestamp: 2026-06-09 (M3; `Swrr_generators` gained
  `large_power_law` + `bimodal` for the Tier-4 multi-actor rows).
- Stale: no (table refreshed at M3, 2026-06-09).

## Tool choice

Per apparatus `policy/PBT_STACK.md`:

- Quick tests: **QCheck2** (CI / dev loops)
- Long runs: **Monolith-native** (5-min smoke on generator update + optional
  full duration)

No other PBT libraries. The 2026-Q2 28-row bake-off matrix in the staking
project was a one-time methodology phase; canonical going forward is
QCheck2 + Monolith-native only.

## Source-cov

The eq-class (structural) axis is the lock signal for SWRR; source-cov is the
secondary axis the dual-axis mandate requires, and it **saturates trivially**
here for two reasons predicted in the completion plan:

- SWRR is one tiny algorithm — a credit-tracking R-tick fold — so line
  coverage carries little structural signal once the entry-config families are
  exercised.
- The only `bisect_ppx`-instrumentable target in this dune setup is the
  certified model library `swrr_model`, whose `bisect-ppx-report summary` reads
  **70/535 = 13%**.  That denominator is dominated by `SwrrModelZ.ml`
  (527 points, 12.5%) — auto-extracted Rocq stdlib code (generic list / `Z` /
  `nat` helpers) that the SWRR cycle never calls.  The hand-written facade
  `SwrrModel.ml` is 4/8 = 50% (the unexercised half is `baker_at` /
  `cycle_transition` / `deactivation_reset`, used by the conformance harness,
  not the pure-model PBT).  So the raw 13% is an extraction-bloat artifact, not
  a coverage gap.
- The doc's intended source-cov target is the PROTO `lib_protocol/swrr_sampler.ml`,
  which is not feasibly instrumentable here (proto-wide `bisect_ppx` is out of
  scope + the upstream incompatibility below).  The model-vs-proto differential
  (row 3) is the assurance that the proto path agrees with the certified model,
  in lieu of a proto line-coverage number.

## Open follow-ups

- `bisect_ppx_ppx` is currently incompatible with
  `Context.Proof.(tree t)` syntax in
  `tezos_smart_rollup_wasm_in_memory.ml` (per staking project's
  `report/BENCHMARKS.md §Open follow-ups`). Proto-side source-cov reported as
  best-effort / deferred until upstream resolves (see §Source-cov).
- A 3-run ±2% eq-class plateau sweep of the Monolith long runner (the lock
  threshold) — single landed run so far; full plateau sweep is the M5 lock gate.

## Replay

```
# Quick tier (QCheck2) — pure model, CI-fast
dune exec src/proto_alpha/lib_protocol/test/formal/swrr/test/swrr_pbt.exe

# Long tier (Monolith-native) — coverage-guided breadth (random fallback)
dune exec \
  src/proto_alpha/lib_protocol/test/formal/swrr/test/bakeoff/swrr_monolith_native.exe

# Proto differential (M1f) — extraction vs real Swrr_sampler per eq-class
dune exec \
  src/proto_alpha/lib_protocol/test/formal/swrr/test/swrr_model_proto_diff.exe

# Best-effort model source-cov
dune exec --instrument-with bisect_ppx \
  src/proto_alpha/lib_protocol/test/formal/swrr/test/swrr_pbt.exe
bisect-ppx-report summary --per-file
```
