#!/bin/sh

if command -v datadog-ci > /dev/null 2>&1; then
  echo "Sending job-level info to Datadog"
  DATADOG_SITE=datadoghq.eu datadog-ci tag --level job --tags pipeline_type:"$PIPELINE_TYPE"
  JOB_INIT_TIME=$(date -d "$CI_JOB_STARTED_AT" +%s)
  SCRIPT_INIT_TIME=$((SCRIPT_STEP_BEGIN - JOB_INIT_TIME))
  echo "SCRIPT_INIT_TIME=$SCRIPT_INIT_TIME"
else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
fi
