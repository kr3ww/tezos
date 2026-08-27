#!/usr/bin/env bash

# Publishes the Octez documentation website to S3 / CloudFront.
#
# The documentation website is multi-version:
#   docs/               the latest stable release (default shown to users)
#   docs/master/        built from the master branch
#   docs/vX/            per-major archive, updated in place by minor releases
#   docs/vX.Y-rcN/      (and -betaN) prerelease documentation
#   docs/switcher.json  feeds the version dropdown of the website
# This layout must stay in sync with docs/conf.py and the generate-switcher
# command of release_site/src/version_manager.ml.
#
# Usage: doc_publish.sh <master|release>
#
#   master:  publish docs/_build to docs/master/ and refresh switcher.json.
#            Optionally push the _redirects file to <namespace>.gitlab.io
#            (see PUSH_GITLAB_REDIRECTS below). Must run on the master branch.
#
#   release: publish docs/_build to the documentation tree of the release
#            tag (CI_COMMIT_TAG). If the tag is the latest stable release
#            according to versions.json, also promote it to the docs/ root.
#            Refresh switcher.json. Must run on a release tag pipeline,
#            after the release assets (and thus versions.json) have been
#            deployed by scripts/releases/deploy-release-page-assets.sh.
#
# Environment:
#   DOCS_S3_BUCKET        target S3 bucket (required),
#                         e.g. site-prod.octez.tezos.com
#   DOCS_DISTRIBUTION_ID  CloudFront distribution to invalidate (required)
#   VERSIONS_S3_PATH      S3 path containing versions.json (required),
#                         e.g. site-prod.octez.tezos.com/releases
#   DOCS_URL              public base URL of the website (required),
#                         e.g. https://octez.tezos.com
#   PUSH_GITLAB_REDIRECTS 'true' to push _redirects to gitlab.io
#                         (master mode only; requires an SSH key)

set -eu
set -x

cd "${CI_PROJECT_DIR}" || exit 1

mode="${1:?Usage: doc_publish.sh <master|release>}"

: "${DOCS_S3_BUCKET:?DOCS_S3_BUCKET is not set}"
: "${DOCS_DISTRIBUTION_ID:?DOCS_DISTRIBUTION_ID is not set}"
: "${VERSIONS_S3_PATH:?VERSIONS_S3_PATH is not set}"
: "${DOCS_URL:?DOCS_URL is not set}"

if [ -z "${AWS_ACCESS_KEY_ID:-}" ] || [ -z "${AWS_SECRET_ACCESS_KEY:-}" ]; then
  echo "The AWS credentials are not found. Make sure AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY are set."
  exit 1
fi

# Install the S3 CLI; credentials are set via the AWS_ACCESS_KEY_ID and
# AWS_SECRET_ACCESS_KEY environment variables in CI.
command -v aws > /dev/null || sudo apk add aws-cli
aws configure set retry_mode standard
aws configure set max_attempts 5
aws configure set s3.max_concurrent_requests 50

dune build release_site/src/
VM="_build/default/release_site/src/version_manager.exe"
# Explicit so the fallback below writes the file the tool actually reads.
versions_file="versions.json"

# List of CloudFront paths to invalidate, filled by the publication steps
# below and invalidated in one call at the end.
invalidation_paths=()

# list_tree <prefix>: the objects under docs/<prefix>, one per line, or
# nothing if there are none (an empty listing exits non-zero too).
list_tree() {
  aws s3 ls "s3://${DOCS_S3_BUCKET}/docs/$1" --recursive || true
}

# publish_tree <tree>: sync the built documentation to docs/<tree>/.
# publish_tree "": sync it to the docs/ root, preserving the version trees
# and switcher.json that live next to the root documentation.
publish_tree() {
  local tree="$1"
  if [ -n "${tree}" ]; then
    aws s3 sync docs/_build/ "s3://${DOCS_S3_BUCKET}/docs/${tree}" \
      --delete --only-show-errors
    invalidation_paths+=("/docs/${tree}/*")
  else
    # The root sync must not delete the sibling version trees. The
    # --exclude patterns protect them from --delete; the listing guard
    # below turns any regression of this protection into a loud job
    # failure. Note: the v[0-9]* pattern assumes the documentation
    # build produces no top-level file or directory named v<digit>...
    master_before=$(list_tree "master/")
    [ -n "${master_before}" ] ||
      echo "WARNING: docs/master/ lists no object; the guard below cannot detect its deletion."
    aws s3 sync docs/_build/ "s3://${DOCS_S3_BUCKET}/docs" \
      --delete --only-show-errors \
      --exclude "master/*" \
      --exclude "v[0-9]*" \
      --exclude "switcher.json" \
      --exclude "llms.txt"
    if [ "${master_before}" != "$(list_tree "master/")" ]; then
      echo "ERROR: the docs/ root sync modified the docs/master/ tree."
      echo "The --exclude protections of publish_tree are broken; fix them" \
        "and re-publish the master documentation."
      exit 1
    fi
    invalidation_paths+=("/docs/*")
  fi
}

