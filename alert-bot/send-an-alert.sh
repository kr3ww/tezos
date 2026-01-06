#!/bin/sh

curl -X POST -H 'Content-type: application/json' -d \
  '{"alert_id":"test-alert","text":"'"$1"'"}' \
  http://alertbot-sandbox.nomadic-labs.eu/alert
#  http://localhost:8080/alert
