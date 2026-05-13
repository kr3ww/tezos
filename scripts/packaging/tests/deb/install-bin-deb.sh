#!/bin/sh

set -eu

REPO="https://storage.googleapis.com/${GCP_LINUX_PACKAGES_BUCKET:-tezos-linux-repo}/$CI_COMMIT_REF_NAME"
DISTRO=$1
RELEASE=$2

# include apt-get function with retry
. scripts/packaging/tests/tests-common.inc.sh

# For the upgrade script in the CI, we do not want debconf to ask questions
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y sudo gpg curl apt-utils debconf-utils procps jq

# Bootstrap: download the signing key to set up the repository
sudo mkdir -p /etc/apt/keyrings
sudo curl -fsSL "$REPO/$DISTRO/octez.asc" |
  sudo gpg --dearmor -o /etc/apt/keyrings/octez.gpg

repository="deb [signed-by=/etc/apt/keyrings/octez.gpg] $REPO/$DISTRO $RELEASE main"
echo "$repository" | sudo tee /etc/apt/sources.list.d/octez.list
apt-get update

# Verify dual-signature on the APT repository.
# Both InRelease and Release.gpg should carry at least 2 valid signatures
# from the dual-signing pipeline.
echo "=== Verifying dual-signed APT repository ==="
_verify_dir=$(mktemp -d)
curl -fsSL "$REPO/$DISTRO/dists/$RELEASE/Release" -o "$_verify_dir/Release"
curl -fsSL "$REPO/$DISTRO/dists/$RELEASE/Release.gpg" -o "$_verify_dir/Release.gpg"
curl -fsSL "$REPO/$DISTRO/dists/$RELEASE/InRelease" -o "$_verify_dir/InRelease"
curl -fsSL "$REPO/$DISTRO/octez.asc" -o "$_verify_dir/octez.asc"
_verify_gnupghome=$(mktemp -d)
GNUPGHOME="$_verify_gnupghome" gpg --import "$_verify_dir/octez.asc" 2> /dev/null

# Verify Release.gpg (detached)
_gpg_out=$(GNUPGHOME="$_verify_gnupghome" gpg --verify "$_verify_dir/Release.gpg" "$_verify_dir/Release" 2>&1) || true
echo "$_gpg_out"
_sig_count=$(echo "$_gpg_out" | grep -c "Good signature" || true)
if [ "$_sig_count" -lt 2 ]; then
  echo "FAIL: Release.gpg has $_sig_count signature(s), expected at least 2" >&2
  exit 1
fi
echo "PASS: Release.gpg has $_sig_count valid signatures"

# Verify InRelease (clearsigned)
_gpg_out=$(GNUPGHOME="$_verify_gnupghome" gpg --verify "$_verify_dir/InRelease" 2>&1) || true
echo "$_gpg_out"
_sig_count=$(echo "$_gpg_out" | grep -c "Good signature" || true)
if [ "$_sig_count" -lt 2 ]; then
  echo "FAIL: InRelease has $_sig_count signature(s), expected at least 2" >&2
  exit 1
fi
echo "PASS: InRelease has $_sig_count valid signatures"
rm -rf "$_verify_dir" "$_verify_gnupghome"

# Install keyring package and switch APT to managed keyring
apt-get install -y octez-archive-keyring
sudo sed -i 's|signed-by=/etc/apt/keyrings/octez.gpg|signed-by=/usr/share/keyrings/octez-archive-keyring.gpg|' \
  /etc/apt/sources.list.d/octez.list
apt-get update

apt-get install -y \
  octez-client \
  octez-node \
  octez-dal-node \
  octez-baker \
  octez-smart-rollup-node

systemctl list-unit-files --type=service | grep "octez"

octez-node --version
octez-client --version
octez-dal-node --version
octez-baker --version
octez-smart-rollup-node --version

apt-get autopurge -y \
  octez-client \
  octez-node \
  octez-dal-node \
  octez-baker
