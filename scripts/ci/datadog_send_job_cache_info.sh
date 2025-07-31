#!/bin/sh

set -eu


# Detect if before of after script

# Check if argument is provided
if [ $# -eq 0 ]; then
    echo "Usage: $0 <before|after>"
    exit 1
fi

# Check if argument is valid
if [ "$1" != "before" ] && [ "$1" != "after" ]; then
    echo "Error: Argument must be 'before' or 'after'"
    echo "Usage: $0 <before|after>"
    exit 1
fi


SECTION="$1"
echo "Section: $SECTION"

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

TAGS=""

# Function to get directory size in bytes and human-readable format
get_cache_size() {
    cache_dir="$1"
    cache_name="$2"

    if [ -d "$cache_dir" ]; then
        # Get size in bytes (more precise for metrics)
        size_bytes=$(du -sb "$cache_dir" 2>/dev/null | cut -f1 || echo "0")
        # Get human-readable size
        size_human=$(du -sh "$cache_dir" 2>/dev/null | cut -f1 || echo "0")

        # Export environment variables
        export "${cache_name}_SIZE_BYTES=${size_bytes}"
        export "${cache_name}_SIZE_HUMAN=${size_human}"
        echo "${cache_name} cache: ${size_human} (${size_bytes} bytes)"
	# shellcheck disable=SC3059
	TAGS="$TAGS --level job --tags ${SECTION}_${cache_name,,}:${size_bytes}"
    else
        export "${cache_name}_SIZE_BYTES=0"
        export "${cache_name}_SIZE_HUMAN=0"
	# shellcheck disable=SC3059
        echo "No ${cache_name,,} cache"
	# shellcheck disable=SC3059
	TAGS="${TAGS} --leveel job --tags ${SECTION}_${cache_name,,}:0"
    fi
}

# Get cache sizes and set environment variables
get_cache_size "$DUNE_CACHE_ROOT" "DUNE_CACHE"
get_cache_size "$CARGO_CACHE_DIR" "CARGO_CACHE"
get_cache_size "$SCCACHE_DIR" "SCCACHE_CACHE"
get_cache_size "$RUST_DEPS_TARGET_DIR" "RUST_DEPS_CACHE"
get_cache_size "$RUSTZCASH_DEPS_TARGET_DIR" "RUSTZCASH_DEPS_CACHE"
get_cache_size "$ETHERLINK_WASM_RUNTIME_TARGET_DIR" "ETHERLINK_WASM_RUNTIME_CACHE"


# Send info to Datadog

if command -v datadog-ci > /dev/null 2>&1; then
  echo "Sending job-level info to Datadog"
  echo "TAGS=$TAGS"
  # FIXME LATER use "datadog-ci tag --level job --tags-file my_tags.json"
  DATADOG_SITE=datadoghq.eu datadog-ci tag"${TAGS}"
else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
fi
