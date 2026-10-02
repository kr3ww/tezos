#!/bin/sh

# Authenticate gcloud/gsutil against the GCS buckets used by the packaging
# jobs. Three cases, in order:
#
# - protected refs: the protected service account, from the protected CI
#   variable GCP_PROTECTED_SERVICE_ACCOUNT (base64 of its JSON key);
# - GCP_LINUX_REPO_READER_SA set: a service account that can only read the
#   tezos-linux-repo bucket (base64 of its JSON key). Meant for runners that
#   have no GCP identity of their own, i.e. the GitLab SaaS macOS runners of
#   the Homebrew jobs, since the bucket is not publicly readable (#8407). The
#   variable is unprotected and scoped to the environment of those jobs;
# - otherwise nothing: on our GKE runners gcloud and gsutil pick up the
#   cluster's service account from the metadata server.

if [ "$CI_COMMIT_REF_PROTECTED" = "true" ]; then
  echo "### Logging into protected repo ..."
  echo "${GCP_PROTECTED_SERVICE_ACCOUNT}" | base64 -d > protected_sa.json
  gcloud auth activate-service-account --key-file=protected_sa.json
elif [ -n "${GCP_LINUX_REPO_READER_SA:-}" ]; then
  echo "### Logging into standard repo with the read-only service account ..."
  if ! command -v gcloud > /dev/null 2>&1; then
    echo "gcloud is required to use GCP_LINUX_REPO_READER_SA but is not installed" >&2
    exit 1
  fi
  echo "${GCP_LINUX_REPO_READER_SA}" | base64 -d > reader_sa.json
  gcloud auth activate-service-account --key-file=reader_sa.json
  rm -f reader_sa.json
else
  echo "### Logging into standard repo ..."
  # Nothing to do
fi
