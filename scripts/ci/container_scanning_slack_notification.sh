#!/bin/bash

# Calls the Slack Webhook that will trigger a notification.

# Notification will contain link to the scan report, total of
# vulnerabilities and breakdown by severity levels.

# parse the report for key info
vulnerabilities=$(jq '.vulnerabilities | length' gl-container-scanning-report.json)
critical=$(jq '[.vulnerabilities.[] | select(.severity == "Critical")] | length' gl-container-scanning-report.json)
high=$(jq '[.vulnerabilities.[] | select(.severity == "High")] | length' gl-container-scanning-report.json)
medium=$(jq '[.vulnerabilities.[] | select(.severity == "Medium")] | length' gl-container-scanning-report.json)
low=$(jq '[.vulnerabilities.[] | select(.severity == "Low")] | length' gl-container-scanning-report.json)
info=$(jq '[.vulnerabilities.[] | select(.severity == "Info")] | length' gl-container-scanning-report.json)
unknown=$(jq '[.vulnerabilities.[] | select(.severity == "Unknown")] | length' gl-container-scanning-report.json)

# write summary
if [ "$vulnerabilities" -eq 0 ]; then
  summary="no vulnerablities found :white_check_mark:"
  details=""
else
  summary="$vulnerabilities vulnerabilities found! :x:"
  # details will be non-empty: we add a newline and some indentation
  details="\n     "
fi

# add in details the breakdown by severity
# we only add a severity level if there are some vulnerabilties of that level

if [ "$critical" -gt 0 ]; then
  details="$details :black_medium_square: $critical CRITICAL"
fi

if [ "$high" -gt 0 ]; then
  details="$details :small_red_triangle_down: $high High"
fi

if [ "$medium" -gt 0 ]; then
  details="$details :small_orange_diamond: $medium Medium"
fi

if [ "$low" -gt 0 ]; then
  details="$details :small_blue_diamond: $low Low"
fi

if [ "$info" -gt 0 ]; then
  details="$details :white_medium_square: $info Info"
fi

if [ "$unknown" -gt 0 ]; then
  details="$details :grey_question: $unknown Unknown"
fi

image=$1

# CONTAINER_SCANNING_SLACK_HOOK is defined in Gitlab CI/CD settings
curl -X POST "https://hooks.slack.com/triggers/$CONTAINER_SCANNING_SLACK_HOOK" \
  -H "Content-type: application/json" \
  --data '{
    "image": "'"$image"'",
    "pipeline_url": "'"$CI_PIPELINE_URL"'/security?state=ALL",
    "summary": "'"$summary"'",
    "details": "'"$details"'",
  }'
