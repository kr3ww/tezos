#!/bin/sh

# Build the octez-archive-keyring Debian package.
#
# On protected branches, the production public key(s) are injected from
# GPG_PUBLIC_KEY_1/GPG_PUBLIC_KEY_2 (set by repository-keys.sh) into the
# active-keys directory before building. On non-protected branches, the
# test signing keys from scripts/packaging/ are copied into active-keys/
# so that the keyring contains the same keys used to sign the test APT
# repository (otherwise apt-get update would reject the signatures).
#
# This script is designed to be called from the CI pipeline after
# repository-keys.sh has been sourced.
#
# Environment variables:
#   GPG_PUBLIC_KEY_1 - ASCII-armored public key 1 (set by repository-keys.sh)
#   GPG_PUBLIC_KEY_2 - ASCII-armored public key 2, optional (set by repository-keys.sh)
#   KEYRING_VERSION  - Version for the keyring package (default: 1.0)
#
# Usage: build-keyring-deb.sh

set -eu

KEYRING_DIR="scripts/packaging/octez-archive-keyring"
KEYRING_VERSION="${KEYRING_VERSION:-1.0}"

if [ -n "${GPG_PUBLIC_KEY_1:-}" ]; then
  echo "Injecting production public key(s) into keyring package..."

  # Clear any test keys - production keys take precedence
  rm -f "${KEYRING_DIR}/active-keys/"*.asc

  echo "${GPG_PUBLIC_KEY_1}" > "${KEYRING_DIR}/active-keys/octez-signing-key-1.asc"
  if [ -n "${GPG_PUBLIC_KEY_2:-}" ]; then
    echo "${GPG_PUBLIC_KEY_2}" > "${KEYRING_DIR}/active-keys/octez-signing-key-2.asc"
  fi

  key_count=$(find "${KEYRING_DIR}/active-keys/" -name '*.asc' | wc -l)
  echo "Injected ${key_count} public key(s) into active-keys/"
else
  # No production keys: copy the test signing keys so the keyring matches
  # the keys used to sign the test APT repository. In production, the
  # production keys from GCP are different from these test keys.
  echo "No GPG_PUBLIC_KEY_1 set, copying test signing keys into active-keys/"
  rm -f "${KEYRING_DIR}/active-keys/"*.asc
  cp scripts/packaging/package-signing-key.asc "${KEYRING_DIR}/active-keys/"
  cp scripts/packaging/package-signing-key-2.asc "${KEYRING_DIR}/active-keys/"
  key_count=$(find "${KEYRING_DIR}/active-keys/" -name '*.asc' | wc -l)
  echo "Copied ${key_count} test key(s) into active-keys/"
fi

if [ "${key_count}" -eq 0 ]; then
  echo "ERROR: No public keys found in ${KEYRING_DIR}/active-keys/" >&2
  exit 1
fi

# Update the changelog version
export DEBEMAIL="${DEBEMAIL:-contact@nomadic-labs.com}"
debchange --changelog "${KEYRING_DIR}/debian/changelog" \
  --newversion "${KEYRING_VERSION}" "Octez archive keyring update"

# Build the package
cd "${KEYRING_DIR}"
DEB_BUILD_OPTIONS=noautodbgsym dpkg-buildpackage -tc -b --no-sign -sa
cd -

echo "Keyring package built successfully."
ls -la scripts/packaging/octez-archive-keyring*.deb 2> /dev/null || true
