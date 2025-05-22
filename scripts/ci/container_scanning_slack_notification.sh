#!/bin/bash

# Function to format a row
format_row() {
  printf "%-12s %-12s %-12s %-12s %-12s %-12s\n" "$@"
}

# Define values
row=("'"$critical"'" "Val A2" "Val A3" "Val A4" "Val A5" "Val A6")
header=("CRITICAL" "High" "Medium" "Low" "Info" "Unknown")

# Build table as a string
table=$(
  cat << EOF
\`\`\`
$(format_row "${header[@]}")
$(format_row "------------" "------------" "------------" "------------" "------------" "------------")
$(format_row "${row[@]}")
\`\`\`
EOF
)

command() {
  image=$1

  vulnerabilities=$(jq '.vulnerabilities | length' gl-container-scanning-report.json)
  critical=$(jq '[.vulnerabilities.[] | select(.severity == "Critical")] | length' gl-container-scanning-report.json)
  high=$(jq '[.vulnerabilities.[] | select(.severity == "High")] | length' gl-container-scanning-report.json)
  medium=$(jq '[.vulnerabilities.[] | select(.severity == "Medium")] | length' gl-container-scanning-report.json)
  low=$(jq '[.vulnerabilities.[] | select(.severity == "Low")] | length' gl-container-scanning-report.json)
  info=$(jq '[.vulnerabilities.[] | select(.severity == "Info")] | length' gl-container-scanning-report.json)
  unknown=$(jq '[.vulnerabilities.[] | select(.severity == "Unknown")] | length' gl-container-scanning-report.json)

  #  curl -X POST "https://hooks.slack.com/triggers/$CONTAINER_SCANNING_SLACK_HOOK" -H "Content-type: application/json" --data "{ \"image\": \"$image\", \"pipeline_url\": \"$CI_PIPELINE_URL/security\", \"vulnerabilities\": \"$vulnerabilities\"}"

  curl -X POST "https://hooks.slack.com/triggers/$CONTAINER_SCANNING_SLACK_HOOK" \
    -H "Content-type: application/json" \
    --data '{
    "image": "'"$image"'",
    "pipeline_url": "'"$CI_PIPELINE_URL"'/security?state=ALL",
    "vulnerabilities": "'"$vulnerabilities"'",
    "critical": "'"$critical"'",
    "high": "'"$high"'",
    "medium": "'"$medium"'",
    "low": "'"$low"'",
    "info": "'"$info"'",
    "unknown": "'"$unknown"'",
    "table": "'"$table"'"
  }'

  echo "$vulnerabilities vulnerabilities:"
  echo "- $critical critical"
  echo "- $high high"
  echo "- $medium medium"
  echo "- $low low"
  echo "- $info info"
  echo "- $unknown unknown"
}

command "$@"
