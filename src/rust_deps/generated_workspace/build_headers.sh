#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

# This is a build script to be used in the Dune rule to make writing the rule less difficult.

# Ensure that failures bubble up.
set -e

OUT_DIR=$(dirname "$0")

# Copy the header files to the output directory.
cp "../wasmer-3.3.0/lib/c-api/wasmer.h" "$OUT_DIR/wasmer.h"
cp "../wasmer-3.3.0/lib/c-api/wasm.h" "$OUT_DIR/wasm.h"
