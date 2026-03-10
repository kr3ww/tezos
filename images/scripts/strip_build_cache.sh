#!/bin/sh

# Strip _build/ to reduce image size while preserving dune incremental cache.
#
# Called from images/proto/Dockerfile after dune build completes.
#
# IMPORTANT: dune needs the full dependency chain intact to get cache hits.
# We must NOT remove transitive dependencies (data-encoding, lib_base,
# lib_protocol_compiler, etc.) from _build/default/ — doing so causes dune
# to invalidate the entire chain and rebuild everything from scratch.
#
# Safe to remove: build log, bytecode artifacts, test directories,
# source copies (.ml/.mli), dependency tracking files (.d/.all-deps),
# and metadata directories (_build/install/, _build/.sandbox/).
# Removing .ml/.mli saves ~2.3GB compressed; the ~1360 proto .cmx
# recompilations are baseline (protocol compiler/functor regeneration)
# and happen regardless of whether source copies are present.
#
# MUST keep: .cmx, .o, .cmi, .cmxa, .a, .cmxs (compiled native artifacts),
# .db, .digest-db (dune metadata), and the full _build/default/ dep tree.

set -eu

BUILD_DIR="${1:-_build}"
SRC_DIR="$BUILD_DIR/default/src"

echo "=== _build/ size BEFORE stripping ==="
du -sh "$BUILD_DIR/"

# 1. Remove the build log (can be 200MB+)
rm -f "$BUILD_DIR/log"

# 2. Remove metadata directories not needed for incremental builds
rm -rf "$BUILD_DIR/install/" "$BUILD_DIR/.sandbox/"

# 3. Inside each proto, remove non-lib_protocol dirs (lib_client, lib_delegate, etc.)
for proto_dir in "$SRC_DIR"/proto_*/; do
  find "$proto_dir" -mindepth 1 -maxdepth 1 -type d \
    ! -name 'lib_protocol' -exec rm -rf {} +
done

# 4. Remove test directories inside lib_protocol/
for proto_dir in "$SRC_DIR"/proto_*/lib_protocol/; do
  rm -rf "$proto_dir/test"
done

# 5. Remove bytecode artifacts everywhere (byte/ dirs, .cmo, .cma, .bc)
find "$BUILD_DIR/" -type d -name 'byte' -exec rm -rf {} + 2>/dev/null || true
find "$BUILD_DIR/" -type f \( -name '*.cmo' -o -name '*.cma' -o -name '*.bc' \) -delete

# 6. Remove source copies from _build/default/ — saves ~2.3GB compressed.
# Dune's incremental cache uses .db/.digest-db metadata, not source files.
find "$BUILD_DIR/default/" -type f \( -name '*.ml' -o -name '*.mli' \) -delete

# 7. Remove dependency tracking files — dune regenerates these
find "$BUILD_DIR/" -type f \( -name '*.d' -o -name '*.all-deps' \) -delete

echo "=== _build/ size AFTER stripping ==="
du -sh "$BUILD_DIR/"
