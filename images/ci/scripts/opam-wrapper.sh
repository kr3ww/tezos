#!/bin/sh

# This script runs Opam such that it uses curl-wrapper-for-opam.sh instead of curl.
# For instance, instead of running 'opam install pkg'
# you can run 'opam-wrapper.sh install pkg'.
# This will eventually run 'opam install pkg', but with a modified OPAMFETCH.

# curl-wrapper-for-opam.sh cannot log to stdout nor to stderr because Opam hides it.
# In order to see what curl-wrapper-for-opam.sh has to say, we have it log into a file.
LOGFILE=/tmp/curl-wrapper-for-opam.log
rm -f "$LOGFILE"

# When Opam calls curl, it sets the user-agent to opam/$OPAMVERSION.
# It is not necessary but it probably is nice to the package maintainers to do the same.
OPAMVERSION="$(opam --version)"

# Run Opam.
OPAMFETCH="/tmp/curl-wrapper-for-opam.sh %{url}% %{out}% %{retry}% $LOGFILE $OPAMVERSION" opam "$@"
exit_code="$?"

# Output logs from curl-wrapper-for-opam.sh, if any, and remove them.
# We use >&2 to output to stderr, in case the caller of this script
# needs opam's stdout unpolluted.
if [ -f "$LOGFILE" ]; then
  >&2 echo "-- $LOGFILE --"
  >&2 cat "$LOGFILE"
  >&2 echo "-- end of $LOGFILE --"
  rm "$LOGFILE"
else
  >&2 echo "$LOGFILE does not exist, opam probably did not need to fetch any package."
fi

# Replicate the exit code of Opam.
exit "$exit_code"
