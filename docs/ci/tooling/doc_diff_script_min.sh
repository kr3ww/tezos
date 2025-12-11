#!/bin/bash

# JOBS
JOB1="12404037562"
JOB2="12404233275"

# Download artifacts
wget "https://gitlab.com/tezos/tezos/-/jobs/$JOB1/artifacts/download" -O "$JOB1.zip"
wget "https://gitlab.com/tezos/tezos/-/jobs/$JOB2/artifacts/download" -O "$JOB2.zip"

# Unzip artifacts
unzip "$JOB1.zip" -d "$JOB1"
unzip "$JOB2.zip" -d "$JOB2"

# Define the folder paths and output file
FOLDER1="$JOB1"
FOLDER2="$JOB2"
OUTPUT_FILE="folder_comparison_${JOB1}_${JOB2}_summary.min.diff"

# Clear the output file if it already exists
echo "" > "$OUTPUT_FILE"

echo "--- Starting Directory Comparison ---" >> "$OUTPUT_FILE"
echo "Comparing: $FOLDER1 vs $FOLDER2" >> "$OUTPUT_FILE"

# Find files unique to one folder or that differ between them
diff -rq "$FOLDER1" "$FOLDER2" >> "$OUTPUT_FILE"

echo -e "\n--- Detailed File Differences (Content) ---" >> "$OUTPUT_FILE"

# Find common files and generate the actual diff for each
find "$FOLDER1" -type f | while read -r FILE_PATH_1; do
  # Get the relative path of the file
  RELATIVE_PATH="${FILE_PATH_1}#${FOLDER1}/}"

  FILE_PATH_2="$FOLDER2/$RELATIVE_PATH"

  # Check if the file exists in both folders
  if [ -f "$FILE_PATH_2" ]; then

    # This regex ignores any line that contains the fixed file path
    # followed by '?v=' and any character sequence until the closing tag.
    DIFF_FILTER_ARG="--ignore-matching-lines='documentation_options\.js\?v=.*</script>'"

    # Check if the contents differ (using -q for quiet check)
    if ! diff -q "$FILE_PATH_1" "$FILE_PATH_2" > /dev/null 2>&1; then
      echo -e "\n############################################################" >> "$OUTPUT_FILE"
      echo "## DIFF for: $RELATIVE_PATH" >> "$OUTPUT_FILE"
      echo "############################################################" >> "$OUTPUT_FILE"

      # Generate the detailed unified diff and append it
      diff -u "$DIFF_FILTER_ARG" "$FILE_PATH_1" "$FILE_PATH_2" >> "$OUTPUT_FILE"
    fi
  fi
done

echo -e "\n--- Comparison Complete ---" >> "$OUTPUT_FILE"
echo "Summary saved to: $OUTPUT_FILE"
