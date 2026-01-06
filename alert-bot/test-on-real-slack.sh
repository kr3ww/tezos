#!/bin/sh

set -e

echo "--- configure ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","send_to":["#core-engineering-infra-monitoring-test"],"max_silence_seconds":60}' \
  localhost:8080/config/alert
echo ""

echo "--- send an alert ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","text":"This is a test. Do not pay attention to me."}' \
  localhost:8080/alert
echo ""

echo "--- wait a little bit ---"
sleep 5

echo "--- mark the alert as fixed by romain ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","username":"romain"}' \
  localhost:8080/alert/fixed_by
echo ""
