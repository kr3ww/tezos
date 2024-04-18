#!/bin/sh

set -e

FILE=profiling.log

sleeptime=0.1

report() {
  cat ${FILE} | awk '
  BEGIN { s = ""; }  \
  /^Thread/ { print s; s = ""; }  \
  /^#/ { if (s != "" ) { s = s "," $4} else { s = $4 } } \
  END { print s }' |
    sort | uniq -c | sort -r -n -k 1,1
}

trap report EXIT INT HUP

echo "Starting $0"
rm -f ${FILE}
echo "" > ${FILE}
while true; do
  pid=$(pidof main.exe || true)
  while [ -z "$pid" ]; do
    sleep 1
    pid=$(pidof main.exe || true)
  done
  if [ -z "$pid" ]; then
    sleep 1
    continue
  fi
  # du -hs ./*.log ./*.xml ./*.json 2> /dev/null || true
  # Poor man profiler
  gdb -ex "set pagination 0" -ex "thread apply all bt" --batch -p "${pid}" 2> /dev/null >> ${FILE}
  logs=$(ls -1 ./*.log)
  for log in $logs; do
    size=$(stat -c "%s" "$log")
    if [ "$size" -gt 1073741824 ]; then
      truncate -s 0 "$log"
    fi
  done
  size=$(du -s _coverage_output | cut -f 1)
  if [ "$size" -gt 1073741824 ]; then
    truncate -s 0 _coverage_output/*
  fi
  sleep "$sleeptime"
done
