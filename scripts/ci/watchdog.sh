#!/bin/sh

FILE=profiling.log

sleeptime=0.1

truncate_if_too_big() {
  for log in tezt*.log ./_coverage_output/*; do
    size=$(du "$log" | cut -f 1)
    # 200MB
    if [ "$size" -gt 209715200 ]; then
      echo "watchdog: truncating $log" >&2
      mv "$log" log.old
      tail -n 10000 log.old > "$log"
    fi
  done

}

report() {
  # echo "watchdog: merging stack traces" >&2
  # cat ${FILE} | awk '
  # BEGIN { s = ""; }  \
  # /^Thread/ { print s; s = ""; }  \
  # /^#/ { if (s != "" ) { s = s "," $4} else { s = $4 } } \
  # END { print s }' |
  #   sort | uniq -c | sort -r -n -k 1,1 >&2

  echo "watchdog: listing sizes" >&2
  du -h tezt*.log ./*.xml ./*.json strace.log ./_coverage_output ${FILE}

  truncate_if_too_big
  #cat strace.log || true
  rm -f ${FILE}
  exit 0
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

  # truncating too big files
  truncate_if_too_big

  pid=$(pidof main.exe || true)
  if [ -z "$pid" ]; then
    echo "watchdog: tezt seems dead. Quitting." >&2
    report
  fi
  t1=$(date +"%s")
  delta=$((t1 - t0))
  if [ $delta -gt 1640 ]; then
    echo "watchdog: after 1640 seconds"
    # FIXME: not supported on busybox
    # zombies=$(pidof -z)
    # echo "watchdog: zombies: $zombies"
    # echo "watchdog: processes:"
    # ps fSu -C main.exe
    ps -o user,group,pid,ppid,pgid,etime,nice,rgroup,ruser,time,tty,vsz,sid,stat
    free -h

    # Poor man profiler
    for pid in $(pidof main.exe); do
      gdb -ex "set pagination 0" -ex "thread apply all bt" --batch -p "${pid}" 2> /dev/null >> "tezt-${FILE}-${pid}.log"
    done

    # if [ -z "$STRACE_LAUNCHED" ]; then
    #   strace -o "strace-${pid}.log" -f -p "${pid}" &
    #   export STRACE_LAUNCHED=true
    # fi

    # echo "watchdog: timeouting: not killing main.exe" >&2
    #killall main.exe || true
    exit 2
  fi
  sleep "$sleeptime"
done
