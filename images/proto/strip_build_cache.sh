#!/bin/sh

# Strip _build/ to keep only artifacts needed for incremental native builds
# of frozen protocol lib_protocol/ targets.
#
# Called from images/proto/Dockerfile after dune build completes.
# Removes: non-proto directories, bytecode artifacts, test artifacts.

set -eu

BUILD_DIR="${1:-_build}"
SRC_DIR="$BUILD_DIR/default/src"

echo "=== _build/ size BEFORE stripping ==="
du -sh "$BUILD_DIR/"

# 1. Remove everything outside proto_* from src/
find "$SRC_DIR/" -mindepth 1 -maxdepth 1 -type d \
  ! -name 'proto_*' -exec rm -rf {} +

# 2. Inside each proto, keep only lib_protocol/
for proto_dir in "$SRC_DIR"/proto_*/; do
  find "$proto_dir" -mindepth 1 -maxdepth 1 -type d \
    ! -name 'lib_protocol' -exec rm -rf {} +
done

# 3. Remove test directories inside lib_protocol/
for proto_dir in "$SRC_DIR"/proto_*/lib_protocol/; do
  rm -rf "$proto_dir/test"
done

# 4. Remove bytecode artifacts (byte/ dirs, .cmo, .cma, .bc)
find "$SRC_DIR/" -type d -name 'byte' -exec rm -rf {} + 2>/dev/null || true
find "$SRC_DIR/" -type f \( -name '*.cmo' -o -name '*.cma' -o -name '*.bc' \) -delete

# 5. Remove everything else at _build/default/ level except src/ and .dune/
find "$BUILD_DIR/default/" -mindepth 1 -maxdepth 1 \
  ! -name 'src' ! -name '.dune' -exec rm -rf {} +

echo "=== _build/ size AFTER stripping ==="
du -sh "$BUILD_DIR/"
echo "=== per-protocol size (top 10) ==="
du -sh "$SRC_DIR"/proto_*/ | sort -h | tail -10
