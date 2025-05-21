#!/bin/sh

command() {
  image=$1
  curl -X POST "https://hooks.slack.com/triggers/$CONTAINER_SCANNING_SLACK_HOOK" -H "Content-type: application/json" --data "{ \"image\": \"$image\", \"pipeline_url\": \"$CI_PIPELINE_URL/security\"}"
}

command "$@"
