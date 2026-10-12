#!/bin/sh
#

set -ue

# This script assumes that homebrew is correctly installed
# using the script ./scripts/packaging/homebrew_install.sh
# and installs the formula created by ./scripts/packaging/homebrew_release.sh
# in the job oc.create-homebrew-formula.

# The formula is the artifact of oc.create-homebrew-formula
# (public/homebrew/*), fetched through the needs: of the jobs running this
# script. It is not read back from the bucket: the bucket of an unprotected
# ref is private, and some clones of this project keep the protected one
# private too.
formula=$(find public/homebrew -type f -name octez.rb 2> /dev/null || true)
case "$(printf '%s\n' "$formula" | grep -c .)" in
0)
  echo "error: no formula in public/homebrew: is the artifact of oc.create-homebrew-formula present?" >&2
  exit 1
  ;;
1) ;;
*)
  echo "error: several formulae in public/homebrew:" "$formula" >&2
  exit 1
  ;;
esac
echo "installing formula from artifact $formula"
cp "$formula" ./octez.rb

# Create pre-compiled bottle from local octez formula
# with verbose output and developer checks enabled
export HOMEBREW_DEVELOPER=1
# allow to pass env vars while building the bottle
export HOMEBREW_NO_ENV_FILTERING=1
# do not upgrade homebrew automatically
export HOMEBREW_NO_AUTO_UPDATE=1

# The GitLab macOS images ship Homebrew with an old, linked openssl@3 keg.
# Since openssl@4 became Homebrew's default OpenSSL (homebrew-core,
# 2026-09-27), it is no longer keg-only and overwrites the links of
# openssl@3, while openssl@3 is keg-only and only needed by some of our
# dependencies (libpq, krb5). Installing the formula thus upgrades openssl@3
# and installs openssl@4 in the same transaction: brew locks both up front,
# then deadlocks on its own openssl@3 lock when linking openssl@4 has to
# unlink the old openssl@3 keg. Unlinking it beforehand leaves nothing to
# overwrite; the keg and /opt/homebrew/opt/openssl@3 stay, so the
# preinstalled tools keep working. See https://gitlab.com/tezos/tezos/-/issues/8410.
if brew list --formula openssl@3 > /dev/null 2>&1; then
  brew unlink openssl@3
fi

brew install -v --formula --build-bottle ./octez.rb

octez-node --version
