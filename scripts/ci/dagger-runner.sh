#!/bin/sh
# dagger-runner.sh — GitLab CI job → Dagger function bridge
#
# This script is the bridge between GitLab CI jobs and Dagger modules.
# Each GitLab CI job that currently runs shell commands will instead
# invoke this script, which delegates to the appropriate Dagger module function.
#
# Environment variables (set by GitLab CI job):
#   DAGGER_MODULE    — Module name (e.g., "sanity", "build", "test", "package", "release")
#   DAGGER_FUNCTION  — Function to call (e.g., "unit-tests", "debian-build", "validate-tag")
#   DAGGER_ARGS      — Additional arguments (e.g., "--distribution=bookworm --tag=octez-v20.0")
#   DAGGER_SOURCE    — Source directory (default: current directory ".")
#
# Dagger Engine connectivity:
#   On GKE, the Dagger Engine runs as a DaemonSet in the "dagger" namespace,
#   exposed via ClusterIP Service "dagger-engine.dagger.svc.cluster.local:1234".
#   The _EXPERIMENTAL_DAGGER_RUNNER_HOST env var is set automatically below
#   when running inside a Kubernetes pod (detected via KUBERNETES_SERVICE_HOST).
#
# Exit codes:
#   Passes through the Dagger CLI exit code directly.
#   0 = success, non-zero = failure from the Dagger function.

set -eu

# Auto-detect Dagger Engine: if running in K8s, connect via cluster Service
if [ -n "${KUBERNETES_SERVICE_HOST:-}" ] && [ -z "${_EXPERIMENTAL_DAGGER_RUNNER_HOST:-}" ]; then
  export _EXPERIMENTAL_DAGGER_RUNNER_HOST="tcp://dagger-engine.dagger.svc.cluster.local:1234"
fi

# Validate required environment variables
if [ -z "${DAGGER_MODULE:-}" ]; then
  echo "ERROR: DAGGER_MODULE is not set"
  echo "Usage: DAGGER_MODULE=<module> DAGGER_FUNCTION=<function> $0"
  exit 1
fi

if [ -z "${DAGGER_FUNCTION:-}" ]; then
  echo "ERROR: DAGGER_FUNCTION is not set"
  echo "Usage: DAGGER_MODULE=<module> DAGGER_FUNCTION=<function> $0"
  exit 1
fi

SOURCE="${DAGGER_SOURCE:-.}"
MODULE_PATH="ci-migration/dagger/${DAGGER_MODULE}"

# Export registry variables for Dagger modules
export CI_REGISTRY="${CI_REGISTRY:-europe-west1-docker.pkg.dev/nl-tezos-ci-experiment/experiment-ci-registry}"
export CI_RELEASE_REGISTRY="${CI_RELEASE_REGISTRY:-europe-west1-docker.pkg.dev/nl-tezos-ci-experiment/experiment-registry}"

echo "=== dagger-runner.sh ==="
echo "  Module:   ${DAGGER_MODULE}"
echo "  Function: ${DAGGER_FUNCTION}"
echo "  Args:     ${DAGGER_ARGS:-<none>}"
echo "  Source:   ${SOURCE}"
echo "  Registry: ${CI_REGISTRY}"
echo "========================"

# shellcheck disable=SC2086
exec dagger call \
  --mod "${MODULE_PATH}" \
  "${DAGGER_FUNCTION}" \
  --source="${SOURCE}" \
  ${DAGGER_ARGS:-}
