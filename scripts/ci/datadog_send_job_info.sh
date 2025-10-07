#!/bin/sh

if command -v datadog-ci > /dev/null 2>&1; then
  echo "Sending job-level info to Datadog"
  DATADOG_SITE=datadoghq.eu datadog-ci tag --level job --tags pipeline_type:"$PIPELINE_TYPE"
  echo "CI_JOB_STARTED_AT=${CI_JOB_STARTED_AT}"
  echo "date --version"
  date --version
  JOB_START_TIME=$(date -d "$CI_JOB_STARTED_AT" +%s)
  echo "JOB_START_TIME=${JOB_START_TIME}"
  echo "SCRIPT_STEP_BEGIN=${SCRIPT_STEP_BEGIN}"
  JOB_INIT_STEP_TIME=$((SCRIPT_STEP_BEGIN - JOB_START_TIME))
  echo "JOB_INIT_STEP_TIME=$JOB_INIT_STEP_TIME"
else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
fi
