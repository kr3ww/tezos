#!/bin/sh

set -eu

# Default values (can be overridden by env vars)
CI_PROJECT_NAMESPACE="${CI_PROJECT_NAMESPACE:-tezos}"
BRANCH="${BRANCH:-$(git rev-parse --abbrev-ref HEAD)}"
PROJECT_ID="${PROJECT_ID:-3836952}"
TZ_SCHEDULE_KIND="${TZ_SCHEDULE_KIND:-EXTENDED_TESTS}"
PIPELINE_SOURCE=""

# Function to display help message
show_help() {
  cat << EOF
Usage: $(basename "$0") [options]

Options:
  --project-namespace <namespace>  Specify the project namespace (default: tezos)
  --branch <branch>                Specify the branch to run the pipeline on (default: current branch)
  --schedule-kind <kind>           Specify the schedule kind (only used for scheduled pipelines)
  --project-id <id>                Specify the project ID (default: 3836952 (tezos/tezos)) - 9687748 if you want to point to (nomadic-labs/tezos)
  --pipeline-source <source>       Specify the pipeline source (push, schedule, merge_request_event)
  --help                           Show this help message and exit

Examples:
  # Run a scheduled pipeline
  $(basename "$0") --pipeline-source schedule --schedule-kind EXTENDED_TESTS

  # Run a merge request pipeline
  $(basename "$0") --pipeline-source merge_request_event

  # Run a push pipeline on the master branch
  $(basename "$0") --pipeline-source push

Available TZ_SCHEDULE_KIND values (only used for scheduled pipelines):
  - EXTENDED_TESTS (by default)
  - EXTENDED_RPC_TESTS
  - EXTENDED_VALIDATION_TESTS
  - TEST_RELEASE
  - CONTAINER_SCANNING_MASTER
  - CONTAINER_SCANNING_OCTEZ_RELEASES
  - CONTAINER_SCANNING_EVM_NODE_RELEASES

Environment Variables can be set instead of using arguments:
  - CI_PROJECT_NAMESPACE
  - BRANCH
  - TZ_SCHEDULE_KIND
  - PROJECT_ID
  - PIPELINE_SOURCE
EOF
}

# Parse command-line arguments
while [ "$#" -gt 0 ]; do
  case "$1" in
    --help)
      show_help
      exit 0
      ;;
    --project-namespace)
      CI_PROJECT_NAMESPACE="$2"
      shift 2
      ;;
    --branch)
      BRANCH="$2"
      shift 2
      ;;
    --schedule-kind)
      TZ_SCHEDULE_KIND="$2"
      shift 2
      ;;
    --project-id)
      PROJECT_ID="$2"
      shift 2
      ;;
    --pipeline-source)
      PIPELINE_SOURCE="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1"
      show_help
      exit 1
      ;;
  esac
done

# Ensure PIPELINE_SOURCE is specified
if [ -z "$PIPELINE_SOURCE" ]; then
  echo "Error: --pipeline-source is required."
  show_help
  exit 1
fi

# Construct JSON payload
DATA='{"ref":"'"$BRANCH"'","variables":[{"key":"CI_PIPELINE_SOURCE","value":"'"$PIPELINE_SOURCE"'" },{"key":"CI_PROJECT_NAMESPACE","value":"'"$CI_PROJECT_NAMESPACE"'"}'

if [ "$PIPELINE_SOURCE" = "schedule" ]; then
  DATA+=', {"key":"TZ_SCHEDULE_KIND","value":"'"$TZ_SCHEDULE_KIND"'"}'
fi

if [ "$PIPELINE_SOURCE" = "push" ]; then
  DATA+=', {"key":"CI_COMMIT_BRANCH","value":"master"}'
fi

DATA+=']}'

# Display execution details
cat << EOF
Will run a pipeline for:

  CI_PROJECT_NAMESPACE  = $CI_PROJECT_NAMESPACE
  BRANCH                = $BRANCH
  PIPELINE_SOURCE       = $PIPELINE_SOURCE
  PROJECT_ID            = $PROJECT_ID
EOF

if [ "$PIPELINE_SOURCE" = "schedule" ]; then
  echo "  TZ_SCHEDULE_KIND      = $TZ_SCHEDULE_KIND"
fi

# Ask for GitLab API token if not set
if [ -z "${GITLAB_PRIVATE_TOKEN:-}" ]; then
  stty -echo
  printf "Confirm by entering your GitLab API token: "
  read -r GITLAB_PRIVATE_TOKEN
  stty echo
  printf "\n"
fi

# Trigger GitLab pipeline
RESPONSE="$(curl --silent --request POST \
  --header 'Content-Type: application/json' \
  --header "Private-Token: $GITLAB_PRIVATE_TOKEN" \
  --data "$DATA" \
  "https://gitlab.com/api/v4/projects/$PROJECT_ID/pipeline")"

# Process response
if ! command -v jq > /dev/null 2>&1; then
  echo "\nGitLab's response:\n$RESPONSE\nTip: Install jq to improve readability."
elif [ "$(echo "$RESPONSE" | jq 'has("web_url")')" != "true" ]; then
  echo "\nGitLab's response:\n$RESPONSE\nFailed to find web_url in response; the pipeline was probably not created."
else
  ID="$(echo "$RESPONSE" | jq -r ".id")"
  URL="$(echo "$RESPONSE" | jq -r ".web_url")"
  echo "\nCreated pipeline $ID at: $URL"
fi
