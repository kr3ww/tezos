"""Dagger module for Octez CI release pipelines.

Implements the consolidation pattern: one parameterized module handles
major, minor, RC, beta, and patch release types via the tag parameter alone.
Maps to: ci/lib_tezos_ci_jobs/release_tag.ml
Phase: 2d
"""

from .main import Release as Release
