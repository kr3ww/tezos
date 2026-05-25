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
| _(none yet)_ | — | — | — | — | — | scaffold only at Phase 5 |

## Plateau status

- Most recent eq-class count: —
- Latest three runs (±2% test): —
- Generator-update timestamp: —
- Stale: yes/no

## Tool choice

Per apparatus `policy/PBT_STACK.md`:

- Quick tests: **QCheck2** (CI / dev loops)
- Long runs: **Monolith-native** (5-min smoke on generator update + optional
  full duration)

No other PBT libraries. The 2026-Q2 28-row bake-off matrix in the staking
project was a one-time methodology phase; canonical going forward is
QCheck2 + Monolith-native only.

## Open follow-ups

- `bisect_ppx_ppx` is currently incompatible with
  `Context.Proof.(tree t)` syntax in
  `tezos_smart_rollup_wasm_in_memory.ml` (per staking project's
  `report/BENCHMARKS.md §Open follow-ups`). Source-cov reported as
  best-effort until upstream resolves.
- Monolith-native vs QCheck2 head-to-head benchmark deferred to Phase 6,
  after generator parity reached.

## Replay

<!-- Phase 6 will populate. Typical pattern:
dune exec test/bakeoff/monolith_native.exe -- --duration 1h
dune exec test/bakeoff/qcheck2.exe -- --duration 1h
-->

_(no bake-off executables at Phase 5)_
