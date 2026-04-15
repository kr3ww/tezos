#!/bin/sh

# SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
#
# SPDX-License-Identifier: MIT

# Build script for MIR Rust library, called from the dune rule.

set -e

SCRIPT_DIR=$(dirname "$0")
CARGO_TARGET_DIR="${SCRIPT_DIR}/target"
OUT_DIR="${1:-.}"

export CARGO_TARGET_DIR

# Build the Rust project.
# We use --no-default-features to exclude BLS, which would cause duplicate
# symbol errors when linking with the OCaml bls12-381 library.
cargo build --release --locked --manifest-path="${SCRIPT_DIR}/Cargo.toml" --target-dir="$CARGO_TARGET_DIR" --no-default-features --features allow_lazy_storage_transfer

# Copy the built artifacts to the output directory.
cp -f "$CARGO_TARGET_DIR/release/libmir.a" "$OUT_DIR/libmir_rust_deps.a"

if [ -r "$CARGO_TARGET_DIR/release/libmir.so" ]; then
  cp -f "$CARGO_TARGET_DIR/release/libmir.so" "$OUT_DIR/dllmir_rust_deps.so"
fi

if [ -r "$CARGO_TARGET_DIR/release/libmir.dylib" ]; then
  cp -f "$CARGO_TARGET_DIR/release/libmir.dylib" "$OUT_DIR/dllmir_rust_deps.so"
fi
