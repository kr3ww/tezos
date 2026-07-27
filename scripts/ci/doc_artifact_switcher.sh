#!/bin/sh

# Generates docs/_build/switcher.json for documentation builds that are
# reviewed through the GitLab artifact browser (merge request pipelines).
#
# The pages of such builds bake OCTEZ_DOCS_SWITCHER_URL, which points to
# this very file inside the job's own artifacts (same origin as the pages,
# so the browser can fetch it without any CORS configuration). This makes
# the version dropdown work in the artifact preview: it lists this build
# and the trees of the production website.
#
# The production documentation website does not use this script: its
# switcher.json is generated from versions.json by
# scripts/ci/doc_publish.sh. See docs/conf.py for the version naming
# scheme.

set -eu

# Base URL of this job's artifacts, as served by the GitLab artifact
# browser, e.g. https://tezos.gitlab.io/-/tezos/-/jobs/123/artifacts/docs/_build
artifact_base="https://${CI_PROJECT_NAMESPACE}.gitlab.io/-/${CI_PROJECT_NAME}/-/jobs/${CI_JOB_ID}/artifacts/docs/_build"

# Must match the version stamped into the pages by docs/conf.py
# (CI_COMMIT_REF_NAME for branch builds), so that the dropdown highlights
# this build as the current version.
branch="${CI_COMMIT_REF_NAME}"

# Link the master entry to the latest master documentation. Preferred
# target: the documentation website (docs/master/ is refreshed by the
# scheduled documentation.update pipeline, so it is always the latest).
# Until that tree exists (the website only becomes multi-version with the
# first update run after this code reaches master), fall back to the most
# recent master documentation artifact (the scheduled documentation
# pipelines build one at least daily). The stable "latest artifact by ref"
# GitLab URL cannot be used for that: it only resolves when the job belongs
# to the very latest successful pipeline of the ref, and most master
# pipelines do not build the documentation. Resolve the job id through the
# API instead.
# -L: the website CDN redirects /index.html to the directory URL; without
# following the redirect, curl -f would treat the 302 as success even when
# the tree does not exist (the final status is then 403).
master_url="https://octez.tezos.com/docs/master/"
if curl -sfL -o /dev/null "${master_url}index.html"; then
  echo "master entry: the documentation website serves docs/master/, linking there"
else
  api="${CI_API_V4_URL:-https://gitlab.com/api/v4}/projects/${CI_PROJECT_ID}"
  # python3 rather than curl + jq: the jobs query needs a scope[]=success
  # parameter, and brackets in a URL trigger curl's URL globbing (silent
  # failure with -f). urllib takes the percent-encoded URL as is.
  job_id=$(
    python3 - "${api}" << 'EOF' || true
import json
import sys
import urllib.request


def get(url):
    with urllib.request.urlopen(url, timeout=30) as response:
        return json.load(response)


api = sys.argv[1]
pipelines = get(
    api + "/pipelines?ref=master&source=schedule&status=success&per_page=50"
)
for pipeline in pipelines:
    jobs = get(
        api
        + "/pipelines/%d/jobs?scope%%5B%%5D=success&per_page=100"
        % pipeline["id"]
    )
    for job in jobs:
        if job["name"] == "documentation.build_all":
            print(job["id"])
            raise SystemExit
EOF
  )
  if [ -n "${job_id}" ]; then
    master_url="https://${CI_PROJECT_NAMESPACE}.gitlab.io/-/${CI_PROJECT_NAME}/-/jobs/${job_id}/artifacts/docs/_build/index.html"
    echo "master entry: resolved to the latest master documentation artifact (job ${job_id})"
  else
    echo "WARNING: master entry: no recent master documentation build found, falling back to ${master_url} (which may not exist yet)"
  fi
fi

cat > docs/_build/switcher.json << EOF
[
  {
    "name": "this build (${branch})",
    "version": "${branch}",
    "url": "${artifact_base}/"
  },
  {
    "name": "master (development)",
    "version": "master",
    "url": "${master_url}"
  },
  {
    "name": "latest release",
    "version": "latest",
    "url": "https://octez.tezos.com/docs/",
    "preferred": true
  }
]
EOF

echo "switcher.json generated for the artifact preview (${artifact_base})"
