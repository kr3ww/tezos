#!/bin/sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && echo "$(pwd -P)/")"
cd "$SCRIPT_DIR" || exit

TZ_SCHEDULE_KIND=debian.daily ./scheduled.sh
TZ_SCHEDULE_KIND=rpm.daily ./scheduled.sh
TZ_SCHEDULE_KIND=homebrew.daily ./scheduled.sh
TZ_SCHEDULE_KIND=base_images.daily ./scheduled.sh
TZ_SCHEDULE_KIND=opam.daily ./scheduled.sh
# TODO add grafazos teztale documentation
