#!/bin/sh

curl -X POST "https://hooks.slack.com/triggers/$CONTAINER_SCANNING_SLACK_HOOK" -H ''Content-type: application/json'' --data "{ \"pipeline_url\": \"$CI_PIPELINE_URL\"}"
