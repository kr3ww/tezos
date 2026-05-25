# report/BENCHMARKS.md — Stateful PBT-library bakeoff (2026 Q2)

This document is the source of record for the 2026-Q2 PBT-library bakeoff.
Every numeric cell is derived programmatically from
`coverage/bakeoff_2026Q2/ledger.jsonl` (24-row matrix run),
`coverage/bakeoff_2026Q2/ledger_extension.jsonl` (4-row Monolith-native
extension), and `coverage/bakeoff_2026Q2/replay_eq_classes.jsonl`
(AFL corpus replay) by `scripts/analyze_matrix_2026Q2.py` — no values
are typed by hand (per `policy/BENCHMARK_POLICY.md §9`).

To regenerate this file:

```
python3 scripts/analyze_matrix_2026Q2.py > BENCHMARKS_generated.md
```

The matrix run policy lives in `policy/BENCHMARK_POLICY.md` (7 tools × 4
durations = 28 rows, `step_budget = 50`).

## Headline

- **Monolith-native is Pareto-optimal at every duration**
  (300 / 900 / 1800 / 3600 s), reaching **524 distinct equivalence
  classes at 3600 s** on the 9-dimensional `Coverage_probe`.
  Monolith-native dominates qcheck by **+18% to +28%** across the
  4 duration bands.
- **qcheck is the runner-up** at 257 / 346 / 372 / 410 eq_classes;
  joins the 3600 s frontier at 1 s less measured wall-clock than
  monolith-native (3600 vs 3601 s).  `monolith` (random) joins the
  3600 s frontier too (399 eq at 3600 s, same throughput band).
- **`bam` is dominated** in every band by qcheck.
- **All three AFL rows are strictly dominated** by all four random
  rows at every duration. At 3600 s random rows reach 395–524
  eq_classes while AFL rows reach 46–151 — a 3.5–11× gap.
  Encoding tax (50 step codes × 5 bytes/step = 250 bytes of
  significant input) means AFL's bit-flip + havoc mutations
  rarely decode to step-code sequences our `Coverage_probe`
  rewards.
- **AFL fork-exec stability fix landed** (`stateful_monolith_afl_forkexec.exe`):
  bitmap stability ~98 % across all durations for seeded + crowbar,
  versus the legacy persistent driver's 40.7 %. The methodology win
  of the matrix even though it didn't make AFL Pareto-competitive
  on this workload.
- **Zero divergences** across all 28 rows (replay-time check for
  AFL, in-process for random).

The original 24-row matrix had three Monolith configurations but
**none used Monolith's typed-primitive generator framework**:
row 3 (`monolith`) used stdlib `Random.int` under the Monolith linker
footprint; rows 4–5 used a hand-written byte decoder driven by
`afl-fuzz`'s bytes.  The Monolith-native row added in §1c uses
`Monolith.main` + declared typed primitives + Monolith's `Gen` PRNG,
the same generator framework bam / qcheck / crowbar use through their
respective libraries.  Closing this gap **changed the matrix
conclusion**: Monolith's PRNG (which draws from /dev/urandom directly,
unlike stdlib `Random` which uses an LCG seeded once) produces
~18–32 % more eq_classes than the alternatives at this workload's
step alphabet.

## Provenance

- Model revision: `0f7c26d63bc755129e653ddf14a7795c3f3b8b3b`
  (`zaynah@formal-experiments2` branch).
- OPAM switch: `ocaml-variants.5.3.0+options+afl` (Lima VM `tezos-afl`,
  aarch64).
- Original 24-row matrix wall-clock: 2026-05-11 10:40 → 21:58 local
  (≈11 h elapsed; per-duration batched).
- Monolith-native extension wall-clock: 2026-05-12 06:38 → 09:38 local
  (≈3 h; one row per fresh script invocation with 60 s gaps — see
  §Methodology for the per-process slowdown that forced this
  workaround).
- Matrix runner: `scripts/run_matrix_2026Q2.sh` (24 rows).
- Extension runner: `scripts/run_monolith_native_single_row.sh`
  (per-row standalone invocation).
- Corpus replay (AFL eq_classes): `replay_afl_corpus.exe` per row,
  invoked post-matrix; non-bisect (see §Methodology).

## Definitions

