#!/bin/sh

curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","send_to":["U087414QRMJ"],"cooldown":{"seconds":4}}' \
  http://alertbot-sandbox.nomadic-labs.eu/config/alert
#  http://localhost:8080/config/alert
