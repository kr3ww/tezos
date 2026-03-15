"""Octez CI Sanity Module — Dagger implementation of sanity.ml checks.

Ports the 9 sanity jobs from ci/lib_tezos_ci_jobs/sanity.ml to Dagger functions.
Each function maps to one OCaml job definition.

Phase 0.0: Validates against synthetic staging codebase
Phase 1:   Runs in shadow mode alongside OCaml-generated GitLab jobs
"""

from .main import Sanity as Sanity
