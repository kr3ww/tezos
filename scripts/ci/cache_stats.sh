#!/bin/sh

set -eu

CARGO_CACHE_DIR=$CI_PROJECT_DIR/.cargo/registry/cache

DUNE_CACHE_ROOT=$CI_PROJECT_DIR/_dune_cache

SCCACHE_DIR=$CI_PROJECT_DIR/_sccache

RUST_DEPS_TARGET_DIR=$CI_PROJECT_DIR/_target/rust_deps

RUSTZCASH_DEPS_TARGET_DIR=$CI_PROJECT_DIR/_target/rustzcash_deps

ETHERLINK_WASM_RUNTIME_TARGET_DIR=$CI_PROJECT_DIR/_target/etherlink_wasm_runtime

echo "Dune cache:" && du -sh "$DUNE_CACHE_ROOT" 2> /dev/null || echo "No dune cache"
echo "Cargo cache:" && du -sh "$CARGO_CACHE_DIR" 2> /dev/null || echo "No cargo cache"
echo "sccache cache:" && du -sh "$SCCACHE_DIR" 2> /dev/null || echo "No sccache cache"
echo "Rust deps cache:" && du -sh "$RUST_DEPS_TARGET_DIR" || echo "No Rust Deps target cache"
echo "Rust Zcash deps cache:" && du -sh "$RUSTZCASH_DEPS_TARGET_DIR" || echo "No Rust Zcash Deps target cache"
echo "Etherlink wasm runtime deps cache:" && du -sh "$ETHERLINK_WASM_RUNTIME_TARGET_DIR" || echo "No Etherlink wasm runtime Deps target cache"

echo "dune cache size" && command -v dune > /dev/null && dune cache size

echo "sccache --show-stats" && command -v sccache > /dev/null && sccache --show-stats || echo "sccache not available"
