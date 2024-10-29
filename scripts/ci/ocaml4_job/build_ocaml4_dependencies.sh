#!/bin/sh

# Build dependency images for debian based distributions

set -e

DOCKERFILE=${1:-debian-deps-build-ocaml4.Dockerfile}

. ./scripts/ci/ocaml4_job/scripts/version4.sh

docker build \
  --network host \
  -f "$DOCKERFILE" \
  --build-arg IMAGE="debian:bookworm" \
  .
