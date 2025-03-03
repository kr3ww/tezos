#!/bin/sh

# This script is supposed to be called by opam.
# To make opam call this script, set the following environment variable:
#
#     OPAMFETCH="scripts/ci/curl-wrapper-for-opam.sh %{url}% %{out}% %{retry}%"
#
# You can for instance test this script with:
#
#     OPAMFETCH="scripts/ci/curl-wrapper-for-opam.sh %{url}% %{out}% %{retry}%" opam source clap.0.3.0

URL="$1"
OUT="$2"
RETRY="$3"

# We cannot log to stdout nor stderr because Opam hides them.
# Instead we log into a file.
LOGFILE=/tmp/curl-wrapper-for-opam.log

if [ -z "$URL" -o -z "$OUT" -o -z "$RETRY" ]; then
  echo "Not enough arguments ($*)."
  echo "Not enough arguments ($*)." >> "$LOGFILE"
  exit 1
fi

# When Opam calls curl, it sets the user-agent to opam/$OPAMVERSION.
# It is not necessary but it probably is nice to the package maintainers to do the same.
OPAMVERSION="$(opam --version)"

echo "Opam is asking to fetch $URL as $OUT with --retry $RETRY." >> "$LOGFILE"

curl --write-out "%{http_code}\n" --retry "$RETRY" --retry-delay 2 --user-agent "opam/$OPAMVERSION" -L -o "$OUT" -- "$URL"
