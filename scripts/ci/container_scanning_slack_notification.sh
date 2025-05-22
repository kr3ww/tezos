#!/bin/bash

# Builds the call to the Slack Webhook that will trigger a
# notification for the Vulnerability report

# The notification will give an overview of the vulnerabilities found
# (total, breakdown by severity level) and link to the full GitLab
# report.

send_request() {
  image=$1

  vulnerabilities=$(jq '.vulnerabilities | length' gl-container-scanning-report.json)
  critical=$(jq '[.vulnerabilities.[] | select(.severity == "Critical")] | length' gl-container-scanning-report.json)
  high=$(jq '[.vulnerabilities.[] | select(.severity == "High")] | length' gl-container-scanning-report.json)
  medium=$(jq '[.vulnerabilities.[] | select(.severity == "Medium")] | length' gl-container-scanning-report.json)
  low=$(jq '[.vulnerabilities.[] | select(.severity == "Low")] | length' gl-container-scanning-report.json)
  info=$(jq '[.vulnerabilities.[] | select(.severity == "Info")] | length' gl-container-scanning-report.json)
  unknown=$(jq '[.vulnerabilities.[] | select(.severity == "Unknown")] | length' gl-container-scanning-report.json)

  # CONTAINER_SCANNING_SLACK_HOOK is defined in Gitlab CI/CD settings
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
    "unknown": "'"$unknown"'"
  }'
}

send_request "$@"
