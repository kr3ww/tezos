"""Octez CI Images Module — full 5-layer Docker image hierarchy.

Builds and pushes the CI Docker image hierarchy to a container registry:
  1. runtime    — Alpine 3.20 + runtime libraries
  2. monitoring — runtime + curl/jq/python3 + Datadog CI stub
  3. prebuild   — monitoring + OCaml 5.3.0 + Rust 1.88.0 + dune
  4. build      — prebuild + BLST_PORTABLE + source validation
  5. test       — build + Python 3.12 + Node.js + shellcheck

Phase 2b: Validates full hierarchy with registry push, multi-arch,
and BuildKit layer caching. Eliminates DinD requirement.
"""

from .main import Images as Images
