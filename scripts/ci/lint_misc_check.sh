#!/bin/sh
# Staging equivalent of: scripts/ci/lint_misc_check.sh
# Performs miscellaneous linting checks on the codebase.
# Uses POSIX-compatible tools (no GNU grep -P, works on Alpine BusyBox)

set -e

echo "Running miscellaneous lint checks..."
ERRORS=0

# --- Check 1: No trailing whitespace in OCaml source files ---
echo "  Checking for trailing whitespace in .ml files..."
BAD_FILES=""
for f in $(find src -name '*.ml' -type f 2>/dev/null); do
    # Use awk to detect trailing spaces/tabs (POSIX-compatible)
    if awk '/[ \t]+$/{found=1} END{exit !found}' "$f" 2>/dev/null; then
        BAD_FILES="$BAD_FILES $f"
    fi
done
if [ -n "$BAD_FILES" ]; then
    echo "  ERROR: Trailing whitespace found in:$BAD_FILES"
    ERRORS=$((ERRORS + 1))
else
    echo "    OK: No trailing whitespace"
fi

# --- Check 2: No CRLF line endings ---
echo "  Checking for CRLF line endings..."
BAD_CRLF=""
for f in $(find src etherlink -name '*.ml' -o -name '*.rs' 2>/dev/null); do
    if [ -f "$f" ] && tr -d '\r' < "$f" | diff -q "$f" - > /dev/null 2>&1; then
        : # no CRLF
    elif [ -f "$f" ]; then
        # If diff shows difference, file might have CRLF
        if tr -d '\r' < "$f" 2>/dev/null | cmp -s "$f" -; then
            : # identical — no CRLF
        else
            BAD_CRLF="$BAD_CRLF $f"
        fi
    fi
done
if [ -n "$BAD_CRLF" ]; then
    echo "  ERROR: CRLF line endings found in:$BAD_CRLF"
    ERRORS=$((ERRORS + 1))
else
    echo "    OK: No CRLF line endings"
fi

# --- Check 3: Shell scripts have no tabs ---
echo "  Checking for tabs in shell scripts..."
BAD_TABS=""
for f in $(find scripts -name '*.sh' -type f 2>/dev/null); do
    if awk '/\t/{found=1} END{exit !found}' "$f" 2>/dev/null; then
        BAD_TABS="$BAD_TABS $f"
    fi
done
if [ -n "$BAD_TABS" ]; then
    echo "  ERROR: Tab characters found in:$BAD_TABS"
    ERRORS=$((ERRORS + 1))
else
    echo "    OK: No tabs in shell scripts"
fi

# --- Check 4: Dockerfile best practices ---
echo "  Checking Dockerfile conventions..."
for df in Dockerfile build.Dockerfile; do
    if [ -f "$df" ]; then
        if grep -q "^ADD " "$df" 2>/dev/null; then
            echo "  WARN: $df uses ADD instead of COPY"
        fi
        echo "    OK: $df"
    fi
done

# --- Check 5: No TODO/FIXME without context ---
echo "  Checking for bare TODO/FIXME markers..."
BARE_TODOS=""
for f in $(find src -name '*.ml' -type f 2>/dev/null); do
    if grep -n 'TODO\|FIXME' "$f" 2>/dev/null | grep -q '^\(TODO\|FIXME\) *$'; then
        BARE_TODOS="$BARE_TODOS $f"
    fi
done
if [ -n "$BARE_TODOS" ]; then
    echo "  WARN: Bare TODO/FIXME without description in:$BARE_TODOS"
fi

if [ "$ERRORS" -gt 0 ]; then
    echo "misc_checks: FAIL ($ERRORS errors)"
    exit 1
fi

echo "misc_checks: PASS"
