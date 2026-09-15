#!/bin/sh

set -e

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
src_dir="$(dirname "$script_dir")"
cd "$src_dir"

target_dir_var=OCTEZ_ETHERLINK_WASM_RUNTIME_TARGET_DIR

help() {
  cat << EOF
Usage: $0 <check|status>

The EVM node links a Rust static library built from about 810 crates
(etherlink/lib_wasm_runtime: the WASM runtime, 13 historical kernels, Wasmer
and Cranelift, the RISC-V PVM and the Zcash Sapling FFI). Two settings decide
whether that work is repeated:

  - RUSTC_WRAPPER=sccache caches rustc invocations across rebuilds.

  - $target_dir_var pins the cargo
    target directory to a fixed path. By default it lives under _build, so
    'dune clean' destroys it and every git worktree gets its own copy.

Both are needed. sccache keys partly on generated code that embeds the target
directory path, so a target directory that moves between builds drops the hit
rate substantially even with sccache enabled.

These settings are per developer; this script only reports on them.

$0 check

  Print a notice if Rust build caching is not configured.
  Silent when it is, and in CI.
  This is meant to be run by 'make'.

$0 status

  Report the current setting and how to enable it.
EOF
}

sccache_enabled() {
  case "$RUSTC_WRAPPER" in
  *sccache*) command -v sccache > /dev/null 2>&1 ;;
  *) return 1 ;;
  esac
}

target_dir_pinned() {
  eval "value=\$$target_dir_var"
  [ -n "$value" ]
}

instructions() {
  cat << EOF
Add to your shell profile, then run 'sccache --stop-server' once so the
server picks up the new settings:

    export RUSTC_WRAPPER=sccache
    export CARGO_INCREMENTAL=0
    export SCCACHE_CACHE_SIZE=50G
    export $target_dir_var="\$HOME/.cache/octez-cargo/wasm-runtime"

For more information, run:

    scripts/sccache-mode.sh

EOF
}

check() {
  # CI configures its own Rust caching; see build.Dockerfile.
  [ -z "$CI" ] || return 0
  if sccache_enabled && target_dir_pinned; then
    return 0
  fi
  cat << EOF

Rust build caching is DISABLED: the EVM node Rust dependencies will be rebuilt
from scratch after 'dune clean' or a switch of git worktree.

EOF
  instructions
}

status() {
  if sccache_enabled; then
    echo "RUSTC_WRAPPER: sccache (ENABLED)"
  else
    echo "RUSTC_WRAPPER: not set to sccache (DISABLED)"
  fi
  eval "value=\$$target_dir_var"
  if [ -n "$value" ]; then
    echo "$target_dir_var: $value (PINNED)"
  else
    echo "$target_dir_var: unset (DISABLED, target directory lives under _build)"
  fi
  if sccache_enabled && target_dir_pinned; then
    return 0
  fi
  echo
  instructions
}

case "$1" in
check | status)
  $1
  ;;
*)
  help
  ;;
esac