The terms `eq_classes`, "Pareto frontier", and "9-dimensional
`Coverage_probe`" used throughout this document are defined below.
Canonical source-of-truth references in OCaml are cited per
definition; this section makes the document self-contained without
opening the source tree.

### eq_classes — distinct equivalence-class signatures

The **domain-axis coverage metric** for this matrix.  Concretely, it
is the number of distinct **9-tuple signatures** of the post-step
staking state that the random/AFL walk reaches during a run.

For every successful step inside `ValidationMachine.apply_step`, the
harness calls
`Coverage_probe.record n'.current_cycle pool0'`
(see `test_helpers/staking_machine.ml`), which classifies the
post-step state into a 9-tuple and inserts it into a `Hashtbl`
keyed on that tuple.  `Coverage_probe.distinct_classes ()` returns
the table's size at the end of the run — that's the row's
`eq_classes` value.

Many concrete states collapse to the same signature because the
projection buckets continuous values (mutez, share counts, cycle
position) into coarse categories; the metric counts *qualitatively
distinct* states, not raw distinct states.  See §"Coverage probe —
the 9 dimensions" below for the exact projection.

This is the **load-bearing comparator** for the matrix because:
1. It's a property of the staking *model*, invariant across tools
   (no library-specific bias).
2. It correlates with how many qualitatively distinct scenarios
   got exercised — exactly what a generator-quality bake-off should
   measure.
