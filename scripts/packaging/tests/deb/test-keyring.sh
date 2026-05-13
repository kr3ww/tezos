#!/bin/sh

# Test the octez-archive-keyring package.
#
# This script runs two test suites in sequence:
#   1. User journey — end-user installation flow
#   2. CI verification — infrastructure checks
#
# In CI, test-keyring-assemble.sh concatenates the sub-scripts into
# this file before it is mounted into the Docker container.
#
# Usage: test-keyring.sh <DISTRO> <RELEASE>

set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "=========================================="
echo "  Running keyring user journey tests      "
echo "=========================================="
"$SCRIPT_DIR/test-keyring-user-journey.sh" "$@"

echo ""
echo "=========================================="
echo "  Running keyring CI verification tests   "
echo "=========================================="
"$SCRIPT_DIR/test-keyring-ci-checks.sh" "$@"

echo ""
echo "All keyring tests passed."
