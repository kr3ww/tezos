#!/bin/sh

# Sourced by every Docker distribution entry point that talks to a registry.
#
# The runner-provided DOCKER_AUTH_CONFIG carries its own, read-only,
# registry.gitlab.com credential, and that credential takes precedence over the
# job token docker_registry_auth.sh logged in with. Any pull or push against
# the project's own registry is then denied, even though the login succeeded
# and the job token does hold push scope. Dropping it makes auth come from
# ~/.docker/config.json, which holds a push-capable credential for every
# registry involved.
#
# This file must be SOURCED, not executed: unsetting a variable in a child
# process has no effect on the caller. That is also why the unset cannot live
# in docker_registry_auth.sh, which performs the logins but is executed by
# docker_initialize.sh -- and why it cannot live in a single entry point
# either, since the jobs have several (the build jobs run docker_release.sh,
# the merge job runs docker_merge_manifests.sh, the promote job runs
# docker-promote.sh, and none of them calls the others).
#
# Confined to the opt-in case: without it the usual single-registry path keeps
# authenticating exactly as it does today.
if [ "${DOCKER_PUSH_TO_GITLAB_REGISTRY:-}" = 'true' ]; then
  unset DOCKER_AUTH_CONFIG
fi
