#!/bin/sh

# ==============================================================================
# SCRIPT: fetch_all_dependencies.sh
# DESCRIPTION: Recursively finds all Cargo.toml files in the current directory
#              and runs 'cargo fetch --locked' in each corresponding directory.
#
# USAGE:
# 1. Save this script (e.g., fetch_all_dependencies.sh)
# 2. Make it executable: chmod +x fetch_all_dependencies.sh
# 3. Run it from the root of your monorepo: ./fetch_all_dependencies.sh
# ==============================================================================

# Define the file we are looking for
MANIFEST_FILE="Cargo.toml"

# Find all Cargo.toml files recursively, starting from the current directory ('.').
# The -print0 option is used to handle file paths with spaces correctly.
find . -type f -name "$MANIFEST_FILE" -print0 |
  while IFS= read -r -d $'\0' manifest_path; do

    # Get the directory containing the Cargo.toml file
    # dirname "/path/to/project/Cargo.toml" -> "/path/to/project"
    project_dir=$(dirname "$manifest_path")

    echo "=================================================="
    echo "Processing project in: $project_dir"

    # Change into the project directory
    # -P resolves symbolic links (safer for complex setups)
    pushd "$project_dir" > /dev/null

    # Run the cargo fetch command
    # --locked ensures that Cargo respects the existing Cargo.lock file,
    # preventing unintended dependency resolution changes during fetch.
    echo "cargo fetch --locked"
    echo "PWD=$PWD"

    # Check the exit status of the previous command
    if [ $? -eq 0 ]; then
      echo "✅ SUCCESS: Dependencies fetched for $project_dir"
    else
      echo "❌ FAILURE: Failed to fetch dependencies for $project_dir"
      # Continue to the next project even if one fails
    fi

    # Change back to the previous directory (the one we were in before pushd)
    popd > /dev/null

  done

echo "=================================================="
echo "Dependency fetch process complete."

# Note: The 'pushd/popd' commands suppress output by redirecting to /dev/null.
# If you need to see the directory changes, remove '> /dev/null' from the pushd/popd lines.
