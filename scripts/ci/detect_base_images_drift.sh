#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

set -eu

# Detect drift between the [master-ci-images] branch and the [base_images_tag]
# defined in [ci/base_images_version.sh].
#
# The base images consumed by the CI are pinned, in [ci/base_images_version.sh],
# to a tag of the form [master-<short-sha>]. They are (re)built by the
# scheduled [base_images.refresh] pipeline, which runs on the [master-ci-images]
# branch. For the pinned images to keep being refreshed -- and thus not be
# erased by the registry retention policy -- that branch must point at the very
# commit named by [base_images_tag].
#
# This script detects that drift and exits non-zero when it is found, so a job
# in [base_images.refresh] can fail loudly and prompt an update of
# [master-ci-images].
#
# Both sides are read from the remote (not the working tree): the pipeline is
# checked out on [master-ci-images], whose own [ci/base_images_version.sh] carries
# a stale [base_images_tag] that must be ignored.

usage() {
  cat << EOT
Usage: $0

Detect drift between the '${CI_IMAGES_BRANCH}' branch and the base_images_tag
defined in ${VERSION_FILE} on '${DEFAULT_BRANCH}'.

Exit status:
  0  no drift: '${CI_IMAGES_BRANCH}' points at the pinned commit;
  1  drift detected: '${CI_IMAGES_BRANCH}' must be updated;
  2  usage or lookup error.

Environment variables (with defaults):
  ORIGIN              remote to query                    (${ORIGIN})
  DEFAULT_BRANCH      branch holding base_images_tag     (${DEFAULT_BRANCH})
  CI_IMAGES_BRANCH    branch the refresh pipeline runs on (${CI_IMAGES_BRANCH})
EOT
}

ORIGIN="${ORIGIN:-origin}"
DEFAULT_BRANCH="${DEFAULT_BRANCH:-master}"
CI_IMAGES_BRANCH="${CI_IMAGES_BRANCH:-master-ci-images}"
VERSION_FILE="ci/base_images_version.sh"

die() {
  echo "Error: $*" >&2
  exit 2
}

case "${1:-}" in
-h | --help)
  usage
  exit 0
  ;;
"") ;;
*)
  die "unexpected argument '$1'; this script takes none (see --help)."
  ;;
esac

# 1. The commit the pinned base images are built for: the <short-sha> in
#    [base_images_tag=master-<short-sha>] in ci/base_images_version.sh on
#    origin/DEFAULT_BRANCH. Read it from the remote by sourcing that file (the
#    working tree, on master-ci-images, carries a stale value).
#
#    [--depth=1] only under CI (already-shallow checkout): free there and keeps
#    this fetch O(net diff) as master-ci-images lags master; omitted locally to
#    avoid turning a full clone into a shallow one.
# shellcheck disable=SC2086 # intentional word-splitting of the optional flag
git fetch --quiet ${CI:+--depth=1} "$ORIGIN" "$DEFAULT_BRANCH" ||
  die "could not fetch '$DEFAULT_BRANCH' from '$ORIGIN'."

version_file=$(mktemp)
trap 'rm -f "$version_file"' EXIT
git show "FETCH_HEAD:$VERSION_FILE" > "$version_file" 2> /dev/null ||
  die "could not read '$DEFAULT_BRANCH:$VERSION_FILE'."
# shellcheck disable=SC1090 # sourcing the fetched version file (export var=...)
base_images_tag=$(. "$version_file" && printf '%s' "${base_images_tag:-}")
[ -n "$base_images_tag" ] ||
  die "base_images_tag is unset in '$DEFAULT_BRANCH:$VERSION_FILE'."

# Strip the [master-] prefix to obtain the (abbreviated) commit hash.
pinned_short_sha=${base_images_tag#master-}
case "$pinned_short_sha" in
"" | "$base_images_tag")
  die "base_images_tag '$base_images_tag' is not of the form 'master-<sha>'."
  ;;
esac

# 2. The commit the [master-ci-images] branch actually points to.
ci_images_sha=$(git ls-remote "$ORIGIN" "refs/heads/$CI_IMAGES_BRANCH" | cut -f1)
[ -n "$ci_images_sha" ] ||
  die "branch '$CI_IMAGES_BRANCH' not found on '$ORIGIN'."

# 3. Compare. [base_images_tag] holds an abbreviated hash, so match it against
#    the same-length prefix of the branch tip.
ci_images_short_sha=$(printf '%s' "$ci_images_sha" | cut -c "1-${#pinned_short_sha}")

echo "base_images_tag (on $DEFAULT_BRANCH): master-$pinned_short_sha"
echo "$CI_IMAGES_BRANCH tip:              $ci_images_sha"

if [ "$ci_images_short_sha" = "$pinned_short_sha" ]; then
  echo "OK: '$CI_IMAGES_BRANCH' is in sync with base_images_tag."
  exit 0
fi

cat >&2 << EOT

Drift detected: base_images_tag points at commit '$pinned_short_sha' but
'$CI_IMAGES_BRANCH' points at '$ci_images_short_sha'.

The base images consumed by the CI are pinned to 'master-$pinned_short_sha',
but the '$CI_IMAGES_BRANCH' branch -- on which the scheduled
[base_images.refresh] pipeline runs -- points elsewhere. The refresh pipeline
is therefore not rebuilding those images, which will be erased once the
registry retention period elapses.

To fix, move '$CI_IMAGES_BRANCH' to the commit named by base_images_tag:

  git push $ORIGIN <commit '$pinned_short_sha'>:refs/heads/$CI_IMAGES_BRANCH

If that push is rejected as non-fast-forward (a sideways or backwards drift, or
branch protection on '$CI_IMAGES_BRANCH'), force-push the intended commit and/or
adjust the branch's protection settings.

EOT
exit 1
