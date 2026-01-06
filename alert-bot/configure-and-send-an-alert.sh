#!/bin/sh

HOST="${HOST:-http://localhost:8080}"

set -e

echo "--- configure ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","send_to":["#core-engineering-infra-monitoring-test"],"max_silence_seconds":60}' \
  "$HOST"/config/alert
echo ""

echo "--- send an alert ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","text":"This is a test. Do not pay attention to me."}' \
  "$HOST"/alert
echo ""
