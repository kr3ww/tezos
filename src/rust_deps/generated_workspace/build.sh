#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

# This is a build script to be used in the Dune rule to make writing the rule less difficult.

# Ensure that failures bubble up.
set -e

USAGE="Usage: build.sh <rust_deps>"

RUST_DEPS="$1"

if [ -z "$RUST_DEPS" ]; then
    echo "$USAGE"
    exit 1
fi

OUT_DIR=$(dirname "$0")
CARGO_TARGET_DIR="${OCTEZ_RUST_DEPS_TARGET_DIR:-$OUT_DIR/target}"

# Make sure the subsequent processes have access to these.
export OCTEZ_RUST_DEPS_NO_WASMER_HEADERS=1
export CARGO_TARGET_DIR

# Build the Rust project.
cargo build --release --locked --package "$RUST_DEPS" --target-dir="$CARGO_TARGET_DIR"

# Copy the built artifacts to the output directory.
cp -f "$CARGO_TARGET_DIR/release/lib$RUST_DEPS.a" "$OUT_DIR/lib$RUST_DEPS.a"

if [[ -r "$CARGO_TARGET_DIR/release/lib$RUST_DEPS.so" ]]; then
    cp -f "$CARGO_TARGET_DIR/release/lib$RUST_DEPS.so" "$OUT_DIR/dll$RUST_DEPS.so"
fi

if [[ -r "$CARGO_TARGET_DIR/release/lib$RUST_DEPS.dylib" ]]; then
    cp -f "$CARGO_TARGET_DIR/release/lib$RUST_DEPS.dylib" "$OUT_DIR/dll$RUST_DEPS.so"
fi
