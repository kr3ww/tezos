#!/bin/sh

# SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
#
# SPDX-License-Identifier: MIT

# Build script invoked by the dune rule to produce the MIR static library
# and the auto-generated OCaml FFI stubs.

set -e

OUT_DIR=$(dirname "$0")
CARGO_TARGET_DIR="${OUT_DIR}/target"
export CARGO_TARGET_DIR

# build.rs writes into ocaml-api/ (ocaml_build) and src/ (lalrpop).
# When invoked from a dune rule these directories are read-only copies,
# so make them writable first.
chmod -R u+w "$OUT_DIR/ocaml-api" "$OUT_DIR/src" 2> /dev/null || true

# On macOS, the cdylib references OCaml runtime symbols (caml_alloc, etc.)
# that are only provided when the lib is loaded by an OCaml process. Tell
# the linker to defer their resolution to runtime. No-op on Linux.
case "$(uname)" in
  Darwin)
    export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-Wl,-undefined,dynamic_lookup"
    ;;
esac

# Build only the library (not binaries like tzt_runner/typecheck_script).
# Disable the default "bls" feature to avoid duplicate blst symbols when
# linking with src/lib_bls12_381/libblst.a which provides the same library.
# This also regenerates ocaml-api/mir_gen.{ml,mli} via build.rs.
cargo build --release --locked --lib --no-default-features \
  --features allow_lazy_storage_transfer,ocaml-bindings --target-dir="$CARGO_TARGET_DIR"

# Copy the static library.
cp -f "$CARGO_TARGET_DIR/release/libmir.a" "$OUT_DIR/libmir.a"

# Copy the shared library (platform-dependent extension).
if [ -r "$CARGO_TARGET_DIR/release/libmir.so" ]; then
  cp -f "$CARGO_TARGET_DIR/release/libmir.so" "$OUT_DIR/dllmir.so"
fi
if [ -r "$CARGO_TARGET_DIR/release/libmir.dylib" ]; then
  cp -f "$CARGO_TARGET_DIR/release/libmir.dylib" "$OUT_DIR/dllmir.so"
fi

# Copy the auto-generated OCaml stubs to the library root so dune can
# compile them as part of the octez_mir library.
cp -f "$OUT_DIR/ocaml-api/mir_gen.ml" "$OUT_DIR/mir_gen.ml"
cp -f "$OUT_DIR/ocaml-api/mir_gen.mli" "$OUT_DIR/mir_gen.mli"
