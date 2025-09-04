#!/bin/sh

# Usage:
#   ./trace_wrapper.sh "echo Hello && sleep 1 && echo Done" "My Span Name" "key1:value1,key2:value2"

# --- INPUT ARGUMENTS ---
COMMANDS="$1"
SPAN_NAME="${2:-My Build Step}"
TAGS="${3:-stage:script}"

# --- VALIDATION ---
if [ -z "$COMMANDS" ]; then
  echo "❌ Error: No command sequence provided."
  echo "Usage: $0 \"<commands>\" [span_name] [tags]"
  exit 1
fi

# silence annoying warning in datadog-ci
export NODE_OPTIONS="--no-deprecation"

if command -v datadog-ci > /dev/null 2>&1; then
  #export DD_API_KEY="$DATADOG_API_KEY"
  export DD_SITE="datadoghq.eu"
  export DD_ENV="staging"

  datadog-ci trace \
    --name="test" \
    --tags="env:${DD_ENV},project:${CI_PROJECT_NAME}" -- "echo \"Hello World\" && sleep 10"

  datadog-ci trace --name "Say Hello" --tags key1:value1 --tags key2:value2 --measures key3:3.5 --measures key4:8 -- "echo \"Hello World\" && sleep 10"

  datadog-ci trace --help

  set -x
  echo "Sending script trace to Datadog"
  export DD_ENV=ci
  export DD_SERVICE=scripts
  export DATADOG_SITE=datadoghq.eu
  DEBUG="datadog-ci*" datadog-ci trace --name "Test Step" -- echo "Hello"
  datadog-ci trace --name "$SPAN_NAME" --tags "ci.job.id:$CI_JOB_ID" --tags "$TAGS" --tags pipeline_type:"$PIPELINE_TYPE" --tags "env:ci-scripts" -- /bin/sh -c "
  set -e
  $COMMANDS
"
else
  echo "'datadog-ci' not installed, no job info sent to Datadog"
  set -e
  $COMMANDS
fi
