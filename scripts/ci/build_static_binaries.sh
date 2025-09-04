#!/bin/bash
set -e

if [ -z "$EXECUTABLE_FILES" ]; then
  echo "Error: environment variable EXECUTABLE_FILES is empty."
  echo "Set it to e.g. 'script-inputs/released-executables'"
  echo "or to 'script-inputs/released-executables script-inputs/experimental-executables'."
  exit 1
fi

if [ -z "$ARCH" ]; then
  echo "Error: environment variable ARCH is empty."
  echo "Set it to e.g. 'x86_64' or 'amd64'."
  exit 1
fi

set -u

echo "Create destination directory"
mkdir -pv "octez-binaries/$ARCH"

echo "Executables: $EXECUTABLE_FILES"

echo "Build and install static binaries"
# shellcheck disable=SC2086
ERROR=0
set +e
for input_file in $EXECUTABLE_FILES; do
  BATCH_NUM=1
  BATCH_TOTAL=1

  echo "From $input_file batch $BATCH_NUM of $BATCH_TOTAL"

  mapfile -t bins < "$input_file"
  #total_bins=${#bins[@]}
  total_bins=1

  # Calculate start and end indices (0-based, inclusive)
  start_index=$(((BATCH_NUM - 1) * total_bins / BATCH_TOTAL))
  end_index=$((BATCH_NUM * total_bins / BATCH_TOTAL - 1))

  for i in $(seq $start_index $end_index); do
    executable="${bins[$i]}"

    echo "Building $executable"

    # Skip empty lines
    [[ -z "$executable" ]] && continue

    # Run /usr/bin/time to get both duration and peak memory
    TIME_LOG=$(mktemp)
    /usr/bin/time -v make static OCTEZ_EXECUTABLES="$executable" \
      >> /tmp/compilation.log 2>> "$TIME_LOG"
    status=$?

    duration=$(grep "Elapsed (wall clock) time" "$TIME_LOG" | awk -F: '{ print  $5 ":" $6 }' | xargs)
    peak_mem_kb=$(grep "Maximum resident set size" "$TIME_LOG" | awk '{print $6}')
    peak_mem_mb=$((peak_mem_kb / 1024))

    rm -f "$TIME_LOG"

    if [ $status -ne 0 ]; then
      echo "Build $executable: Failed."
      ERROR="$status"
    else
      echo "Build $executable: OK (time: $duration, peak memory: ${peak_mem_mb} MB)."
    fi

    echo "Check executables and move them to the destination directory"
    if [ ! -f "$executable" ]; then
      echo "Error: $executable does not exist"
      exit 1
    fi

    if (file "$executable" | grep -q "statically linked"); then
      echo "Statically linked: $executable"
    else
      echo "Error: $executable is not statically linked"
      exit 1
    fi

    mv "$executable" "octez-binaries/$ARCH/$executable"
    # Write access is needed by strip below.
    chmod +w "octez-binaries/$ARCH/$executable"

    # HACK - not sure why it failed in https://gitlab.com/tezos/tezos/-/jobs/11246913881
    RELEASE=true
    if [ "$RELEASE" == "true" ]; then
      strip --strip-debug "octez-binaries/$ARCH/$executable"
      upx -6q "octez-binaries/$ARCH/$executable"
    fi

  done < "$input_file"
done

if [ $ERROR != 0 ]; then
  cat /tmp/compilation.log
fi

set -e
VERSION_EXECUTABLE="${VERSION_EXECUTABLE:-octez-client}"
if [ -f "octez-binaries/$ARCH/$VERSION_EXECUTABLE" ]; then
  echo "Check $VERSION_EXECUTABLE --version"
  SHA=$(git rev-parse --short=8 HEAD)
  client_version=$("octez-binaries/$ARCH/$VERSION_EXECUTABLE" --version | cut -f 1 -d ' ')
  if [ "$SHA" != "$client_version" ]; then
    echo "Unexpected version for $VERSION_EXECUTABLE (expected $SHA, found $client_version)"
    exit 1
  fi
  echo "$VERSION_EXECUTABLE --version returned the expected commit hash: $SHA"
fi

# Show the effect of previous actions
cd "octez-binaries/$ARCH"
find . -maxdepth 1 -type f ! -name "*.*" |
  while read -r b; do
    printf "%s size\n" "$(file -b "$(realpath "$b")")" "$(ls -sh "$b")"
  done
