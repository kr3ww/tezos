#!/bin/sh

# Generates docs/_build/switcher.json for documentation builds that are
# reviewed through the GitLab artifact browser (merge request pipelines).
#
# The pages of such builds bake OCTEZ_DOCS_SWITCHER_URL, which points to
# this very file inside the job's own artifacts. Being same-origin with the
# pages, the browser fetches it without any CORS configuration, so the
# version dropdown works in the preview. It lists this build, the latest
# master documentation and the documentation website root.
#
# The production website does not use this script: its switcher.json is
# generated from versions.json by scripts/ci/doc_publish.sh. See
# docs/conf.py for the version naming scheme.

set -eu

# This job's artifacts, as served by the GitLab artifact browser.
artifact_base="https://${CI_PROJECT_NAMESPACE}.gitlab.io/-/${CI_PROJECT_NAME}/-/jobs/${CI_JOB_ID}/artifacts/docs/_build"

# Must match the version stamped into the pages by docs/conf.py, so that
# the dropdown highlights this build as the current version.
branch="${CI_COMMIT_REF_NAME}"

# Print the job id of the most recent master documentation build (scheduled
# master pipelines build one at least daily); fail if none is found.
# The stable "latest artifact by ref" URL is not usable instead: it only
# resolves when the job belongs to the very latest successful pipeline of
# the ref, and most master pipelines do not build the documentation.
resolve_master_job_id() {
  api="${CI_API_V4_URL:-https://gitlab.com/api/v4}/projects/${CI_PROJECT_ID}"
  for pipeline in $(curl -sf --max-time 15 "${api}/pipelines?ref=master&source=schedule&status=success&per_page=50" | jq -r '.[].id'); do
    # -g: the brackets of scope[] must not be taken as a curl glob.
    job_id=$(curl -gsf --max-time 15 "${api}/pipelines/${pipeline}/jobs?scope[]=success&per_page=100" |
      jq -r '[.[] | select(.name == "documentation.build_all")][0].id // empty')
    if [ -n "${job_id}" ]; then
      echo "${job_id}"
      return 0
    fi
  done
  return 1
}

# Link the master entry to the latest master documentation: the website's
# docs/master/ tree when it exists (its content is refreshed in place by
# the scheduled documentation.update pipeline), with a fallback to the most
# recent master documentation artifact until the website becomes
# multi-version and that tree appears.
# -L: the website CDN answers .../index.html with a 302 to the directory
# URL and 403 for missing keys, so only the status after the redirect tells
# whether the tree exists.
master_url="https://octez.tezos.com/docs/master/"
if curl -sfL -o /dev/null "${master_url}index.html"; then
  echo "master entry: the documentation website serves docs/master/, linking there"
elif job_id=$(resolve_master_job_id); then
  master_url="https://${CI_PROJECT_NAMESPACE}.gitlab.io/-/${CI_PROJECT_NAME}/-/jobs/${job_id}/artifacts/docs/_build/index.html"
  echo "master entry: resolved to the latest master documentation artifact (job ${job_id})"
else
  echo "WARNING: master entry: no recent master documentation build found, falling back to ${master_url} (which may not exist yet)"
fi

# Building the file with jq (rather than a heredoc) guarantees the output
# is valid JSON whatever the interpolated values contain (branch names may
# legally contain double quotes).
jq -n \
  --arg branch "${branch}" \
  --arg build_url "${artifact_base}/" \
  --arg master_url "${master_url}" \
  '[
    {name: "this build (\($branch))", version: $branch, url: $build_url},
    {name: "master (development)", version: "master", url: $master_url},
    {name: "latest release", version: "latest",
     url: "https://octez.tezos.com/docs/", preferred: true}
  ]' > docs/_build/switcher.json

echo "switcher.json generated for the artifact preview (${artifact_base})"
