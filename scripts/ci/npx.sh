#!/bin/sh

set -eu

# Number of retries
RETRIES=3

# Delay between retries in seconds
DELAY=10

# Timeout for each npx command in seconds
TIMEOUT=90  # 1min 30secs 

i=1
while [ $i -le $RETRIES ]; do
  echo "************************************************************"
  echo " ℹ️  Attempt $i of $RETRIES"
  echo "************************************************************"

  # Kill any lingering npm processes
  pkill -9 -f npm || true

  # Start the npx command in the background
  npx --verbose eth-cli --help &
  NPX_PID=$!

  # Start a background process to monitor the timeout
  (
    sleep $TIMEOUT
    if kill -0 $NPX_PID 2>/dev/null; then
      echo "List of processes:"
      ps aux
      #echo "List of with tree structure:"
      #sudo apt-get install psmisc
      #pstree -p -a | grep -E 'npx|npm'
      echo "Timeout reached. Forcefully killing npx process..."
      pkill -9 -f npm || true
      kill -9 $NPX_PID 2>/dev/null || true
    fi
  ) &

  # Wait for the npx command to complete
  wait $NPX_PID
  EXIT_CODE=$?

  if [ $EXIT_CODE -eq 0 ]; then
    echo "Command succeeded."
    break
  elif [ $EXIT_CODE -eq 124 ]; then
    echo "Command timed out."
  else
    echo "Command failed with exit code $EXIT_CODE."
  fi

  if [ $i -lt $RETRIES ]; then
    echo "Retrying in $DELAY seconds..."
    sleep $DELAY
  else
    echo "All attempts failed."
    exit 1
  fi

  i=$((i + 1))
done