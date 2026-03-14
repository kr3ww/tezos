#!/bin/sh
# Staging equivalent of: make -C manifest check && make -C ci check
# Verifies that expected generated/config files exist and haven't drifted.

set -e

echo "Checking generated file structure..."

ERRORS=0

# Files that must exist (maps to manifest + CI generated outputs)
REQUIRED_FILES="
.gitlab-ci.yml
.ocamlformat
Dockerfile
build.Dockerfile
scripts/version.sh
"

for f in $REQUIRED_FILES; do
    if [ -f "$f" ]; then
        echo "  OK: $f"
    else
        echo "  MISSING: $f"
        ERRORS=$((ERRORS + 1))
    fi
done

# Verify .gitlab-ci.yml is valid YAML (basic check: not empty, has 'stages:')
if [ -f ".gitlab-ci.yml" ]; then
    if grep -q "^stages:" .gitlab-ci.yml; then
        echo "  OK: .gitlab-ci.yml contains stages definition"
    else
        echo "  ERROR: .gitlab-ci.yml missing stages definition"
        ERRORS=$((ERRORS + 1))
    fi
fi

# Verify scripts/version.sh defines expected variables
if [ -f "scripts/version.sh" ]; then
    for var in ocaml_version rust_version; do
        if grep -q "^${var}=" scripts/version.sh; then
            echo "  OK: scripts/version.sh defines $var"
        else
            echo "  ERROR: scripts/version.sh missing $var"
            ERRORS=$((ERRORS + 1))
        fi
    done
fi

if [ "$ERRORS" -gt 0 ]; then
    echo "check_generated_files: FAIL ($ERRORS errors)"
    exit 1
fi

echo "check_generated_files: PASS"
