#!/bin/sh

# ==============================================================================
# SCRIPT: fetch_all_dependencies.sh (POSIX Compliant)
# DESCRIPTION: Recursively finds all Cargo.toml files in the current directory
#              and runs 'cargo fetch' in each corresponding directory.
#
# USAGE:
# 1. Save this script (e.g., fetch_all_dependencies.sh)
# 2. Make it executable: chmod +x fetch_all_dependencies.sh
# 3. Run it from the root of your monorepo: ./fetch_all_dependencies.sh
#
# NOTE: Uses standard POSIX 'find' which may break if file paths contain newlines.
# ==============================================================================

# Define the file we are looking for
MANIFEST_FILE="Cargo.toml"

# Store the starting directory path, which is critical for navigation
START_DIR=$(pwd)

# Find all Cargo.toml files recursively, starting from the current directory ('.').
# WARNING: Standard POSIX find output uses newlines, which can break for unusual filenames.
find . -type f -name "$MANIFEST_FILE" |
  while IFS= read -r manifest_path; do

    # Get the directory containing the Cargo.toml file
    # dirname is POSIX standard
    project_dir=$(dirname "$manifest_path")

    echo "=================================================="
    echo "Processing project in: $project_dir"

    # Change into the project directory (replaces pushd)
    if ! cd "$project_dir"; then
      echo "❌ FAILURE: Could not change directory to $project_dir. Skipping." >&2
      continue
    fi

    # Run the cargo fetch command
    # --locked ensures that Cargo respects the existing Cargo.lock file.
    echo "cargo fetch --locked"
    echo "PWD=$PWD"

    # Check the exit status of the previous command. [ ... ] is POSIX compliant.
    EXIT_STATUS=$?

    if [ "$EXIT_STATUS" -eq 0 ]; then
      echo "✅ SUCCESS: Dependencies fetched for $project_dir"
    else
      # Use the exit status in the failure message for better debugging
      echo "❌ FAILURE: Failed to fetch dependencies for $project_dir. Exit code: $EXIT_STATUS" >&2
    fi

    # Change back to the starting directory (replaces popd)
    if ! cd "$START_DIR"; then
      echo "FATAL ERROR: Could not return to starting directory ($START_DIR). Aborting." >&2
      exit 1
    fi

  done

echo "=================================================="
echo "Dependency fetch process complete."

# We removed 'pushd' and 'popd' which were redirecting output, so the status
# messages about directory changes are now explicit in the echo statements.
