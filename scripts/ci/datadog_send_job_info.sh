#!/bin/sh

if command -v datadog-ci > /dev/null 2>&1; then
  CI_MERGE_REQUEST_IID="${CI_MERGE_REQUEST_IID:-none}"
  echo "Sending job-level info to Datadog"
  echo "- pipeline type: ${PIPELINE_TYPE}"
  echo "- MR: ${CI_MERGE_REQUEST_IID:-}"
  DATADOG_SITE=datadoghq.eu datadog-ci tag --level job --tags pipeline_type:"$PIPELINE_TYPE" --tags mr_number:"$CI_MERGE_REQUEST_IID"
  # child pipeline -- TEMP do that only for child pipelines
  #shellcheck disable=SC3010
  if [[ -v CI_PARENT_PIPELINE_ID ]]; then
    echo "Datadog: Sending parent pipeline information: ${CI_PARENT_PIPELINE_ID}"
    DATADOG_SITE=datadoghq.eu datadog-ci tag --level pipeline --tags parent_pipeline_type:"$CI_PARENT_PIPELINE_ID"
  fi

else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
fi
