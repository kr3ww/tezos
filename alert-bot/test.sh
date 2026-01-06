#!/bin/sh

set -e

echo "DISABLED"
exit 0

echo "--- configure ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"oops","send_to":["#alert"],"max_silence_seconds":0.5}' \
  localhost:8080/config/alert
echo ""

echo "--- send an alert ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"oops","text":"aie"}' \
  localhost:8080/alert
echo ""

echo "--- get list of alerts ---"
curl localhost:8080/alert
echo ""

echo "--- wait a little bit ---"
sleep 1

echo "--- get list of alerts ---"
curl localhost:8080/alert
echo ""

echo "--- send an alert ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"oops","text":"aie"}' \
  localhost:8080/alert
echo ""

echo "--- get list of alerts ---"
curl localhost:8080/alert
echo ""

echo "--- mark the alert as fixed by romain ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"oops","username":"romain"}' \
  localhost:8080/alert/fixed_by
echo ""

echo "--- get list of alerts ---"
curl localhost:8080/alert
echo ""

echo "--- mark the alert as also fixed by bruno ---"
curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"oops","username":"bruno"}' \
  localhost:8080/alert/fixed_by
echo ""

echo "--- get list of alerts ---"
curl localhost:8080/alert
echo ""

echo "--- wait a little bit ---"
sleep 1

echo "--- get list of alerts ---"
curl localhost:8080/alert
echo ""
