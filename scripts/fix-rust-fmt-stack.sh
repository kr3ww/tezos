#!/usr/bin/env bash
#
# Walk every commit in <base>..HEAD; reformat Rust crates in each one
# and amend the commit if the formatter changed anything. Working tree
# must be clean.
#
# Usage: scripts/fix-rust-fmt-stack.sh <base-ref>
# Example: scripts/fix-rust-fmt-stack.sh origin/master

set -euo pipefail

# Internal mode: invoked once per commit by `git rebase --exec`. The grep
# drops the (harmless, repetitive) cargo fmt warnings about nightly-only
# rustfmt.toml options that fire on every workspace.
if [ "${1:-}" = "--per-commit" ]; then
  ./scripts/check-format-rust.sh --fix \
    2> >(grep -v 'unstable features are only available in nightly channel' >&2)
  git diff --quiet || git commit -a --amend --no-edit
  exit 0
fi

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <base-ref>" >&2
  exit 1
fi

base="$1"

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "error: working tree has uncommitted changes" >&2
  exit 1
fi

repo_root="$(git rev-parse --show-toplevel)"
self="$(realpath "$0")"
cd "$repo_root"

exec git rebase "$base" --exec "$self --per-commit"
