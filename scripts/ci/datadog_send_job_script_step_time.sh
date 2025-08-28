#!/bin/sh

# Printed even if datadog-ci not installed

SCRIPT_STEP_END=$(date +%s)
SCRIPT_STEP_TIME=$((SCRIPT_STEP_END - SCRIPT_STEP_BEGIN))
echo "SCRIPT_STEP_BEGIN=$SCRIPT_STEP_BEGIN"
echo "SCRIPT_STEP_END=$SCRIPT_STEP_END"
echo "SCRIPT_STEP_TIME=$SCRIPT_STEP_TIME"

if command -v datadog-ci > /dev/null 2>&1; then
  echo "Sending job-level info to Datadog"
  DATADOG_SITE=datadoghq.eu datadog-ci tag --level job --tags script_step_time:"$SCRIPT_STEP_TIME"
else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
fi
