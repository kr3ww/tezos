#!/bin/sh
set -eu

# Variables provided by GitLab CI or defaults
TARGET_BRANCH=${CI_DEFAULT_BRANCH:-main}
API_URL=${CI_API_V4_URL:-https://gitlab.com/api/v4}
PROJECT_ID=${CI_PROJECT_ID}
JOB_TOKEN=${CI_JOB_TOKEN}

echo "--------------------------------------------------"
echo "Checking commit signatures against GitLab keys..."
echo "Target Branch: $TARGET_BRANCH"
echo "--------------------------------------------------"

# Ensure we have the target branch history to compare
git fetch origin "$TARGET_BRANCH" --quiet

# Get list of new commits (excluding merges)
# If we are on the default branch, check just the latest commit,
# otherwise check everything distinct from default branch.
if [ "${CI_COMMIT_REF_NAME:-}" = "$TARGET_BRANCH" ]; then
  COMMITS=$(git rev-list --max-count=1 --no-merges HEAD)
else
  COMMITS=$(git rev-list --no-merges "origin/$TARGET_BRANCH..HEAD")
fi

if [ -z "$COMMITS" ]; then
  echo "No new commits found to verify."
  exit 0
fi

FAILURES=0

# Loop through commits
# Note: We disable globbing (set -f) to safely loop over words,
# though git hashes don't typically contain glob chars.
set -f
for commit in $COMMITS; do
  printf "Checking %s ... " "$commit"

  # Query GitLab API
  # We capture output to a variable to parse it
  RESPONSE=$(curl --silent --header "JOB-TOKEN: $JOB_TOKEN" \
    "${API_URL}/projects/${PROJECT_ID}/repository/commits/${commit}/signature")

  # Parse JSON
  STATUS=$(echo "$RESPONSE" | jq -r '.verification_status // "null"')
  KEY_USER=$(echo "$RESPONSE" | jq -r '.gpg_key_user_name // .x509_certificate.subject // "N/A"')

  if [ "$STATUS" = "verified" ]; then
    echo "OK ($KEY_USER)"
  else
    echo "FAILED"
    echo "   Reason: $STATUS"
    FAILURES=1
  fi
done
set +f

echo "--------------------------------------------------"

if [ "$FAILURES" -eq 1 ]; then
  echo "FATAL: One or more commits are not signed or verified by GitLab."
  exit 1
else
  echo "Success: All checked commits are signed and verified."
  exit 0
fi
