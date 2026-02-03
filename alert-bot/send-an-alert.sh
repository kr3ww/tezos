#!/bin/sh

TEXT="[ \"Pipeline \", { \"url\": \"https://romain.bardou.fr\", \"text\": \"master_branch\" }, \" failed.\" ]"

curl -X POST -H 'Content-type: application/json' -H "Authorization: Bearer $TOKEN" -d \
  '{"alert_id":"master_branch.pipeline.failed","text":'"$TEXT"'}' \
  https://alertbot-sandbox.nomadic-labs.eu/alert
#  http://localhost:8080/alert