# refresh_switcher: regenerate switcher.json from the published versions.json
# and upload it. Versions whose documentation tree does not exist in the
# bucket are dropped (--check-bucket), so the dropdown never points to a
# missing tree.
refresh_switcher() {
  if ! $VM --file "${versions_file}" download --path "${VERSIONS_S3_PATH}"; then
    # Tolerate a missing versions.json (e.g. a staging bucket that has no
    # release assets yet): the switcher then only lists master.
    echo "WARNING: could not download versions.json from ${VERSIONS_S3_PATH}; generating a master-only switcher.json."
    echo "[]" > "${versions_file}"
  fi
  $VM --file "${versions_file}" generate-switcher \
    --base-url "${DOCS_URL}/docs" \
    --check-bucket "${DOCS_S3_BUCKET}/docs" \
    --output switcher.json
  aws s3 cp switcher.json "s3://${DOCS_S3_BUCKET}/docs/switcher.json" \
    --cache-control "max-age=300, must-revalidate"
  invalidation_paths+=("/docs/switcher.json")
}

# smoke_check <url>: check that <url> answers 200 through the CDN,
# retrying to leave the CloudFront invalidation some time to propagate.
smoke_check() {
  local url="$1"
  for _ in 1 2 3 4 5; do
    if curl -fsSL -o /dev/null "${url}"; then
      echo "Smoke check OK: ${url}"
      return 0
    fi
    sleep 15
  done
  echo "ERROR: smoke check failed: ${url} does not answer 200."
  exit 1
}

case "${mode}" in
master)
  if [ "${CI_COMMIT_REF_NAME}" != "master" ]; then
    echo "Skip pushing documentation. Only pushing for real master"
    exit 0
  fi

  publish_tree "master"

  # The LLM-oriented dumps are published from the master build only, at the
  # site root and at the docs/ root (not per version tree).
  aws s3 cp docs/_build/_static/llms.txt \
    "s3://${DOCS_S3_BUCKET}/llms.txt" --only-show-errors
  aws s3 cp docs/_build/_static/llms.txt \
    "s3://${DOCS_S3_BUCKET}/docs/llms.txt" --only-show-errors
  aws s3 cp docs/_build/octezdoc.txt \
    "s3://${DOCS_S3_BUCKET}/llms-full.txt" --only-show-errors
  invalidation_paths+=("/llms.txt" "/docs/llms.txt" "/llms-full.txt")

  refresh_switcher
  aws cloudfront create-invalidation \
    --distribution-id "${DOCS_DISTRIBUTION_ID}" \
    --paths "${invalidation_paths[@]}"
  smoke_check "${DOCS_URL}/docs/master/index.html"

  if [ "${PUSH_GITLAB_REDIRECTS:-false}" = "true" ]; then
    # we publish to gitlab.io only file _redirects:
    git clone --depth 5 git@gitlab.com:"${CI_PROJECT_NAMESPACE}"/"${CI_PROJECT_NAMESPACE}".gitlab.io gitlab.io
    cp docs/_build/_redirects gitlab.io/public/
    cd gitlab.io || exit 2

    if [ -z "$(git status -s)" ]; then
      echo "Nothing to commit!"
    else
      git add public
      git commit -m "Import doc of ${CI_PROJECT_NAMESPACE}/${CI_PROJECT_NAME}:${CI_COMMIT_SHA}"
      git push origin master
    fi
  fi
  ;;

release)
  if [ -z "${CI_COMMIT_TAG:-}" ]; then
    echo "CI_COMMIT_TAG is not set; the release mode must run on a release-tag pipeline."
    exit 1
  fi

  # Initialize the octez release variables ([gitlab_release],
  # [gitlab_release_major_version], [gitlab_release_minor_version],
  # [gitlab_release_rc_version], [gitlab_release_beta_version]).
  # shellcheck source=./scripts/releases/octez-release.sh
  . ./scripts/releases/octez-release.sh

  if [ -z "${gitlab_release}" ]; then
    echo "This is not an Octez release. No documentation will be published."
    exit 0
  fi

  # Documentation tree of this release; must stay in sync with docs/conf.py
  # and version_manager.ml (docs_tree).
  if [ -n "${gitlab_release_rc_version}" ]; then
    tree="v${gitlab_release_major_version}.${gitlab_release_minor_version}-rc${gitlab_release_rc_version}"
  elif [ -n "${gitlab_release_beta_version}" ]; then
    tree="v${gitlab_release_major_version}.${gitlab_release_minor_version}-beta${gitlab_release_beta_version}"
  else
    tree="v${gitlab_release_major_version}"
  fi

  publish_tree "${tree}"

  # Promote this release to the docs/ root if versions.json (deployed
  # beforehand by deploy-release-page-assets.sh) marks it as the latest
  # stable release. versions.json is read from S3 directly, bypassing the
  # CDN cache.
  $VM --file "${versions_file}" download --path "${VERSIONS_S3_PATH}"
  latest="$($VM --file "${versions_file}" get-latest || true)"
  this_version="v${gitlab_release_major_version}.${gitlab_release_minor_version}"
  if [ -z "${gitlab_release_rc_version}" ] &&
    [ -z "${gitlab_release_beta_version}" ] &&
    [ "${latest}" = "${this_version}" ]; then
    echo "${this_version} is the latest stable release: promoting it to the docs/ root."
    publish_tree ""
  else
    echo "${this_version} is not the latest stable release (latest: '${latest}'): not promoting it to the docs/ root."
  fi

  refresh_switcher
  aws cloudfront create-invalidation \
    --distribution-id "${DOCS_DISTRIBUTION_ID}" \
    --paths "${invalidation_paths[@]}"
  smoke_check "${DOCS_URL}/docs/${tree}/index.html"
  ;;

*)
  echo "Unknown mode: ${mode}. Usage: doc_publish.sh <master|release>"
  exit 1
  ;;
esac
