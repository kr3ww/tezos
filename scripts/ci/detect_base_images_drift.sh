#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

set -eu

# Detect drift between the [base_images_tag] pinned in [ci/ci_version.sh]
# and the commit the [master-ci-images] branch points to.
#
# The base images consumed by the CI are pinned, in [ci/ci_version.sh],
# to a tag of the form [master-<short-sha>]. They are (re)built on the
# [master-ci-images] branch. For the pinned images to keep being refreshed --
# and thus not be erased by the registry retention policy -- that branch must
# point at the very commit named by [base_images_tag].
#
# This job runs in [base_images.daily] (see [ci/lib_tezos_ci_jobs/base_images.ml]),
# which runs on both [master] and the CI-images branch. Only on [master] is
# [ci/ci_version.sh] in the checkout authoritative, so the script returns early
# anywhere else; there, we read the pinned tag straight from the working tree
# and only look up the [master-ci-images] commit with [git ls-remote] (no fetch
# of branch content).

ORIGIN="${ORIGIN:-origin}"
VERSION_FILE="ci/ci_version.sh"

usage() {
  cat << EOT
Usage: $0 <ci-images-branch>

Detect drift between base_images_tag (in ${VERSION_FILE}, from the checkout)
and <ci-images-branch> -- the branch the base images are (re)built on, e.g.
master-ci-images. Passed as an argument so the check can be reused for other
branches.

Exit status:
  0  no drift: <ci-images-branch> points at the pinned commit;
  1  drift detected: <ci-images-branch> must be updated;
  2  usage or lookup error.

Environment variables (with defaults):
  ORIGIN   remote to query   (${ORIGIN})
EOT
}

die() {
  echo "Error: $*" >&2
  exit 2
}

case "${1:-}" in
-h | --help)
  usage
  exit 0
  ;;
"")
  die "missing argument: the branch to compare against (e.g. master-ci-images); see --help."
  ;;
esac
CI_IMAGES_BRANCH="$1"
shift
[ "$#" -eq 0 ] ||
  die "unexpected extra argument(s): $*; expected only <ci-images-branch> (see --help)."

# [base_images.daily] also runs on the CI-images branch, where VERSION_FILE is a
# stale copy of master's and would compare against itself. Outside the CI
# CI_COMMIT_REF_NAME is unset, and the check runs as asked.
if [ -n "${CI_COMMIT_REF_NAME:-}" ] && [ "$CI_COMMIT_REF_NAME" != "master" ]; then
  echo "Skipping: base_images_tag is authoritative only on 'master', and this"
  echo "pipeline runs on '$CI_COMMIT_REF_NAME'."
  exit 0
fi

# 1. The commit the pinned base images are built for: the <short-sha> in
#    [base_images_tag=master-<short-sha>] in [ci/ci_version.sh]. Read
#    it straight from the checkout (guarded above to [master], where the file
#    is authoritative).
[ -f "$VERSION_FILE" ] ||
  die "'$VERSION_FILE' not found; this job must run with the repository checked out."
# shellcheck disable=SC1090 # sourcing the version file (export base_images_tag=...)
base_images_tag=$(. "./$VERSION_FILE" && printf '%s' "${base_images_tag:-}")
[ -n "$base_images_tag" ] ||
  die "base_images_tag is unset in '$VERSION_FILE'."

# Strip the [master-] prefix to obtain the (abbreviated) commit hash.
pinned_short_sha=${base_images_tag#master-}
case "$pinned_short_sha" in
"" | "$base_images_tag")
  die "base_images_tag '$base_images_tag' is not of the form 'master-<sha>'."
  ;;
esac

# 2. The commit the [master-ci-images] branch actually points to. [ls-remote]
#    returns just the SHA -- no branch content is fetched.
ci_images_sha=$(git ls-remote "$ORIGIN" "refs/heads/$CI_IMAGES_BRANCH" | cut -f1)
[ -n "$ci_images_sha" ] ||
  die "branch '$CI_IMAGES_BRANCH' not found on '$ORIGIN'."

# 3. Compare. [base_images_tag] holds an abbreviated hash, so match it against
#    the same-length prefix of the branch tip.
ci_images_short_sha=$(printf '%s' "$ci_images_sha" | cut -c "1-${#pinned_short_sha}")

echo "base_images_tag (pinned):  master-$pinned_short_sha"
echo "$CI_IMAGES_BRANCH tip:       $ci_images_sha"

if [ "$ci_images_short_sha" = "$pinned_short_sha" ]; then
  echo "OK: '$CI_IMAGES_BRANCH' is in sync with base_images_tag."
  exit 0
fi

cat >&2 << EOT

Drift detected: base_images_tag points at commit '$pinned_short_sha' but
'$CI_IMAGES_BRANCH' points at '$ci_images_short_sha'.

The base images consumed by the CI are pinned to 'master-$pinned_short_sha',
but the '$CI_IMAGES_BRANCH' branch -- on which they are (re)built -- points
elsewhere. The pinned images are therefore not being rebuilt, and will be
erased once the registry retention period elapses.

To fix, move '$CI_IMAGES_BRANCH' to the commit named by base_images_tag:

  git push $ORIGIN <commit '$pinned_short_sha'>:refs/heads/$CI_IMAGES_BRANCH

If that push is rejected as non-fast-forward (a sideways or backwards drift, or
branch protection on '$CI_IMAGES_BRANCH'), force-push the intended commit and/or
adjust the branch's protection settings.

EOT
exit 1
