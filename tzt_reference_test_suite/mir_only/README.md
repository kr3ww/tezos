# MIR-only TZT tests

TZT tests in this directory are executed **only** by MIR's `tzt_runner`
(`etherlink/kernel_latest/mir`), not by the Octez L1 TZT runner.

Use it for regressions that exercise MIR-internal properties that have no L1
equivalent or whose deep runtime values L1 would reject with a large,
noisy error that does not belong in the shared `tezt/tests/expected/` snapshots.

Wiring:
- MIR runs these: the `mir_tzt` CI job globs both
  `tzt_reference_test_suite/*.tzt` and `tzt_reference_test_suite/mir_only/*.tzt`
  (see `etherlink/ci/etherlink_ci.ml`).
- L1 skips these: `Michelson_script.find_all_tzt_tests` blacklists `mir_only`
  (see `tezt/lib_tezos/michelson_script.ml`), so `tzt_regression.ml` does not
  run them.
