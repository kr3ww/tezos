#!/usr/bin/env bash
# Convenience script for committing CI job definition changes.
#
# Runs 'make fmt' and 'make -C ci all' before committing so that
# formatting and generated YAML files are always in sync in a single
# commit.  All arguments are forwarded to 'git commit'.
#
# Usage:
#   ./scripts/ci/commit_ci_change.sh -m "CI: my change"

set -e

make fmt
make -C ci all
git add -u
git commit "$@"
