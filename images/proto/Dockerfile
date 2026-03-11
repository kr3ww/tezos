# Frozen protocol pre-compilation image (warm _build/ cache)
#
# This image builds upon the 'build' CI image and compiles only the frozen
# protocol lib_protocol/ targets, then keeps only the _build/ directory. When build.Dockerfile
# COPYs fresh source on top, dune finds the existing _build/ and does an
# incremental build: unchanged object files are reused while changed ones
# are recompiled. This saves ~7-8 minutes by avoiding recompilation of
# the 28 frozen protocols (~1.9M lines of OCaml).
#
# Image chain: runtime -> monitoring -> prebuild -> build -> build-proto (this)
#                                                                 |
#                                                         build.Dockerfile
#
# IMPORTANT: the build workspace (/builds/tezos/tezos/) MUST match the
# GitLab CI runner workspace so that dune's internal metadata (which stores
# absolute paths) produces cache hits when _build/ is reused in CI jobs.
# The compiled _build/ is then stored at /home/tezos/tezos/_build in the
# final image — a location that is NOT overwritten by the CI git clone.

ARG BUILD_IMAGE

# --- Builder stage: compile frozen protocols, keep only _build/ ---
# hadolint ignore=DL3006
FROM ${BUILD_IMAGE} AS builder

USER tezos

# Build at /builds/tezos/tezos/ to match the GitLab CI workspace path.
# Dune records absolute paths in _build/.db and _build/.digest-db;
# a mismatch causes 0 cache hits and full recompilation.
WORKDIR /builds/tezos

# Copy the full source tree at the CI workspace path.
RUN mkdir -p tezos/scripts/ci tezos/script-inputs tezos/parameters
COPY --chown=tezos:nogroup Makefile tezos/
COPY --chown=tezos:nogroup dune tezos/
COPY --chown=tezos:nogroup dune-project tezos/
COPY --chown=tezos:nogroup dune-workspace tezos/
COPY --chown=tezos:nogroup script-inputs/active_protocol_versions tezos/script-inputs/
COPY --chown=tezos:nogroup script-inputs/active_protocol_versions_without_number tezos/script-inputs/
COPY --chown=tezos:nogroup script-inputs/released-executables tezos/script-inputs/
COPY --chown=tezos:nogroup script-inputs/experimental-executables tezos/script-inputs/
COPY --chown=tezos:nogroup script-inputs/dev-executables tezos/script-inputs/
COPY --chown=tezos:nogroup scripts/version.sh tezos/scripts/
COPY --chown=tezos:nogroup scripts/custom-flags.sh tezos/scripts/
COPY --chown=tezos:nogroup scripts/ci/dune.sh tezos/scripts/ci/
COPY --chown=tezos:nogroup src/ tezos/src/
COPY --chown=tezos:nogroup sdk/rust tezos/sdk/rust
COPY --chown=tezos:nogroup irmin/ tezos/irmin/
COPY --chown=tezos:nogroup brassaia/ tezos/brassaia/
COPY --chown=tezos:nogroup data-encoding/ tezos/data-encoding/
COPY --chown=tezos:nogroup etherlink/ tezos/etherlink/
COPY --chown=tezos:nogroup tezt/ tezos/tezt/
COPY --chown=tezos:nogroup opam/ tezos/opam/
COPY --chown=tezos:nogroup vendors/ tezos/vendors/
COPY --chown=tezos:nogroup rust-toolchain tezos/
COPY --chown=tezos:nogroup websocket/ tezos/websocket/
COPY --chown=tezos:nogroup lwt_domain/ tezos/lwt_domain/
COPY --chown=tezos:nogroup resto/ tezos/resto/
COPY --chown=tezos:nogroup prometheus/ tezos/prometheus/
COPY --chown=tezos:nogroup efunc-core/ tezos/efunc-core/
COPY --chown=tezos:nogroup teztale/ tezos/teztale/
COPY --chown=tezos:nogroup contrib/ tezos/contrib/
COPY --chown=tezos:nogroup images/scripts/strip_build_cache.sh tezos/images/scripts/

# Build blst without ADX for old CPU compatibility (same as build CI image)
ENV BLST_PORTABLE=yes

# Build only frozen protocol lib_protocol/ targets (not the full release).
# This compiles ~1.9M lines of frozen protocol OCaml plus their transitive
# dependencies. After building, strip_build_cache.sh removes everything
# except proto_*/lib_protocol/ native artifacts from _build/ — transitive
# deps will be rebuilt by CI jobs anyway, and dune's content-based hashing
# ensures proto artifacts remain valid cache hits as long as the frozen
# source hasn't changed.
# hadolint ignore=DL3059
RUN cd tezos \
    && opam exec -- dune build --profile=release \
    src/proto_0*/lib_protocol/ \
    src/proto_genesis/lib_protocol/ \
    src/proto_demo_counter/lib_protocol/ \
    src/proto_demo_noops/lib_protocol/ \
    && ./images/scripts/strip_build_cache.sh _build

# --- Final stage: clean image with only _build/ on top of build image ---
# hadolint ignore=DL3006
FROM ${BUILD_IMAGE}

LABEL org.opencontainers.image.title="build-proto"

USER tezos
WORKDIR /home/tezos

# Store _build/ at /home/tezos/tezos/_build — a location that is NOT
# overwritten when GitLab CI clones the repo into /builds/tezos/tezos/.
# The CI before_script symlinks this into the workspace.
COPY --from=builder --chown=tezos:nogroup /builds/tezos/tezos/_build tezos/_build
