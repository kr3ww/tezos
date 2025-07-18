#!/bin/sh

set -eu

CARGO_CACHE_DIR=$CI_PROJECT_DIR/.cargo/registry/cache

DUNE_CACHE_ROOT=$CI_PROJECT_DIR/_dune_cache

SCCACHE_DIR=$CI_PROJECT_DIR/_sccache

RUST_DEPS_TARGET_DIR=$CI_PROJECT_DIR/_target/rust_deps

echo "Dune cache:" && du -sh "$DUNE_CACHE_ROOT" 2> /dev/null || echo "No dune cache"
echo "Cargo cache:" && du -sh "$CARGO_CACHE_DIR" 2> /dev/null || echo "No cargo cache"
echo "sccache cache:" && du -sh "$SCCACHE_DIR" 2> /dev/null || echo "No sccache cache"
echo "Rust deps cache:" && ls -lah "$RUST_DEPS_TARGET_DIR" "$RUST_DEPS_TARGET_DIR"/*/ "$RUST_DEPS_TARGET_DIR"/*/*/ 2> /dev/null && du -sh "$RUST_DEPS_TARGET_DIR" 2> /dev/null || echo "No Rust Deps target cache"

echo "dune cache size" && command -v dune > /dev/null && dune cache size

echo "sccache --show-stats" && command -v sccache > /dev/null && sccache --show-stats || echo "sccache not available"
