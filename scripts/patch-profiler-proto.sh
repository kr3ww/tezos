#!/bin/sh

# Patch the protocol sources:
# - add profiling to the latest protocols (currently alpha and quebec)

for arg in "$@"; do
  case $arg in
  "--dry-run")
    dry_run='--check'
    ;;
  esac
done

apply_patch() {
  OUTPUT=$(git apply -3 "$dry_run" "$1" 2>&1)

  CONFLICTS=$(echo "$OUTPUT" | grep "with conflicts.")

  if [ "$CONFLICTS" != "" ]; then
    echo "Profiler patch $1 has conflicts, please resolve and regenerate the patches ('scripts/update_profiler_patch.sh'):"
    echo "$CONFLICTS"
    exit 1
  fi
}

#shellcheck disable=SC2086
apply_patch scripts/profile_seoul.patch

#shellcheck disable=SC2086
apply_patch scripts/profile_alpha.patch
