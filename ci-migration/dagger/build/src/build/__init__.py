"""Octez CI Build Module — Dagger implementation of build jobs.

Ports the build jobs from ci/lib_tezos_ci_jobs/code_verification.ml:
  1. ocaml_build  — dune build @install (all OCaml targets)
  2. rust_build   — cargo build --release (kernel SDK + etherlink)
  3. static_build — static OCaml binaries via musl

Phase 2a: Validates against synthetic staging codebase.
"""

from .main import Build as Build
