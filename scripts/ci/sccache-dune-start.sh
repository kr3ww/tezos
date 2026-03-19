#!/bin/sh

# Source this script to install, set up, and start sccache-dune.
# Usage: . ./scripts/ci/sccache-dune-start.sh
#
# Required environment variables:
#   SCCACHE_DUNE_VERSION       - Version to download (e.g., v1.1.0-beta.2)
#
# Backend configuration (one of):
#   Redis:
#     SCCACHE_DUNE_BACKEND=redis
#     SCCACHE_DUNE_REDIS_HOST  - Redis server hostname
#     SCCACHE_DUNE_REDIS_PORT  - Redis server port
#   GCS:
#     SCCACHE_DUNE_BUCKET      - GCS bucket name
#
# Optional:
#   SCCACHE_DUNE_PREFIX        - Object key prefix
#   SCCACHE_DUNE_CACHE_ARCHIVE - Set to "1" to enable archive caching
#   SCCACHE_DUNE_CACHE_SIZE    - Local cache size

set -eu

SCCACHE_DUNE_VERSION="${SCCACHE_DUNE_VERSION:?SCCACHE_DUNE_VERSION is required}"
SCCACHE_DUNE_PROJECT_ID="80134839"
PACKAGE_URL="https://gitlab.com/api/v4/projects/${SCCACHE_DUNE_PROJECT_ID}/packages/generic/sccache-dune/${SCCACHE_DUNE_VERSION}"
BIN_DIR="${HOME}/.local/bin"
mkdir -p "${BIN_DIR}"

echo "Installing sccache-dune ${SCCACHE_DUNE_VERSION}..."
curl -fsSL -o "${BIN_DIR}/sccache-dune" \
  "${PACKAGE_URL}/sccache-dune-x86_64-linux"
curl -fsSL -o "${BIN_DIR}/sccache-dune-wrapper" \
  "${PACKAGE_URL}/sccache-dune-wrapper-x86_64-linux"
chmod +x "${BIN_DIR}/sccache-dune" "${BIN_DIR}/sccache-dune-wrapper"
export PATH="${BIN_DIR}:${PATH}"

# Ensure XDG_RUNTIME_DIR is set (required for daemon socket)
if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
  XDG_RUNTIME_DIR=$(mktemp -d)
  export XDG_RUNTIME_DIR
fi

# Set up compiler wrapper and dune-workspace overlay
sccache-dune setup

# Export environment (sets PATH to use the compiler wrapper)
eval "$(sccache-dune env)"

# Start daemon in background
sccache-dune start &
SCCACHE_DUNE_PID=$!

echo "Waiting for sccache-dune daemon..."
for _i in $(seq 1 60); do
  if [ -S "$XDG_RUNTIME_DIR/sccache-dune.sock" ]; then
    echo "sccache-dune: daemon ready (PID $SCCACHE_DUNE_PID)"
    return 0 2>/dev/null || true
  fi
  sleep 0.1
done

echo "WARNING: sccache-dune daemon did not start within 6s, continuing without OCaml cache"
