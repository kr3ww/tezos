#!/bin/sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
cd "$SCRIPT_DIR" || exit

. ./scheduled.sh
# Relies on the convention that all scripts for daily pipelines are
# named [foo.daily.sh]
. ./*.daily.sh
