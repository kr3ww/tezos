#!/bin/sh
set -eu

# Mandatory variables
DISTRIBUTION=${DISTRIBUTION:?You must specify a distribution}
RELEASE=${RELEASE:?You must specify a release}
TESTFILE=${1:?You must specify a test file to run}
DOCKERFILE=${2:?You must specify a dockerfile}

# CI variables with defaults from the local git repository
CI_COMMIT_SHORT_SHA=${CI_COMMIT_SHORT_SHA:-$(git rev-parse --short HEAD)}
CI_COMMIT_REF_SLUG=${CI_COMMIT_REF_SLUG:-$(git rev-parse --abbrev-ref HEAD)}
CI_COMMIT_REF_NAME=${CI_COMMIT_REF_NAME:-$(git symbolic-ref --short HEAD)}
CI_COMMIT_TAG=${CI_COMMIT_TAG:-}
CI_COMMIT_REF_PROTECTED=${CI_COMMIT_REF_PROTECTED:-"false"}

PREFIX=${PREFIX:-""}
CI_PROJECT_NAMESPACE=${CI_PROJECT_NAMESPACE:-tezos}
# Resolved here, on the host, and handed to the container as PACKAGES_BUCKET:
# the rpm test (scripts/packaging/tests/rpm/rpm-install.sh) still installs
# from the bucket.
. scripts/ci/packages_bucket.inc.sh

#shellcheck disable=SC2236
if [ ! -z ${DEP_IMAGE+x} ]; then
  IMAGE="$DEP_IMAGE"
  echo "Attempting to pull $IMAGE"
  docker pull "$IMAGE"
  echo "Using $IMAGE"
else
  # for local execution, we assume the image name is "systemd"
  IMAGE="systemd"
  docker rm -f $IMAGE || true
  docker rmi $IMAGE || true
  echo "Image $IMAGE does not exist locally."
  echo "Building or updating the local image for you"
  docker build --build-arg IMAGE="$DISTRIBUTION:$RELEASE" -f "$DOCKERFILE" . -t systemd
fi

# Trap signals (EXIT, INT, TERM) and perform cleanup
trap 'echo "Stopping and removing container systemd" && \
  (docker rm -f systemd || true) && (docker rmi systemd || true)' INT TERM EXIT

# The apt repository a Debian or Ubuntu test installs from, mounted in the
# container as OCTEZ_REPO_DIR. In the CI it is built from the packages of the
# pipeline and signed with the test keys by scripts/ci/test_apt_repo.sh, not
# read back from the bucket (private on unprotected refs and in some clones
# of this project). The build runs in a container of the test image: the
# host (Alpine in the CI) has no apt-ftparchive. Locally, OCTEZ_REPO_SRC can
# point at any directory holding such a repository (octez.asc and dists/ at
# its root). The rpm test still installs from the bucket: nothing is mounted.
REPO_MOUNT=""
OCTEZ_REPO_DIR=""
case "$DISTRIBUTION" in
debian | ubuntu)
  OCTEZ_REPO_DIR=/octez-repo
  if [ -z "${OCTEZ_REPO_SRC:-}" ]; then
    OCTEZ_REPO_SRC="$PWD/octez-repo"
    docker run --rm --entrypoint /bin/sh -v "$PWD:$PWD" -w "$PWD" \
      -e "ARCHITECTURES=${ARCHITECTURES:-}" "$IMAGE" -c \
      "apt-get update && apt-get install -y --no-install-recommends apt-utils gpg gpg-agent && ./scripts/ci/test_apt_repo.sh '$DISTRIBUTION' '$RELEASE' '$OCTEZ_REPO_SRC'"
  fi
  REPO_MOUNT="-v $OCTEZ_REPO_SRC:$OCTEZ_REPO_DIR"
  ;;
esac

# Run the container in the background and capture the PID of the background process
screen -d -m /bin/sh -c "docker run -i --rm --privileged --name systemd -v $PWD/$TESTFILE:/$TESTFILE -v $PWD/scripts/packaging/tests/tests-common.inc.sh:/scripts/packaging/tests/tests-common.inc.sh $REPO_MOUNT $IMAGE"

timeout=30
elapsed=0
while ! docker inspect -f '{{.State.Running}}' systemd 2> /dev/null | grep -q true; do
  if [ $elapsed -ge $timeout ]; then
    echo "Container did not start within $timeout seconds."
    exit 1
  fi
  sleep 1
  elapsed=$((elapsed + 1))
done

ARGS=""
if [ -n "${DATADIR:-}" ]; then
  ARGS="$ARGS --data-dir $DATADIR"
fi
if [ -n "${AGNOSTIC_BAKER:-}" ]; then
  ARGS="$ARGS --agnostic-baker $AGNOSTIC_BAKER"
fi

# Execute the command inside the container
docker exec \
  -e "PREFIX=$PREFIX" \
  -e "DISTRIBUTION=$DISTRIBUTION" \
  -e "RELEASE=$RELEASE" \
  -e "CI_COMMIT_REF_NAME=$CI_COMMIT_REF_NAME" \
  -e "CI_COMMIT_TAG=$CI_COMMIT_TAG" \
  -e "CI_COMMIT_REF_PROTECTED=$CI_COMMIT_REF_PROTECTED" \
  -e "CI_PROJECT_NAMESPACE=$CI_PROJECT_NAMESPACE" \
  -e "CI_COMMIT_SHORT_SHA=$CI_COMMIT_SHORT_SHA" \
  -e "PACKAGES_BUCKET=$PACKAGES_BUCKET" \
  -e "OCTEZ_REPO_DIR=$OCTEZ_REPO_DIR" \
  -i systemd \
  /bin/sh -c "$TESTFILE $DISTRIBUTION $RELEASE $ARGS"

# Capture exit status
EXIT=$?

killall screen
docker rm -f systemd || true

# Exit with the captured status
exit $EXIT
