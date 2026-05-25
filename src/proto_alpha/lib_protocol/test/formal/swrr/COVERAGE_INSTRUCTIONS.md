# SWRR formal — COVERAGE INSTRUCTIONS

Task templates to strengthen coverage. Cross-references apparatus-level
coverage policy at `~/.claude/skills/formal-apparatus/docs/coverage.md`.

## Coverage targets

- **Domain (eq-class) coverage**: track via `test_helpers/coverage_probe.ml`.
  Plateau across 3 consecutive long-duration runs (±2%) = lock-eligibility.
- **Source coverage**: track via `bisect_ppx` on
  `lib_protocol/swrr_sampler.ml` when feasible. Best-effort while the
  `bisect_ppx_ppx` vs `tezos_smart_rollup_wasm_in_memory` incompatibility
  persists. Reported in `report/BENCHMARKS.md` dual-axis table.

## Domain axis — eq-class tuple

7-dim tuple, recorded once per PBT scenario:

| Dim | Field | Range / buckets |
|---|---|---|
| 1 | `delegate_count` | `[1, 2, 3-5, 6-10, 11-50, 51+]` |
| 2 | `round` | `[0, 1, 2, 3-9, 10-99, 100+]` |
| 3 | `stake_distribution_shape` | `uniform`, `bimodal`, `power_law`, `single_dominant`, `near_equal` |
| 4 | `prior_credit_bucket` | `all_zero`, `mixed_signs`, `near_-S`, `near_+S`, `at_lemma_3_1_boundary` |
| 5 | `selection_event` | `round_0_lookup`, `round_r_lookup`, `precompute_full_cycle`, `cycle_transition` |
| 6 | `tie_present` | `none`, `pair`, `triple_or_more` |
| 7 | `cycle_offset` | `first_cycle`, `mid_cycle_run`, `post_deactivation`, `post_new_delegate` |

## Standard tasks

### Adding a new eq-class

1. Identify the gap via `report/BENCHMARKS.md §coverage findings` or
   `findings/UNCOVERED_EDGE_CASES.md`.
2. Extend the Monolith-native generator in `test_helpers/swrr_machine.ml`
   (or its bake-off wrapper at `test/bakeoff/`) to produce inputs hitting
   the new eq-class.
3. Run mandatory **5-min smoke** via `dune exec test/bakeoff/monolith_native.exe
   -- --duration 300s`. Apparatus expects this on every generator update.
4. Optionally run full duration (1h or 4h) to re-baseline.
5. Update `report/BENCHMARKS.md` dual-axis table with new eq-class count.
6. Append `history/JOURNAL.md` one-liner.

### Adding a regression test for a finding

1. Confirm finding has been classified by user (`a`, `a'`, `b`, `c`).
2. Create `test/regressions/test_swrr_F<NN>_<short_name>.ml`.
3. File MUST start with comment linking to `findings/DIVERGENCE_FINDINGS.md`
   §F-NN.
4. File MUST exercise at least one `lib_protocol` symbol (canonical
   entry points: `Swrr_sampler.select_bakers_at_cycle_end`,
   `Swrr_sampler.get_baker`, `Swrr_sampler.reset_credit_for_deactivated_delegates`).
5. Run; verify GREEN.
6. Update `STATUS.md` §"Test intensity" + §"Open findings".

### Running `/formal-check`

Before any project-level lock or milestone:

1. Invoke `/formal-check` in Claude Code.
2. Resolve any BLOCKERs.
3. Resolve or document any WARNINGs.
4. Verify CMBT completeness chain (7 links) — `/formal-check` step 5.
5. Pre-lock only: `Print Assumptions` on every theorem in
   `theories/SwrrSpec.v` returns "Closed under the global context".
6. Pre-lock only: LaTeX-Rocq reconciliation pass — diff each LaTeX theorem
   statement against its Rocq signature.

## Coverage saturation criterion

Eq-class plateau definition: three consecutive long-duration bake-off runs
produce eq-class counts within ±2% of each other AND no new generator path
added between runs. See apparatus `docs/coverage.md` for details.

## Project-specific notes

- **Tier 1 (must-cover-before-lock)** includes: zero-credit newcomer
  delegate; deactivation reset; round-0 lookup at level 0 / R-1; single
  delegate (n=1); two equal-stake delegates with no prior credit (forces a
  tie on tick 1).
- **Tier 3 boundary values**: level 0, R-1; round = 0, 1, R-1, R; stake = 0,
  1, S-1, S (where one delegate owns near-total stake); credit bound
  endpoints (-S+1, S-1).
- **Tier 4 multi-actor scenarios**: cycle transition mixing carry / drop /
  new-delegate cases; deactivation of the previous cycle's high-credit
  winner; alternating deactivation/reactivation across two cycles.
- **Tier 5 rare paths**: round ≥ blocks_per_cycle (must still wrap via mod);
  total_stake = 1 with single delegate (S = 1, all selections trivially go
  to that delegate).
