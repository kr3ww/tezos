#!/bin/sh

# This script is supposed to be called by opam.
# To make opam call this script, set the following environment variable:
#
#     OPAMFETCH="scripts/ci/curl-wrapper-for-opam.sh %{url}% %{out}% %{retry}%"
#
# You can for instance test this script with:
#
#     OPAMFETCH="scripts/ci/curl-wrapper-for-opam.sh %{url}% %{out}% %{retry}%" opam source clap.0.3.0

ORIGINAL_URL="$1"
OUT="$2"
RETRY="$3"

# We cannot log to stdout nor stderr because Opam hides them.
# Instead we log into a file.
LOGFILE=/tmp/curl-wrapper-for-opam.log

if [ -z "$ORIGINAL_URL" -o -z "$OUT" -o -z "$RETRY" ]; then
  echo "Not enough arguments ($*)."
  echo "Not enough arguments ($*)." >> "$LOGFILE"
  exit 1
fi

# When Opam calls curl, it sets the user-agent to opam/$OPAMVERSION.
# It is not necessary but it probably is nice to the package maintainers to do the same.
OPAMVERSION="$(opam --version)"

# Redirect some URLs.
# This was obtained via a script which is available in branch:
# romain-update-curl-wrapper-for-opam
case "$ORIGINAL_URL" in
  'http://erratique.ch/software/asetmap/releases/asetmap-0.8.1.tbz')
    URL='https://github.com/dbuenzli/asetmap/archive/refs/tags/v0.8.1.tar.gz'
    ;;
  'https://erratique.ch/software/astring/releases/astring-0.8.5.tbz')
    URL='https://github.com/dbuenzli/astring/archive/refs/tags/v0.8.5.tar.gz'
    ;;
  'https://erratique.ch/software/bos/releases/bos-0.2.1.tbz')
    URL='https://github.com/dbuenzli/bos/archive/refs/tags/v0.2.1.tar.gz'
    ;;
  'https://erratique.ch/software/cmdliner/releases/cmdliner-1.3.0.tbz')
    URL='https://github.com/dbuenzli/cmdliner/archive/refs/tags/v1.3.0.tar.gz'
    ;;
  'https://erratique.ch/software/fmt/releases/fmt-0.9.0.tbz')
    URL='https://github.com/dbuenzli/fmt/archive/refs/tags/v0.9.0.tar.gz'
    ;;
  'https://erratique.ch/software/fpath/releases/fpath-0.7.3.tbz')
    URL='https://github.com/dbuenzli/fpath/archive/refs/tags/v0.7.3.tar.gz'
    ;;
  'http://erratique.ch/software/hmap/releases/hmap-0.8.1.tbz')
    URL='https://github.com/dbuenzli/hmap/archive/refs/tags/v0.8.1.tar.gz'
    ;;
  'https://erratique.ch/software/jsonm/releases/jsonm-1.0.2.tbz')
    URL='https://github.com/dbuenzli/jsonm/archive/refs/tags/v1.0.2.tar.gz'
    ;;
  'https://erratique.ch/software/logs/releases/logs-0.7.0.tbz')
    URL='https://github.com/dbuenzli/logs/archive/refs/tags/v0.7.0.tar.gz'
    ;;
  'https://erratique.ch/software/mtime/releases/mtime-2.1.0.tbz')
    URL='https://github.com/dbuenzli/mtime/archive/refs/tags/v2.1.0.tar.gz'
    ;;
  'https://erratique.ch/software/ptime/releases/ptime-1.2.0.tbz')
    URL='https://github.com/dbuenzli/ptime/archive/refs/tags/v1.2.0.tar.gz'
    ;;
  'https://erratique.ch/software/react/releases/react-1.2.2.tbz')
    URL='https://github.com/dbuenzli/react/archive/refs/tags/v1.2.2.tar.gz'
    ;;
  'https://erratique.ch/software/rresult/releases/rresult-0.7.0.tbz')
    URL='https://github.com/dbuenzli/rresult/archive/refs/tags/v0.7.0.tar.gz'
    ;;
  'https://erratique.ch/software/topkg/releases/topkg-1.0.7.tbz')
    URL='https://github.com/dbuenzli/topkg/archive/refs/tags/v1.0.7.tar.gz'
    ;;
  'https://erratique.ch/software/uucp/releases/uucp-16.0.0.tbz')
    URL='https://github.com/dbuenzli/uucp/archive/refs/tags/v16.0.0.tar.gz'
    ;;
  'https://erratique.ch/software/uuidm/releases/uuidm-0.9.9.tbz')
    URL='https://github.com/dbuenzli/uuidm/archive/refs/tags/v0.9.9.tar.gz'
    ;;
  'https://erratique.ch/software/uuseg/releases/uuseg-16.0.0.tbz')
    URL='https://github.com/dbuenzli/uuseg/archive/refs/tags/v16.0.0.tar.gz'
    ;;
  'https://erratique.ch/software/uutf/releases/uutf-1.0.3.tbz')
    URL='https://github.com/dbuenzli/uutf/archive/refs/tags/v1.0.3.tar.gz'
    ;;
  *)
    URL="$ORIGINAL_URL"
esac

echo "Opam is asking to fetch $ORIGINAL_URL as $OUT with --retry $RETRY." >> "$LOGFILE"

if [ "$URL" = "$ORIGINAL_URL" ]; then
  echo "Will fetch $URL as required." >> "$LOGFILE"
else
  echo "Will fetch $URL instead." >> "$LOGFILE"
fi

exit 0
curl --write-out "%{http_code}\n" --retry "$RETRY" --retry-delay 2 --user-agent "opam/$OPAMVERSION" -L -o "$OUT" -- "$URL"
