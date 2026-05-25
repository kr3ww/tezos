# policy/BENCHMARK_POLICY.md — Level B bakeoff discipline

**Scope.** Multi-duration bakeoff that compares PBT tools at the
stateful `ValidationMachine` conformance workload. Enforces identical
budgets, canonical binaries, dual-axis coverage, scenario sampling,
and a ledger-backed audit trail so benchmark rows can't be
fabricated, misattributed, or silently truncated.

Every rule below is a **hard requirement**, not a "best effort" — the
runner script MUST refuse to produce a final table when any gate
fails.

## 1. Canonical matrix (6 tools × 4 durations = 24 rows, step_budget = 50)

This section defines the **policy baseline**: the 24-row matrix run
by `scripts/run_matrix_2026Q2.sh`.  A 7th tool (`monolith-native`)
was added post-matrix as a generator-fairness extension and is
documented separately in `report/BENCHMARKS.md §1` (28-row result table)
and `report/BENCHMARKS.md §Methodology — Monolith-native design`.  The
extension uses its own runner (`scripts/run_monolith_native_single_row.sh`)
because chained per-row execution exhibits a progressive slowdown
of unknown cause (see `report/BENCHMARKS.md §Open follow-ups #1`); the
policy below remains the canonical 6-tool definition.

**Durations:** 300 s, 900 s, 1800 s, 3600 s — per-duration batching
(all 6 rows at 300 s → all 6 at 900 s → … → all 6 at 3600 s) so any
partial result is a coherent slice.

**Tools:**

| # | Tool                         | Binary                                          | Invocation                                                                               | Env                  |
|---|------------------------------|-------------------------------------------------|------------------------------------------------------------------------------------------|----------------------|
| 1 | bam                          | `stateful_bam.exe`                              | `stateful_bam.exe $BUDGET_S 50`                                                          | —                    |
| 2 | QCheck2                      | `stateful_qcheck.exe`                           | `stateful_qcheck.exe $BUDGET_S 50`                                                       | —                    |
| 3 | Monolith-tag *(see note)*    | `stateful_monolith.exe`                         | `stateful_monolith.exe $BUDGET_S 50`                                                     | —                    |
| 4 | Monolith-AFL seeded          | `stateful_monolith_afl_forkexec.exe` + afl-fuzz | `afl-fuzz -V $BUDGET_S -i $SEEDS -o $OUT -t 30000 -- stateful_monolith_afl_forkexec.exe` | (seeded default)     |
| 5 | Monolith-AFL unseeded        | same binary as row 4                            | same afl-fuzz command as row 4                                                           | `STAKING_UNSEEDED=1` |
| 6 | Crowbar (AFL-wrapped)        | `stateful_crowbar.exe` + afl-fuzz               | `afl-fuzz -V $BUDGET_S -i $SEEDS -o $OUT -t 30000 -- stateful_crowbar.exe`               | —                    |

**Methodology disclosures (must be in the write-up):**

- **Row 3 (Monolith-tag)** uses stdlib `Random.int` under the hood,
  not Monolith's `Gen.lt`. Monolith's library is exclusively
  AFL-byte-stream driven: `Gen.lt` raises `OutOfInputData` outside
  `Monolith.main` (which requires declared candidate-vs-reference
  primitives — not how our harness is structured). The Monolith
  library is force-linked into the binary so the row name is
  faithful at the linker level; the row should be read as "Random
  with a Monolith link footprint", not as a measurement of
  Monolith's PRNG.
- **Rows 4 & 5 (Monolith-AFL)** use the fork-exec variant
  (`stateful_monolith_afl_forkexec.exe`), not the legacy persistent
  driver (`stateful_monolith_afl.exe`). Fork-exec lifts AFL bitmap
  stability from 40.74% (persistent, state-accumulation noise) to
  98.29% (fork-exec, fresh state per input). Throughput drops ~15%
  but per-CPU-hour coverage rises because the mutator's feedback is
  no longer drowned in noise. The legacy persistent binary remains
  in the codebase as a code archive but is NOT a canonical matrix
  row.
- **Row 6 (Crowbar)** terminates each test invocation with `exit 0`
  after one scenario so afl-fuzz forks a fresh child per input.
  Without this, Crowbar's default loop falls back to /dev/urandom
  and spins forever (no AFL feedback). Stability: 98.35%.
- **The seeded vs unseeded distinction (rows 4 vs 5)** is controlled
  ONLY by the `STAKING_UNSEEDED=1` environment variable — no code
  revert, no duplicate binary.

All rows share: `step_budget=50`, single Lima VM aarch64 host,
quiescent CPU (no parallel builds), one seed file
(`dd if=/dev/urandom of=$SEEDS/s1 bs=250 count=1`).

