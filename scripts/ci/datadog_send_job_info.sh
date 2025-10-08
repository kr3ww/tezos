#!/bin/sh

iso_to_timestamp() {
  iso_date="$1"
  clean_date="${iso_date%Z}"

  # Try GNU date (Debian, Ubuntu, etc images)
  if date -d "$clean_date" +%s 2> /dev/null; then
    return 0
  fi

  # Try BSD date (macOS)
  # TODO uncomment after testing on homebrew job [oc.install-homebrew-macosx]
  # if date -j -f "%Y-%m-%dT%H:%M:%S" "$clean_date" +%s 2>/dev/null; then
  #     return 0
  # fi

  # Try BusyBox date (Alpine images)
  date -D "%Y-%m-%dT%H:%M:%S" -d "$clean_date" +%s 2> /dev/null
}

if command -v datadog-ci > /dev/null 2>&1; then
  echo "Sending job-level info to Datadog"
  DATADOG_SITE=datadoghq.eu datadog-ci tag --level job --tags pipeline_type:"$PIPELINE_TYPE"
  echo "CI_JOB_STARTED_AT=${CI_JOB_STARTED_AT}"
  JOB_START_TIME=$(iso_to_timestamp "${CI_JOB_STARTED_AT}")
  echo "JOB_START_TIME=${JOB_START_TIME}"
  echo "SCRIPT_STEP_BEGIN=${SCRIPT_STEP_BEGIN}"
  JOB_INIT_STEP_TIME=$((SCRIPT_STEP_BEGIN - JOB_START_TIME))
  echo "JOB_INIT_STEP_TIME=$JOB_INIT_STEP_TIME"
  DATADOG_SITE=datadoghq.eu datadog-ci measure --level job --measures "job_init_time:$JOB_INIT_STEP_TIME"
else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
fi
