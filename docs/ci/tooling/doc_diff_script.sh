#!/bin/bash

# Define the folder paths and output file
FOLDER1="docs_static"
FOLDER2="docs_dynamic"
OUTPUT_FILE="folder_comparison_summary.diff"

# Clear the output file if it already exists
> "$OUTPUT_FILE"

echo "--- Starting Directory Comparison ---" >> "$OUTPUT_FILE"
echo "Comparing: $FOLDER1 vs $FOLDER2" >> "$OUTPUT_FILE"

# Find files unique to one folder or that differ between them
diff -rq "$FOLDER1" "$FOLDER2" >> "$OUTPUT_FILE"

echo -e "\n--- Detailed File Differences (Content) ---" >> "$OUTPUT_FILE"

# Find common files and generate the actual diff for each
find "$FOLDER1" -type f | while read -r FILE_PATH_1; do
  # Get the relative path of the file
  RELATIVE_PATH="${FILE_PATH_1#$FOLDER1/}"

  FILE_PATH_2="$FOLDER2/$RELATIVE_PATH"

  # Check if the file exists in both folders
  if [ -f "$FILE_PATH_2" ]; then
    # Check if the contents differ (using -q for quiet check)
    if ! diff -q "$FILE_PATH_1" "$FILE_PATH_2" > /dev/null 2>&1; then
      echo -e "\n############################################################" >> "$OUTPUT_FILE"
      echo "## DIFF for: $RELATIVE_PATH" >> "$OUTPUT_FILE"
      echo "############################################################" >> "$OUTPUT_FILE"

      # Generate the detailed unified diff and append it
      diff -u "$FILE_PATH_1" "$FILE_PATH_2" >> "$OUTPUT_FILE"
    fi
  fi
done

echo -e "\n--- Comparison Complete ---" >> "$OUTPUT_FILE"
echo "Summary saved to: $OUTPUT_FILE"
