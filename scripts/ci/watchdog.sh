#!/bin/sh

FILE=profiling.log

sleeptime=0.1

report() {
  echo "watchdog: merging stack traces" >&2
  cat ${FILE} | awk '
  BEGIN { s = ""; }  \
  /^Thread/ { print s; s = ""; }  \
  /^#/ { if (s != "" ) { s = s "," $4} else { s = $4 } } \
  END { print s }' |
    sort | uniq -c | sort -r -n -k 1,1 >&2

  echo "watchdog: listing sizes" >&2
  du -h tezt*.log ./*.xml ./*.json strace.log ./_coverage_output ${FILE}
  echo "watchdog: removing coverage files" >&2
  rm -f ./_coverage_output/*
  for log in tezt*.log; do
    size=$(du "$log" | cut -f 1)
    if [ "$size" -gt 1073741824 ]; then
      echo "watchdog: truncating log..." >&2
      mv "$log" log.old
      tail -n 10000 log.old > "$log"
    fi
  done
  cat strace.log
  rm -f ${FILE}
}

trap report EXIT INT HUP

echo "Starting $0" >&2
rm -f ${FILE} >&2
echo "" > ${FILE} >&2

echo "watchdog: waiting for tezt" >&2
pid=""
while [ -z "$pid" ]; do
  sleep 1
  pid=$(pidof main.exe || true)
done
echo "watchdog: got tezt pid: $pid" >&2

t0=$(date +"%s")
while true; do
  # du -hs ./*.log ./*.xml ./*.json 2> /dev/null || true
  # Poor man profiler
  # gdb -ex "set pagination 0" -ex "thread apply all bt" --batch -p "${pid}" 2> /dev/null >> ${FILE}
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
  pid=$(pidof main.exe || true)
  if [ -z "$pid" ]; then
    report
    exit 0
  fi
  t1=$(date +"%s")
  delta=$((t1 - t0))
  if [ $delta -gt 1780 ]; then
    echo "watchdog: timeouting: killing main.exe" >&2
    killall main.exe || true
    exit 0
  fi
  sleep "$sleeptime"
done