## 2. Artifacts every row must produce

Under `coverage/bakeoff_2026Q2/row_{tool}_{budget_s}s/`:

- `runner_stats.json` — `{tool, iter, time_s, scen_per_s, divergences, eq_classes, step_budget}`
  (random tools) or AFL's `fuzzer_stats` file copied here (AFL rows).
- `bisect_*.coverage` files — written by `bisect_ppx` instrumentation
  of `proto_alpha/lib_protocol/*.ml`.
- `bisect_report.txt` — output of
  `bisect-ppx-report summary --per-file --coverage-path …` plus the
  global `Coverage: X/Y (Z%)` line. Branch coverage if supported by
  bisect_ppx 2.8.3; line coverage at minimum.
- `bisect_audit_modules.txt` — coverage filtered to the 10
  audit-walked modules (`staking.ml`, `staking_pseudotokens_storage.ml`,
  `stake_storage.ml`, `delegate_storage.ml`, `slash_percentage.ml`,
  `unstake_requests_storage.ml`, `delegate_cycles.ml`,
  `frozen_staker_repr.ml`, `delegate_slashed_deposits_storage.ml`,
  `already_denounced_storage.ml`).
- `scenarios_sample.json` — first 4 scenarios with
  `{iter_idx, codes, steps}`.
- `scenarios_extremes.json` — longest scenario (by step count) and
  slowest scenario (by wall-clock duration_us), each with full
  `{iter_idx, length, duration_us, codes, steps}` reproducer. Random
  drivers update in-process via `SCENARIO_EXTREMES_FILE`; AFL rows
  derive these post-run by replaying the corpus through
  `replay_afl_corpus.exe`.
- `coverage_curve.tsv` — every 30 s, a sample of
  `(elapsed_s, bisect_global_pct, bisect_audit_pct, edges_found)`.
  Used for the time-to-N% coverage analysis and the convergence
  epoch metric.
- `op_mix_histogram.json` — frequency of each step constructor
  across all sampled scenarios.
- `binary.md5`, `source.md5` — md5 of the exe and the source file
  (`bakeoff_stateful.ml` + driver source) used for this row.
- `cmdline.txt`, `env.txt` — exact invocation and environment
  captured at start.

Rows 4, 5, 6 (AFL-driven) additionally produce `corpus/` (copy of
AFL's queue directory at end of run) and `divergence_N.json` for
each crash discovered (full repro: scenario codes + spec trace +
proto trace + diff).

## 3. Ledger — `coverage/bakeoff_2026Q2/ledger.jsonl`

One JSON line per row. Written BEFORE the run starts (`status: started`)
and updated at completion (`status: completed` /
`preflight_failed` / `inflight_failed` / `postflight_failed`).
Schema:

```json
{
  "row_idx": 1,
  "tool": "bam",
  "duration_s": 300,
  "model_revision": "0f7c26d63b…",
  "binary": "/path/stateful_bam.exe",
  "binary_md5": "…",
  "source_md5": "…",
  "switch": "ocaml-variants.5.3.0+options+afl",
  "cmdline": "…",
  "env": {…},
  "seed_file_md5": "…",
  "start_time": 1776990000,
  "end_time": 1776990300,
  "measured_duration_s": 298.4,
  "iter": 1493,
  "execs_per_sec": 5.0,
  "eq_classes": 130,
  "divergences": 0,
  "afl_stability_pct": null,
  "afl_crashes": null,
  "src_cvg_global_pct": 12.55,
  "src_cvg_audit_pct": 38.12,
  "branch_cvg_audit_pct": 31.4,
  "longest_scenario": {"iter_idx": 87, "length": 50, "duration_us": 712014, ...},
  "slowest_scenario": {"iter_idx": 142, "length": 50, "duration_us": 1842977, ...},
  "time_to_first_divergence_s": null,
  "convergence_epoch_s": 280,
  "generator_wastage_rate": 0.16,
  "rss_peak_mb": 412,
  "artifact_dir": "coverage/bakeoff_2026Q2/row_bam_300s/",
  "status": "completed"
}
```

For AFL rows, `afl_stability_pct` and `afl_crashes` are populated
from afl-fuzz's `fuzzer_stats`. For random rows, both are `null`.

The new `report/BENCHMARKS.md` table is generated FROM the ledger by `jq`.
I do not type benchmark numbers by hand. If a field is missing or
invalid, the corresponding cell is `—` or `INCOMPLETE`, never
extrapolated or back-computed from a shorter run.

## 4. Preflight gates (per row, before the run starts)

1. Canonical binary exists at the expected path.
2. Source files `bakeoff_stateful.ml` and driver source exist.
3. Binary md5 + source md5 captured into the ledger row.
4. `model_revision` captured (git rev-parse HEAD).
5. Switch name captured (`opam switch show`).
6. Env vars echoed into `env.txt`. For row 5,
   `STAKING_UNSEEDED=1` must appear; for row 4 it must not. For row 6,
   no special env needed.
7. `SCENARIOS_SAMPLE_FILE`, `SCENARIO_EXTREMES_FILE` set to per-row
   artifact paths.

Any failure → ledger status `preflight_failed`; row skipped; runner
continues with the next row but marks the cell `INCOMPLETE (preflight)`.

## 5. Inflight gates (during the run)

- Background watcher polls the runner PID every 60 s. If the PID
  dies before the run has seen at least 0.95 × `duration_s` of
  elapsed wall clock, the row is marked `inflight_failed`; runner
  moves on.
- AFL rows additionally require `fuzzer_stats:run_time` to be
  monotonically increasing; a frozen stat is treated as death.
- Coverage curve sampling: every 30 s, the watcher snapshots
  bisect counters and AFL `edges_found` to `coverage_curve.tsv`.

## 6. Postflight gates (per row, before writing anything)

Three hard checks; all must pass for `status: completed`:

1. **Duration.** `measured_duration_s ≥ 0.95 × duration_s`.
2. **Artifacts.** All files in §2 exist and are non-empty.
   `scenarios_sample.json` must contain ≥ 4 scenarios.
   `scenarios_extremes.json` must have both `longest` and `slowest`
   non-null.
3. **Coverage report.** `bisect_report.txt` parses to a non-empty
   per-file table, and the global `Coverage:` line is present.
4. **AFL stability (rows 4 / 5 / 6 only).** `afl_stability_pct ≥ 80`.
   Below 80% → `postflight_failed` with `reason: afl_stability_low`;
   row's cell marked accordingly. (Per session's stability gate
   decision; current measured baseline at fork-exec ≈ 98%.)

