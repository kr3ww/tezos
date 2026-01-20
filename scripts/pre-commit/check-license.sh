#!/bin/sh

set -x

# In pre-commit hook, run the license check only for new OCaml files that
# are staged.
git diff --cached --name-only --diff-filter='A' HEAD |
  grep '\.mli\?$' |
  xargs --no-run-if-empty ocaml scripts/check_license/main.ml
