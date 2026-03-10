#!/bin/sh

# Warm build cache: symlink the pre-compiled _build/ from the build-proto
# image into the CI workspace so that dune can do incremental builds.
#
# Called from the before_script of build jobs that use the build-proto image.
# Dune writes new artifacts through the symlink into the container's overlay
# writable layer while reusing unchanged proto .cmx/.cmi files.
#
# Also sets up an EXIT trap that reports how many proto .cmx files were
# recompiled vs reused from the warm cache.

WARM_BUILD_DIR="/home/tezos/tezos/_build"

# Symlink _build/ — instant, avoids cross-device hard-link issues.
# Fall back to cp -a if symlink fails for any reason.
if [ -d "$WARM_BUILD_DIR" ]; then
  ln -s "$WARM_BUILD_DIR" _build || {
    echo "warm_build_cache: ln -s failed, trying cp -a"
    cp -a "$WARM_BUILD_DIR" .
  } || echo "warm_build_cache: FAILED"
else
  echo "warm_build_cache: $WARM_BUILD_DIR not found, skipping"
fi

# Drop a timestamp marker before the build. After the build, a trap
# reports which proto .cmx files were recompiled (newer than the marker)
# vs reused from the warm cache (older).
touch /tmp/.warm_cache_marker

# shellcheck disable=SC2154
trap '
  if [ -f /tmp/.warm_cache_marker ]; then
    echo "=== warm_build_cache report ==="
    recompiled=$(find _build/default/src/proto_* -name "*.cmx" -newer /tmp/.warm_cache_marker 2>/dev/null | wc -l)
    reused=$(find _build/default/src/proto_* -name "*.cmx" ! -newer /tmp/.warm_cache_marker 2>/dev/null | wc -l)
    echo "Proto .cmx recompiled: $recompiled"
    echo "Proto .cmx reused from cache: $reused"
  fi
' EXIT