A row that fails any postflight gate is written to the ledger as
`postflight_failed` with an explicit `reason` field. The cell in
the new `report/BENCHMARKS.md` is written as `INCOMPLETE (postflight:<reason>)`
— never silently replaced by a shorter-window value.

## 7. Ledger access path — surfaced at every checkpoint

Each runner output line MUST contain the ledger path and the row
offset, e.g.:

```
[row 7/24 bam 900s] starting; ledger row written → coverage/bakeoff_2026Q2/ledger.jsonl#L7
[row 7/24 bam 900s] duration=897s eq_classes=412 src_cvg=18.21% audit_cvg=51.7% OK
             ledger=coverage/bakeoff_2026Q2/ledger.jsonl#L7
             artifacts=coverage/bakeoff_2026Q2/row_bam_900s/
```

Final summary MUST include the ledger full path, a file-tree listing
of `coverage/bakeoff_2026Q2/`, and per-row artifact paths so every
number in the final table can be re-derived by `jq` / `cat` on the
artifacts — independently of any prose.

## 8. "Task done" rule

The 24-row matrix is `completed` if and only if **24 of 24 rows have
`status: completed`** in the ledger with all postflight gates passed.
Partial matrices (e.g. 23 / 24) are reported as such, leaving the
task `in_progress`, awaiting a decision. I do not decide to ship
partial data unilaterally.

For the per-duration batching, partial completion is reported per
duration band (e.g. "all 6 rows at 300 s + 900 s complete; 1800 s + 3600 s
pending").

## 9. Prohibited fabrications

Anti-patterns explicitly forbidden:

- Copying a value from a shorter-duration row (e.g. 900 s) into a
  longer-duration row (e.g. 3600 s).
- Estimating / extrapolating any field.
- Running a row without the canonical env (e.g. row 5 without
  `STAKING_UNSEEDED=1` but claiming it's the unseeded variant).
- Re-using an artifact directory from a previous run.
- Writing the final table before the ledger is complete.
- Including the legacy persistent AFL binary
  (`stateful_monolith_afl.exe`) as a canonical row — it was
  superseded by fork-exec; only the fork-exec binary is in the
  matrix.

If any of these would be necessary to "finish" the task, the
correct action is to stop and report the blocker, not to fudge.

## 10. Related policies

- `policy/CONFORMANCE_POLICY.md §"Dual-axis coverage"` — why we always
  report both domain-space (`coverage_probe.ml`) and source-code
  (`bisect_ppx`) axes.
- `policy/DIVERGENCE_POLICY.md §Atomicity` — benchmark write-up commits as
  three atomic units: (i) prior-artifact wipe, (ii) AFL stability
  mitigation, (iii) matrix + analysis + writeup.
- `AGENT_PREAMBLE.md` — formal-agent workflow.