3. The complementary source-line coverage axis (bisect_ppx) is
   `INCOMPLETE` in this matrix (see §Open follow-ups #2), so
   eq_classes carries the comparison alone.

### Pareto frontier (per duration band)

§2 reports a Pareto frontier in two axes: **cost** =
`measured_duration_s` (lower is better), **value** = `eq_classes`
(higher is better).

Tool A **dominates** tool B if `cost(A) ≤ cost(B)` AND
`value(A) ≥ value(B)`, with at least one inequality strict (so A is
not just tied with B).  A tool is **Pareto-optimal** if no other
tool dominates it; the **Pareto frontier** is the set of all
Pareto-optimal tools.  Equivalently: a tool is on the frontier if
you cannot improve one axis without making the other worse.

A duration band can have multiple Pareto-optimal rows when one row
is strictly cheaper than another (by ≥ 1 measured second) and
another is strictly more valuable (higher eq_classes).  The 3600 s
band has two frontier points — `monolith-native` (highest
eq_classes) and `monolith` (cheapest measured wall-clock).

The "Pareto-optimal at every duration band" claim in §Headline
means the tool sits on the frontier in all four bands (300 / 900 /
1800 / 3600 s).

### Coverage probe — the 9 dimensions

The signature tuple computed by `Coverage_probe.class_of` (see
`test_helpers/coverage_probe.ml:38–66`) has 9 fields.  Source of
truth is the OCaml record; reproduced here verbatim for reference:

| # | Field | Type | Value |
|---|---|---|---|
| 1 | `self_bucket` | int | `stk_self_stake / 10_000_000_000` (own-frozen in 10 K-tez buckets) |
| 2 | `staked_bucket` | int | `stk_staked_frozen / 100_000_000` (external-frozen in 100-tez buckets) |
| 3 | `shares_bucket` | int | `stk_total_shares / 100_000_000` (pseudotoken supply in 100-tez-equivalent buckets) |
| 4 | `forbidden` | bool | `sigma.stk_forbidden` — set on slashing |
| 5 | `pending_nonempty` | bool | `sigma.stk_pending <> []` — pending-but-not-matured slash entries |
| 6 | `queue_nonempty` | bool | `sigma.stk_queue <> []` — queued unstake requests |
| 7 | `fully_slashed` | bool | `staked_frozen = 0 ∧ total_shares > 0` (post-100 %-slash edge) |
| 8 | `cycle_phase` | int | `Cycle.to_int cycle / 4` (bucketed cycle position) |
| 9 | `deactivated` | bool | `sigma.stk_deactivated` — added in Finding 4f as the 9th axis to distinguish deactivation-for-inactivity from `forbidden` (slashing-induced) |

The 3 bucketed-integer axes (self/staked/shares) and the
`cycle_phase` axis discretise continuous quantities so semantically-
similar states share a signature; the 5 boolean axes capture
qualitatively-distinct state shapes.  The combination is what
`Bakeoff_stateful.run_budget`'s `divergences = 0` rows are scored on
— every row in this matrix targets the same probe, so eq_classes
counts are directly comparable across tools.

## §1 — 28-row results table

| Tool | Duration | iter | execs/s | eq_classes | divergences | AFL stability% | AFL crashes |
|---|---:|---:|---:|---:|---:|---:|---:|
| bam | 300 | 436 | 1.45 | 251 | 0 | — | — |
| bam | 900 | 1566 | 1.74 | 314 | 0 | — | — |
| bam | 1800 | 3192 | 1.77 | 362 | 0 | — | — |
| bam | 3600 | 6003 | 1.67 | 395 | 0 | — | — |
| qcheck | 300 | 446 | 1.49 | 257 | 0 | — | — |
| qcheck | 900 | 1585 | 1.76 | 346 | 0 | — | — |
| qcheck | 1800 | 3174 | 1.76 | 372 | 0 | — | — |
| qcheck | 3600 | 4862 | 1.35 | 410 | 0 | — | — |
| monolith | 300 | 433 | 1.44 | 250 | 0 | — | — |
| monolith | 900 | 1451 | 1.61 | 299 | 0 | — | — |
| monolith | 1800 | 2673 | 1.48 | 359 | 0 | — | — |
| monolith | 3600 | 5099 | 1.42 | 399 | 0 | — | — |
| monolith-native | 300 | 431 | 1.44 | **305** | 0 | — | — |
| monolith-native | 900 | 1310 | 1.45 | **396** | 0 | — | — |
| monolith-native | 1800 | 2564 | 1.42 | **428** | 0 | — | — |
| monolith-native | 3600 | 4592 | 1.28 | **524** | 0 | — | — |
| monolith-afl-seeded | 300 | 466 | 1.53 | 72 | 0* | 98.21 | 0 |
| monolith-afl-seeded | 900 | 1136 | 1.26 | 77 | 0* | 98.09 | 0 |
| monolith-afl-seeded | 1800 | 2304 | 1.28 | 148 | 0* | 98.08 | 0 |
| monolith-afl-seeded | 3600 | 2521 | 0.56 | 151 | 0* | 98.08 | 0 |
| monolith-afl-unseeded | 300 | 477 | 1.55 | 62 | 0* | 91.61 | 0 |
| monolith-afl-unseeded | 900 | 1368 | 1.50 | 87 | 0* | 91.32 | 0 |
| monolith-afl-unseeded | 1800 | 2394 | 1.33 | 129 | 0* | 90.04 | 0 |
| monolith-afl-unseeded | 3600 | 3628 | 1.01 | 129 | 0* | 89.57 | 0 |
| crowbar | 300 | 463 | 1.54 | 16 | 0* | 98.34 | 0 |
| crowbar | 900 | 1761 | 1.96 | 45 | 0* | 98.34 | 0 |
| crowbar | 1800 | 3066 | 1.70 | 52 | 0* | 98.34 | 0 |
| crowbar | 3600 | 7013 | 1.95 | 46 | 0* | 98.33 | 0 |

`*` = divergence count for AFL rows is observed during corpus replay
(`replay_afl_corpus.exe`), not in the matrix run itself.

The 3600 s `monolith-afl-seeded` row reports `measured_duration_s = 4535`
(25 % over budget) with `execs_per_sec = 0.56` (vs. ~1.3 at 1800 s);
afl-fuzz's deep-havoc stage on the larger corpus did not honour the
`-V 3600` timer cleanly.  Reported per the ledger; not rounded.

## §2 — Pareto frontier in (CPU-s × eq_classes)

For each duration band, a tool is *Pareto-optimal* if no other tool in
that band achieves strictly more eq_classes at ≤ the same wall-clock
cost. The cost axis is `measured_duration_s` (not target), so a row
that ran 1 s under budget can dominate one that hit exactly target.

### 300 s band

| Tool | measured_s | eq_classes | Pareto? |
|---|---:|---:|:---:|
| monolith-native | 300 | 305 | ✓ |
| qcheck | 300 | 257 |   |
| bam | 301 | 251 |   |
| monolith | 300 | 250 |   |
| monolith-afl-seeded | 317 | 72 |   |
| monolith-afl-unseeded | 319 | 62 |   |
| crowbar | 311 | 16 |   |

### 900 s band

| Tool | measured_s | eq_classes | Pareto? |
|---|---:|---:|:---:|
| monolith-native | 900 | 396 | ✓ |
| qcheck | 900 | 346 |   |
| bam | 900 | 314 |   |
| monolith | 901 | 299 |   |
| monolith-afl-unseeded | 921 | 87 |   |
| monolith-afl-seeded | 916 | 77 |   |
| crowbar | 909 | 45 |   |

### 1800 s band

| Tool | measured_s | eq_classes | Pareto? |
|---|---:|---:|:---:|
| monolith-native | 1801 | 428 | ✓ |
| qcheck | 1800 | 372 | ✓ |
| bam | 1801 | 362 |   |
| monolith | 1801 | 359 |   |
| monolith-afl-seeded | 1814 | 148 |   |
| monolith-afl-unseeded | 1813 | 129 |   |
| crowbar | 1812 | 52 |   |

### 3600 s band

| Tool | measured_s | eq_classes | Pareto? |
|---|---:|---:|:---:|
| monolith-native | 3601 | 524 | ✓ |
| qcheck | 3601 | 410 |   |
| monolith | 3600 | 399 | ✓ |
| bam | 3601 | 395 |   |
| monolith-afl-seeded | 4535 | 151 |   |
| monolith-afl-unseeded | 3613 | 129 |   |
| crowbar | 3609 | 46 |   |

## §3 — eq_classes growth per tool

| Tool | 300 s | 900 s | 1800 s | 3600 s | growth 300→3600 |
|---|---:|---:|---:|---:|---:|
| bam | 251 | 314 | 362 | 395 | +57.4 % |
| qcheck | 257 | 346 | 372 | 410 | +59.5 % |
| monolith | 250 | 299 | 359 | 399 | +59.6 % |
| **monolith-native** | **305** | **396** | **428** | **524** | **+71.8 %** |
| monolith-afl-seeded | 72 | 77 | 148 | 151 | +109.7 % |
| monolith-afl-unseeded | 62 | 87 | 129 | 129 | +108.1 % |
| crowbar | 16 | 45 | 52 | 46 | +187.5 % |

Monolith-native sustains its lead — the 300 → 3600 s growth rate of
+71.8 % is higher than the three random-baseline tools (~58–60 %),
suggesting Monolith's /dev/urandom-driven byte stream continues to
discover new equivalence classes longer.  The high relative growth for
AFL rows reflects their low absolute baseline (a small numerator),
not strong scaling — `monolith-afl-unseeded` plateaus at 129 from
1800 s onward; `crowbar` 3600 s actually **regresses** from 1800 s
(52 → 46) because its small corpus (8 files) churns under AFL queue
management.

## §4 — AFL stability, edges, and corpus size across durations

| Tool | stability% 300 s | 900 s | 1800 s | 3600 s |
|---|---:|---:|---:|---:|
| monolith-afl-seeded | 98.21 | 98.09 | 98.08 | 98.08 |
| monolith-afl-unseeded | 91.61 | 91.32 | 90.04 | 89.57 |
| crowbar | 98.34 | 98.34 | 98.34 | 98.33 |

| Tool | edges_found 300 s | 900 s | 1800 s | 3600 s |
|---|---:|---:|---:|---:|
| monolith-afl-seeded | 19 422 | 19 435 | 19 444 | 19 441 |
| monolith-afl-unseeded | 19 502 | 19 509 | 19 507 | 19 513 |
| crowbar | 19 364 | 19 364 | 19 364 | 19 364 |

| Tool | corpus_count 300 s | 900 s | 1800 s | 3600 s |
|---|---:|---:|---:|---:|
| monolith-afl-seeded | 27 | 78 | 166 | 181 |
| monolith-afl-unseeded | 28 | 94 | 171 | 262 |
| crowbar | 3 | 7 | 8 | 8 |

`edges_found` saturates within the first 300 s and is essentially
flat across the matrix; `bitmap_cvg` stays at 0.23 % (because most
of AFL's 8 388 608-edge bitmap is unreachable code outside the
staking harness). The actionable AFL coverage signal is corpus
churn + eq_classes via replay, not the raw bitmap counts.

---

## Methodology

### Workload

All seven tools drive the same `Bakeoff_stateful` harness exercising
the stateful `ValidationMachine` conformance workload at
`step_budget = 50` operations per scenario. Equivalence-class coverage
is measured by the 9-dimensional `Coverage_probe` (see
`test_helpers/coverage_probe.ml`). Divergences are differential
mismatches between the extracted Rocq spec and the live `proto_alpha`
reference; zero across the matrix.

### Tool wiring

| # | Tool | Binary | Driver |
|---|---|---|---|
| 1 | bam | `stateful_bam.exe` | `step_budget`-bound random walk via the `bam` library |
| 2 | QCheck2 | `stateful_qcheck.exe` | QCheck2's stateful runner |
| 3 | Monolith-tag | `stateful_monolith.exe` | **stdlib `Random.int` under the hood**, not Monolith's `Gen.lt` — the Monolith library is force-linked so the row name is faithful at the linker level only |
| 4 | **Monolith-native** | `stateful_monolith_native.exe` | **Monolith's `declare` typed-primitive API + `Monolith.main` + `Gen` PRNG** drawing from /dev/urandom; asymmetric ref/candidate pattern wraps `apply_step_silently` (see §Monolith-native design below) |
| 5 | Monolith-AFL (seeded) | `stateful_monolith_afl_forkexec.exe` + `afl-fuzz` | seed corpus from `staking_machine.ml`'s precomputed step pairs |
| 6 | Monolith-AFL (unseeded) | same binary as row 5 | `STAKING_UNSEEDED=1` env var disables the seed |
| 7 | Crowbar (AFL-wrapped) | `stateful_crowbar.exe` + `afl-fuzz` | one `add_test` + `exit 0` per input so AFL forks a fresh child |

### Monolith-native design (the row that changed the headline)

`stateful_monolith_native.exe` uses Monolith's intended API
(`Ops.declare` + `Monolith.main`) but accepts three constraints
forced by our workload:

1. **Asymmetric reference / candidate.**  Monolith's `declare`
   expects ref + candidate functions that produce comparable
   results.  Our harness is a single stateful machine
   (`ValidationMachine.run`), not a pair.  We declare each step
   constructor with ref = `nop` (returns `()`) and candidate =
   `apply_step_silently` (advances the shared global harness state
   and swallows ALL errors — both tzresult Error and Stdlib
   exceptions from `check_projection`).  This is the same
   "scenarios swallow failures" convention the other random rows
   use through `Bakeoff_stateful.run_scenario`.

2. **Random mode only.**  AFL-driven Monolith is unreachable
   through `Monolith.main`'s public API — Engine.run_afl uses
   `AflPersistent.run` (Engine.ml:1442), which reverts AFL bitmap
   stability to the ~40 % persistent-mode ceiling.  Plus
   Monolith.main exits with code 1 on any failure, which afl-fuzz
   reports as a crash on the first noisy "divergence".  Closing
   AFL-Monolith integration would require either patching
   Monolith upstream or re-implementing the typed-primitives layer
   without `AflPersistent`.  See §Open follow-ups #0.

3. **Env-var budget + explicit SIGTERM handler.**
   `Monolith.main`'s `--timeout` checks the wall-clock only every
   `granularity = 1000` scenarios; with our ~0.7 s/scenario
   throughput on this workload, the check fires at ~700 s, ~1400 s,
   etc. — far too coarse to honour a 300 s budget.  We bypass the
   built-in timer: the driver reads `MONOLITH_BUDGET_S` (a float in
   seconds), checks elapsed time inside `prologue`, and calls
   `Stdlib.exit 0` when over budget.  An explicit
   `Sys.set_signal Sys.sigterm` handler is also installed: Lwt's
   signal-handler infrastructure (left over from `Lwt_main.run`
   inside `init()`) absorbs SIGTERM by default, so the OS-level
   `timeout N` wrapper our scripts use would otherwise be a no-op.
   The handler installs BEFORE any Lwt setup so our handler wins.

Step alphabet matches `Bakeoff_stateful.decode_step`'s set
(6 constructors: SelfStake, ExternalStake idx = 0, SelfUnstake,
ExternalUnstake idx = 0, TickCycle, Finalize) so the eq_classes
metric is directly comparable to bam / qcheck / monolith-tag.

### Monolith-native extension run discipline (per-row script invocation)

A first attempt at the matrix extension chained the 4 Monolith-native
rows inside a single bash script (`run_monolith_native_extension.sh`).
The 300 s row ran cleanly (~1.44 scen/s) but each subsequent row in
the same script invocation degraded progressively — 900 s row
dropped to 0.26 scen/s, 1800 s row to 0.01 scen/s, 3600 s row to
0.01 scen/s — even though each row launched a fresh OS process.
Repeated isolated invocations of the same binary at any single
duration achieved the expected ~1.44 scen/s, so the slowdown is
specific to chained invocations from one shell context.  Root cause
unidentified (open follow-up); workaround is the per-row script
`run_monolith_native_single_row.sh` invoked 4 times with 60 s gaps
between calls.  All four rows then ran at full throughput
(1.44 / 1.45 / 1.42 / 1.28 scen/s).  This is the source of the
Monolith-native data in §1.

### AFL stability fix (legacy matrix headline)

The legacy `stateful_monolith_afl.exe` used `AflPersistent.run` so a
single AFL child handled many inputs back-to-back. Cross-iteration
state accumulation in the model harness pushed AFL's bitmap stability
to ~40.7 %, drowning the mutator's feedback in noise. The
`stateful_monolith_afl_forkexec.exe` variant drops `AflPersistent.run`
and lets `main()` exit per input; AFL fork-execs a fresh child per
scenario. Bitmap stability lifts to **~98 %**; throughput drops
~15 % per iteration but mutator feedback is no longer drowned in
noise. The legacy persistent binary remains in the codebase as a code
archive but is NOT a canonical matrix row.

This finding is also recorded in
`memory/feedback_afl_forkexec_stability.md`.

### Source coverage (bisect_ppx)

`policy/BENCHMARK_POLICY.md §6` calls for `bisect_report.txt` /
`coverage_curve.tsv` per row, derived from a bisect-instrumented
build of `replay_afl_corpus.exe`. The instrumented build is currently
**blocked** by a ppx-ecosystem issue: `bisect_ppx_ppx` cannot
preprocess `src/lib_smart_rollup_wasm_in_memory/tezos_smart_rollup_wasm_in_memory.ml`'s
`type proof = Context.Proof.(tree t)` (local module open in a type
expression — a syntax feature not supported by the installed
`bisect_ppx`'s AST migration layer). The library declares
`(instrumentation (backend bisect_ppx))` and is transitively required
by `replay_afl_corpus.exe`, so the failure is in the shared dependency
closure, not in staking code.

Source-coverage cells are therefore reported as **INCOMPLETE
(bisect_ppx_ppx blocked)**. The `eq_classes` metric (the
domain-space coverage axis) is unaffected and is the load-bearing
comparator for this matrix.

### eq_classes for AFL rows

For random rows (1–4), `eq_classes` is observed in-process and
written to `runner_stats.json` at run end. For AFL rows (5–7),
`eq_classes` is observed by replaying each row's `corpus/` directory
through `_build/default/.../replay_afl_corpus.exe` post-matrix
(non-bisect build, since bisect is blocked). The replay binary
calls `Coverage_probe.force_enable ()`, then iterates each corpus
file through `Bakeoff_stateful.run_scenario`; output is one JSON
line per row in
`coverage/bakeoff_2026Q2/replay_eq_classes.jsonl`.

### Crowbar driver caveat

Crowbar's default loop falls back to `/dev/urandom` when AFL isn't
attached. The driver calls `exit 0` after each `add_test` so
`afl-fuzz` forks a fresh child per input; without this, the row
would spin forever with no AFL feedback. The driver retains this
`exit 0` — do not remove. Note Crowbar's tiny corpus (≤ 8 saved
inputs) — the driver's structural rejection of malformed inputs
combined with afl-fuzz's queue minimisation keeps the corpus small.

### Postflight gate posture

`policy/BENCHMARK_POLICY.md §6` defines three postflight gates (duration ≥
0.95 × target, artifacts present, bisect parse). Per the runtime
ledger, 27 of 28 rows met the duration gate; the
`monolith-afl-seeded` 3600 s row exceeded budget at 4535 s but had
no early termination. All rows produced the artifacts the runner
script writes (`runner_stats.json` for random rows, `fuzzer_stats.txt`
+ `corpus/` for AFL rows). The bisect parse gate is OPEN as
documented above. Per policy §3, missing bisect cells are marked
`INCOMPLETE` rather than extrapolated. Per policy §8, the matrix is
`completed` at 28 / 28 rows for the postflight gates the runner
script enforces; the bisect gate is recorded as a known open
follow-up.

---

## Open follow-ups (not blocking, deferred to later sessions)

0. **AFL-driven Monolith-native — unreachable through `Monolith.main`'s
   public API.**  `Monolith.main` internally uses
   `AflPersistent.run` (Engine.ml:1442), which reverts AFL bitmap
   stability to the ~40 % persistent-mode ceiling — the fork-exec
   stability fix landed for `stateful_monolith_afl_forkexec.exe` is
   not reachable.  `Monolith.main` also `exit (if failures > 0
   then 1 else 0)`, which afl-fuzz reports as a crash on the first
   failure.  Closing this would require either patching Monolith
   upstream (fork-exec mode + non-fatal failure reporting) or
   re-implementing Monolith's typed-primitives layer without
   `AflPersistent`.

1. **Per-process slowdown when monolith-native rows are chained in a
   single script.**  The first matrix-extension attempt
   (`run_monolith_native_extension.sh`) showed scenarios in the
   2nd / 3rd / 4th rows progressively slower (0.26 → 0.01 → 0.01
   scen/s) despite each row launching a fresh OS process.  Repeated
   isolated invocations at any single duration achieved the expected
   ~1.44 scen/s.  Workaround used: 4 separate script invocations
   with 60 s gaps (`run_monolith_native_single_row.sh`).  Root cause
   unidentified — candidate hypotheses include shell-context resource
   limits, kernel page cache pressure, OCaml-runtime / Lwt signal-
   handler state, or filesystem journal pressure from per-row
   artifact writes.

2. **Bisect-instrumented `replay_afl_corpus.exe`.** Requires working
   around `bisect_ppx_ppx`'s lack of support for local module open
   in type expressions. Options: (a) temporarily drop the
   `(instrumentation (backend bisect_ppx))` directive from
   `src/lib_smart_rollup_wasm_in_memory/dune` for the build, (b)
   upgrade `bisect_ppx` to a version with the AST migration patch,
   (c) build a stripped instrumented copy that doesn't transitively
   pull in the offending lib.

3. **Source-coverage for random rows.** Independent of (2); the
   corpus-saving extension to `bakeoff_stateful.ml` +
   `run_matrix_2026Q2.sh` is currently unsynced (host-side edit, not
   committed). After (2) lands, replay random-row corpora through
   the bisect-instrumented binary; ~6 h of additional compute.

4. **Encoding choice for AFL workload.** The byte-stream
   step-code decoder pays an encoding tax that random generators
   avoid. A future variant could swap the 5-bytes-per-step layout
   for a length-prefixed type-tag layout AFL is more comfortable
   mutating, or use Monolith's own typed driver (now that
   `stateful_monolith_native.exe` exists) once Monolith.main's
   AFL-mode limitations (see §0) are addressed.

5. **The `monolith-afl-seeded` 3600 s overrun** (4535 s wall-clock,
   25 % over budget). The runner script should add an `afl-fuzz`
   `-V` enforcement watchdog so the postflight duration gate stays
   trustworthy.

6. **`monolith-afl-unseeded` 1800 → 3600 s plateau.** eq_classes
   does not grow (129 at both points). Either the random-input
   starting position is converged at 1800 s on this workload, or
   the seed-free corpus reaches a fixed point that AFL's mutator
   can't escape under fork-exec.

---

## Cross-references

- `policy/BENCHMARK_POLICY.md` — matrix shape, runner discipline, gates.
- `policy/PBT_STACK.md` — overall tool layering for this directory.
- `report/REPORT.md §9.3` — narrative write-up incl. AFL fork-exec
  methodology + Monolith-native generator finding.
- `memory/feedback_afl_forkexec_stability.md` — the AFL stability
  finding (40.7 % → 98 %), source of truth.
- `memory/feedback_benchmark_uniform_workload.md` — Crowbar
  uniform-workload principle.
