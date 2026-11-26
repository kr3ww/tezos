#!/bin/sh

# Usage: dune_cache_bound.sh
#
# Bounds the dune cache in $DUNE_CACHE_ROOT to 5 GB before GitLab
# archives it. Run it at the end of the job script: it removes _build.
#
# `dune cache trim` skips the cache files that _build links to, so the
# script removes _build first. The trim removes the least recently used
# files first, so the files of the build that just ran stay in the cache.
#
# The cache can also hold files that the trim does not count. If the
# cache still holds more than 6000 MiB after the trim, the script
# empties it, and the next job starts with an empty cache.

set -eu

max_size_mib=6000

rm -rf _build
dune cache trim --size=5GB
size_mib=$(du -sm "$DUNE_CACHE_ROOT" | cut -f1)
if [ "$size_mib" -gt "$max_size_mib" ]; then
  echo "The dune cache holds $size_mib MiB after the trim, more than $max_size_mib MiB:"
  du -sm "$DUNE_CACHE_ROOT"/*/* || true
  echo "Emptying the dune cache."
  rm -rf "$DUNE_CACHE_ROOT"
  mkdir -p "$DUNE_CACHE_ROOT"
fi
