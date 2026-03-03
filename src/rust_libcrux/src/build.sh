#!/bin/sh

# SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
#
# SPDX-License-Identifier: MIT

# This is a build script to be used in the Dune rule to make writing the rule less difficult.

# Ensure that failures bubble up.
set -e

OUT_DIR=$(dirname "$0")
CARGO_TARGET_DIR="${OCTEZ_LIBCRUX_TARGET_DIR:-$OUT_DIR/../target}"

export CARGO_TARGET_DIR

# Build the Rust project.
cargo build --release --target-dir="$CARGO_TARGET_DIR"

# Copy the built artifacts to the output directory.
cp -f "$CARGO_TARGET_DIR/release/liboctez_libcrux_ml_dsa.a" "$OUT_DIR/liboctez_libcrux_ml_dsa.a"

if [ -r "$CARGO_TARGET_DIR/release/liboctez_libcrux_ml_dsa.so" ]; then
  cp -f "$CARGO_TARGET_DIR/release/liboctez_libcrux_ml_dsa.so" "$OUT_DIR/dlloctez_libcrux_ml_dsa.so"
fi

if [ -r "$CARGO_TARGET_DIR/release/liboctez_libcrux_ml_dsa.dylib" ]; then
  cp -f "$CARGO_TARGET_DIR/release/liboctez_libcrux_ml_dsa.dylib" "$OUT_DIR/dlloctez_libcrux_ml_dsa.so"
fi
