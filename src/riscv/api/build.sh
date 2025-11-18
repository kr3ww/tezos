#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

# This is a build script to be used in the Dune rule to make writing the rule less difficult.

# Ensure that failures bubble up.
set -e

OUT_DIR=$(dirname "$0")

export CARGO_TARGET_DIR="${OCTEZ_RISCV_API_TARGET_DIR:-$OUT_DIR/target}"
export CARGO_PROFILE="dune-release"

# Build the Rust project.
cargo build --quiet --profile="$CARGO_PROFILE" --locked --target-dir="$CARGO_TARGET_DIR"

# Copy the built artifacts to the output directory.
cp -f "$CARGO_TARGET_DIR/$CARGO_PROFILE/liboctez_riscv_api.a" "$OUT_DIR/liboctez_riscv_api.a"

if [[ -r "$CARGO_TARGET_DIR/$CARGO_PROFILE/liboctez_riscv_api.so" ]]; then
  cp -f "$CARGO_TARGET_DIR/$CARGO_PROFILE/liboctez_riscv_api.so" "$OUT_DIR/dlloctez_riscv_api.so"
fi

if [[ -r "$CARGO_TARGET_DIR/$CARGO_PROFILE/liboctez_riscv_api.dylib" ]]; then
  cp -f "$CARGO_TARGET_DIR/$CARGO_PROFILE/liboctez_riscv_api.dylib" "$OUT_DIR/dlloctez_riscv_api.so"
fi
