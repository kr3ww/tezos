#!/bin/sh

set -eu

CARGO_CACHE_DIR=$CI_PROJECT_DIR/.cargo/registry/cache
DUNE_CACHE_ROOT=$CI_PROJECT_DIR/_dune_cache
SCCACHE_DIR=$CI_PROJECT_DIR/_sccache
RUST_DEPS_TARGET_DIR=$CI_PROJECT_DIR/_target/rust_deps
RUSTZCASH_DEPS_TARGET_DIR=$CI_PROJECT_DIR/_target/rustzcash_deps
ETHERLINK_WASM_RUNTIME_TARGET_DIR=$CI_PROJECT_DIR/_target/etherlink_wasm_runtime

# echo "Dune cache:" && du -sh "$DUNE_CACHE_ROOT" 2> /dev/null || echo "No dune cache"
# echo "Cargo cache:" && du -sh "$CARGO_CACHE_DIR" 2> /dev/null || echo "No cargo cache"
# echo "sccache cache:" && du -sh "$SCCACHE_DIR" 2> /dev/null || echo "No sccache cache"
# echo "Rust deps cache:" && du -sh "$RUST_DEPS_TARGET_DIR" || echo "No Rust Deps target cache"
# echo "Rust Zcash deps cache:" && du -sh "$RUSTZCASH_DEPS_TARGET_DIR" || echo "No Rust Zcash Deps target cache"
# echo "Etherlink wasm runtime deps cache:" && du -sh "$ETHERLINK_WASM_RUNTIME_TARGET_DIR" || echo "No Etherlink wasm runtime Deps target cache"

# echo "dune cache size" && command -v dune > /dev/null && dune cache size

# echo "sccache --show-stats" && command -v sccache > /dev/null && sccache --show-stats || echo "sccache not available"


# Function to get directory size in bytes and human-readable format
get_cache_size() {
    local cache_dir="$1"
    local cache_name="$2"

    if [ -d "$cache_dir" ]; then
        # Get size in bytes (more precise for metrics)
        local size_bytes=$(du -sb "$cache_dir" 2>/dev/null | cut -f1 || echo "0")
        # Get human-readable size
        local size_human=$(du -sh "$cache_dir" 2>/dev/null | cut -f1 || echo "0")

        # Export environment variables
        export "${cache_name}_SIZE_BYTES=${size_bytes}"
        export "${cache_name}_SIZE_HUMAN=${size_human}"

        echo "${cache_name} cache: ${size_human} (${size_bytes} bytes)"
    else
        export "${cache_name}_SIZE_BYTES=0"
        export "${cache_name}_SIZE_HUMAN=0"
        echo "No ${cache_name,,} cache"
    fi
}

# Get cache sizes and set environment variables
get_cache_size "$DUNE_CACHE_ROOT" "DUNE_CACHE"
get_cache_size "$CARGO_CACHE_DIR" "CARGO_CACHE"
get_cache_size "$SCCACHE_DIR" "SCCACHE_CACHE"
get_cache_size "$RUST_DEPS_TARGET_DIR" "RUST_DEPS_CACHE"
get_cache_size "$RUSTZCASH_DEPS_TARGET_DIR" "RUSTZCASH_DEPS_CACHE"
get_cache_size "$ETHERLINK_WASM_RUNTIME_TARGET_DIR" "ETHERLINK_WASM_RUNTIME_CACHE"


# Print all environment variables for verification
echo ""
echo "=== Cache Size Environment Variables ==="
echo "DUNE_CACHE_SIZE_BYTES=$DUNE_CACHE_SIZE_BYTES"
echo "DUNE_CACHE_SIZE_HUMAN=$DUNE_CACHE_SIZE_HUMAN"
echo "CARGO_CACHE_SIZE_BYTES=$CARGO_CACHE_SIZE_BYTES"
echo "CARGO_CACHE_SIZE_HUMAN=$CARGO_CACHE_SIZE_HUMAN"
echo "SCCACHE_CACHE_SIZE_BYTES=$SCCACHE_CACHE_SIZE_BYTES"
echo "SCCACHE_CACHE_SIZE_HUMAN=$SCCACHE_CACHE_SIZE_HUMAN"
echo "RUST_DEPS_CACHE_SIZE_BYTES=$RUST_DEPS_CACHE_SIZE_BYTES"
echo "RUST_DEPS_CACHE_SIZE_HUMAN=$RUST_DEPS_CACHE_SIZE_HUMAN"
echo "RUSTZCASH_DEPS_CACHE_SIZE_BYTES=$RUSTZCASH_DEPS_CACHE_SIZE_BYTES"
echo "RUSTZCASH_DEPS_CACHE_SIZE_HUMAN=$RUSTZCASH_DEPS_CACHE_SIZE_HUMAN"
echo "ETHERLINK_WASM_RUNTIME_CACHE_SIZE_BYTES=$ETHERLINK_WASM_RUNTIME_CACHE_SIZE_BYTES"
echo "ETHERLINK_WASM_RUNTIME_CACHE_SIZE_HUMAN=$ETHERLINK_WASM_RUNTIME_CACHE_SIZE_HUMAN"
