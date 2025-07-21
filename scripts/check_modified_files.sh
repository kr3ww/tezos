#!/bin/bash

# -----------------------------------------------------------------------------
# check_modified_files.sh
#
# This script checks whether any files matching given file paths or glob
# patterns have been modified in the current GitLab Merge Request.
#
# Usage:
#   ./check_modified_files.sh <pattern1> <pattern2> ...
#
# In GitLab CI, pass patterns as:
#   variables: FILES=" src/**/*.py README.md docs/*.md"
#
# Exits with:
#   0 - if no matching files are modified
#   1 - if one or more matching files are modified
#   2 - if no patterns are passed
# -----------------------------------------------------------------------------

set -e

if [ "$#" -eq 0 ]; then
  echo "❌ Error: No file patterns provided."
  echo "Usage: $0 <pattern1> <pattern2> ..."
  exit 2
fi

echo "🔍 Checking if any of these files were modified:"
for pattern in "$@"; do
  echo "  - $pattern"
done

# Ensure the target branch is fetched
git fetch origin "${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}"

# Get the list of modified files
MODIFIED_FILES=$(git diff --name-only origin/"${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}"...HEAD)

echo -e "\n📄 Modified files in MR:"
echo "$MODIFIED_FILES"

MATCH_FOUND=0

for pattern in "$@"; do
  for tracked_file in $(git ls-files -- "$pattern"); do
    if echo "$MODIFIED_FILES" | grep -qx "$tracked_file"; then
      echo "✅ Match found: $tracked_file"
      MATCH_FOUND=1
      break 2
    fi
  done
done

if [ "$MATCH_FOUND" -eq 1 ]; then
  echo -e "\n✅ One or more matching files were modified."
  exit 1
else
  echo -e "\n❌ No matching files were modified."
  exit 0
fi
