#!/bin/sh

set -eu

CARGO_CACHE_DIR=$CI_PROJECT_DIR/.cargo/registry/cache

DUNE_CACHE_ROOT=$CI_PROJECT_DIR/_dune_cache

SCCACHE_DIR=$CI_PROJECT_DIR/_sccache

echo "Dune cache:" && du -sh "$DUNE_CACHE_ROOT" 2> /dev/null || echo "No dune cache"
echo "Cargo cache:" && du -sh "$CARGO_CACHE_DIR" 2> /dev/null || echo "No cargo cache"
echo "sccache cache:" && du -sh "$SCCACHE_DIR" 2> /dev/null || echo "No sccache cache"

echo "dune cache size" && dune cache size

echo "sccache --show-stats" && command -v sccache > /dev/null && sccache --show-stats || echo "sccache not available"
