"""Octez CI Test Module — Dagger implementation of test jobs.

Ports the test jobs from ci/lib_tezos_ci_jobs/tezt.ml and unit test targets:
  1. unit_tests     — dune runtest (all OCaml unit tests)
  2. tezt_shard     — Run a subset of Tezt tests (static sharding)
  3. tezt_all       — Run 4 Tezt shards in parallel
  4. tezt_dynamic   — Dynamic sharding with bin-packing

Phase 2c: Validates against synthetic staging codebase.
"""

from .main import Test as Test
