#!/bin/bash

# Check if two arguments were provided
if [ "$#" -ne 2 ]; then
  echo "Usage: $0 <job1_id> <job2_id>"
  echo "Example: $0 12404037562 12404233275"
  exit 1
fi

# JOBS
JOB1="$1"
JOB2="$2"

# Define the folder paths and output file
SUFFIX="-mini"
FOLDER1="${JOB1}${SUFFIX}"
FOLDER2="${JOB2}${SUFFIX}"
OUTPUT_FILE="folder_comparison_${JOB1}_${JOB2}_summary.min.diff"

# Download artifacts
wget "https://gitlab.com/tezos/tezos/-/jobs/$JOB1/artifacts/download" -O "${FOLDER1}.zip"
wget "https://gitlab.com/tezos/tezos/-/jobs/$JOB2/artifacts/download" -O "${FOLDER2}.zip"

# Unzip artifacts
unzip "$FOLDER1.zip" -d "$FOLDER1"
unzip "$FOLDER2.zip" -d "$FOLDER2"

# Clear the output file if it already exists
echo "" > "$OUTPUT_FILE"

echo "--- Starting Directory Comparison ---" >> "$OUTPUT_FILE"
echo "Comparing: $FOLDER1 vs $FOLDER2" >> "$OUTPUT_FILE"

# Find files unique to one folder or that differ between them
diff -rq "${FOLDER1}" "${FOLDER2}" >> "${OUTPUT_FILE}"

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
