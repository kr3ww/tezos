#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>

# Build script for the sqlite-zstd Rust wrapper, modeled on
# etherlink/lib_wasm_runtime/build.sh.

set -e

SCRIPT_DIR=$(dirname "$0")
CARGO_TARGET_DIR="${OCTEZ_SQLITE_ZSTD_TARGET_DIR:-$SCRIPT_DIR/target}"
export CARGO_TARGET_DIR

# The dune rule runs from the library root, so we need --manifest-path
# to point cargo at the rust/ subdirectory where Cargo.toml lives.
cargo build --release --locked \
  --manifest-path="$SCRIPT_DIR/Cargo.toml" \
  --target-dir="$CARGO_TARGET_DIR"

# Copy artifacts to the library root (where dune expects them).
OUT_DIR="$SCRIPT_DIR/.."
cp -f "$CARGO_TARGET_DIR/release/liboctez_sqlite_zstd.a" "$OUT_DIR/liboctez_sqlite_zstd.a"

if [ -r "$CARGO_TARGET_DIR/release/liboctez_sqlite_zstd.so" ]; then
  cp -f "$CARGO_TARGET_DIR/release/liboctez_sqlite_zstd.so" "$OUT_DIR/dlloctez_sqlite_zstd.so"
fi

if [ -r "$CARGO_TARGET_DIR/release/liboctez_sqlite_zstd.dylib" ]; then
  cp -f "$CARGO_TARGET_DIR/release/liboctez_sqlite_zstd.dylib" "$OUT_DIR/dlloctez_sqlite_zstd.so"
fi
