#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

set -eu

# Detect drift between the [master-ci-images] branch and the [base_images_tag]
# pinned in [ci/lib_tezos_ci/tezos_ci.ml].
#
# The base images consumed by the CI are pinned, in
# [ci/lib_tezos_ci/tezos_ci.ml], to a tag of the form [master-<short-sha>].
# They are (re)built by the scheduled [base_images.daily] pipeline, which runs
# on the [master-ci-images] branch. For the pinned images to keep being
# refreshed -- and thus not be erased by the registry retention policy -- that
# branch must point at the very commit named by [base_images_tag].
#
# This script detects that drift and exits non-zero when it is found, so a job
# in [base_images.daily] can fail loudly and prompt an update of
# [master-ci-images]. What goes wrong when the drift is ignored is spelled out,
# operator-facing, in the drift error message at the bottom of this script.
#
# The comparison is:
#
#   <short-sha> in [base_images_tag] on origin/DEFAULT_BRANCH
#     ==  commit that origin/CI_IMAGES_BRANCH points to
#
# Both sides are read from the remote (not the working tree): the daily
# pipeline is checked out on [master-ci-images], whose own copy of
# [tezos_ci.ml] carries a stale [base_images_tag] that must be ignored.

usage() {
  cat << EOT
Usage: $0

Detect drift between the '${CI_IMAGES_BRANCH}' branch and the base_images_tag
pinned in ${TEZOS_CI_ML} on '${DEFAULT_BRANCH}'.

Exit status:
  0  no drift: '${CI_IMAGES_BRANCH}' points at the pinned commit;
  1  drift detected: '${CI_IMAGES_BRANCH}' must be updated;
  2  usage or lookup error.

Environment variables (with defaults):
  ORIGIN              remote to query                    (${ORIGIN})
  DEFAULT_BRANCH      branch holding base_images_tag     (${DEFAULT_BRANCH})
  CI_IMAGES_BRANCH    branch the daily pipeline runs on  (${CI_IMAGES_BRANCH})
EOT
}

ORIGIN="${ORIGIN:-origin}"
DEFAULT_BRANCH="${DEFAULT_BRANCH:-master}"
CI_IMAGES_BRANCH="${CI_IMAGES_BRANCH:-master-ci-images}"
TEZOS_CI_ML="ci/lib_tezos_ci/tezos_ci.ml"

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
#    [let base_images_tag = "master-<short-sha>"] on origin/DEFAULT_BRANCH.
#    Read it from the remote, not the working tree (see header).
#
#    [--depth=1] only under CI (the predefined [CI] variable): free on the
#    already-shallow CI checkout and O(net diff) as [master-ci-images] lags
#    [master]. Skipped locally, where it would otherwise turn a developer's
#    full clone into a shallow one (truncating its git history).
# shellcheck disable=SC2086 # intentional word-splitting of the optional flag
git fetch --quiet ${CI:+--depth=1} "$ORIGIN" "$DEFAULT_BRANCH" ||
  die "could not fetch '$DEFAULT_BRANCH' from '$ORIGIN'."

base_images_tag=$(
  git show "FETCH_HEAD:$TEZOS_CI_ML" |
    sed -n 's/^ *let base_images_tag = "\(master-[0-9a-f]*\)".*/\1/p'
)
# Expect exactly one definition; fail rather than silently pick one if the
# pattern ever matches zero or several lines.
case $(printf '%s\n' "$base_images_tag" | grep -c .) in
0) die "no base_images_tag found in '$DEFAULT_BRANCH:$TEZOS_CI_ML'." ;;
1) ;;
*) die "several base_images_tag definitions in '$DEFAULT_BRANCH:$TEZOS_CI_ML'." ;;
esac

# Strip the [master-] prefix to obtain the (abbreviated) commit hash.
pinned_short_sha=${base_images_tag#master-}
case "$pinned_short_sha" in
"" | "$base_images_tag")
  die "base_images_tag '$base_images_tag' is not of the form 'master-<sha>'."
  ;;
esac

# 2. The commit the [master-ci-images] branch actually points to.
ci_images_sha=$(
  git ls-remote "$ORIGIN" "refs/heads/$CI_IMAGES_BRANCH" | cut -f1
)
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
[base_images.daily] pipeline runs -- points elsewhere. The daily pipeline is
therefore not refreshing those images, which will be erased once the registry
retention period elapses.

To fix, move '$CI_IMAGES_BRANCH' to the commit named by base_images_tag:

  git push $ORIGIN <commit '$pinned_short_sha'>:refs/heads/$CI_IMAGES_BRANCH

EOT
exit 1
