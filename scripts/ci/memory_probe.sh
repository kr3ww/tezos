#!/bin/sh
# Log and report the memory consumption of this container's cgroup:
#
#   memory_probe.sh start          resolve the cgroup, start a 30 s sampler
#   memory_probe.sh sample [label] print one MEMORY_SAMPLE line
#   memory_probe.sh stop           stop the sampler
#   memory_probe.sh report         stop the sampler, print a MEMORY_* summary
#                                  and send it as Datadog job-level measures
#
# The periodic MEMORY_SAMPLE lines survive in the job log even when the
# container is OOM-killed, which is when nothing can be reported after the
# fact. Degrades gracefully: without readable cgroup accounting, samples are
# skipped and the report sends memory_probe_ok=0 with zeroed values.

set -eu

sampler_pid_file="${MEMORY_PROBE_PID_FILE:-${TMPDIR:-/tmp}/memory_probe.pid}"

# Locate this container's cgroup (v2, then v1) memory accounting files.
# /sys/fs/cgroup may expose the host hierarchy, in which case the files live
# under the path given by /proc/self/cgroup rather than at the mount root.
memory_current_file=""
memory_peak_file=""
memory_stat_file=""
memory_events_file=""
memory_limit_file=""
resolve_cgroup() {
  cgroup_v2_rel=$(sed -n 's/^0:://p' /proc/self/cgroup 2> /dev/null || :)
  for cgroup_dir in "/sys/fs/cgroup$cgroup_v2_rel" /sys/fs/cgroup; do
    if [ -f "$cgroup_dir/memory.current" ]; then
      memory_current_file="$cgroup_dir/memory.current"
      [ -f "$cgroup_dir/memory.peak" ] && memory_peak_file="$cgroup_dir/memory.peak" || :
      [ -f "$cgroup_dir/memory.stat" ] && memory_stat_file="$cgroup_dir/memory.stat" || :
      [ -f "$cgroup_dir/memory.events" ] && memory_events_file="$cgroup_dir/memory.events" || :
      [ -f "$cgroup_dir/memory.max" ] && memory_limit_file="$cgroup_dir/memory.max" || :
      return 0
    fi
  done
  cgroup_v1_rel=$(sed -n 's/^[0-9]*:memory:\(.*\)$/\1/p' /proc/self/cgroup 2> /dev/null || :)
  for cgroup_dir in "/sys/fs/cgroup/memory$cgroup_v1_rel" /sys/fs/cgroup/memory; do
    if [ -f "$cgroup_dir/memory.usage_in_bytes" ]; then
      memory_current_file="$cgroup_dir/memory.usage_in_bytes"
      [ -f "$cgroup_dir/memory.max_usage_in_bytes" ] && memory_peak_file="$cgroup_dir/memory.max_usage_in_bytes" || :
      [ -f "$cgroup_dir/memory.stat" ] && memory_stat_file="$cgroup_dir/memory.stat" || :
      # cgroup v1 has no memory.events; memory.failcnt is its limit-hit counter.
      [ -f "$cgroup_dir/memory.failcnt" ] && memory_events_file="$cgroup_dir/memory.failcnt" || :
      [ -f "$cgroup_dir/memory.limit_in_bytes" ] && memory_limit_file="$cgroup_dir/memory.limit_in_bytes" || :
      return 0
    fi
  done
}

# Print " key=value" for each requested key present in a "key value"-formatted
# cgroup file (memory.stat, memory.events); prints nothing when the file is
# unset. On cgroup v2, memory.stat splits the footprint into anon (process
# RSS), file (page cache) and shmem (tmpfs, e.g. a ramfs build directory).
memory_kv() {
  memory_kv_file="$1"
  shift
  [ -n "$memory_kv_file" ] || return 0
  for memory_kv_key in "$@"; do
    awk -v k="$memory_kv_key" '$1 == k {printf " %s=%s", k, $2; exit}' "$memory_kv_file" 2> /dev/null || :
  done
}

# The limit-hit counter: how many times the cgroup hit its memory ceiling and
# forced reclaim. Non-zero is the early warning that precedes an OOM kill.
# cgroup v2 counts it in memory.events (key "max"), v1 in memory.failcnt.
memory_limit_hits() {
  case "$memory_events_file" in
  "") echo NA ;;
  *failcnt) cat "$memory_events_file" 2> /dev/null || echo NA ;;
  *) awk '$1 == "max" {print $2; exit}' "$memory_events_file" 2> /dev/null || echo NA ;;
  esac
}

one_sample() {
  sample_label="${1:-}"
  [ -n "$memory_current_file" ] || return 0
  echo "MEMORY_SAMPLE current_bytes=$(cat "$memory_current_file") peak_bytes=$(if [ -n "$memory_peak_file" ]; then cat "$memory_peak_file"; else echo NA; fi) limit_hits=$(memory_limit_hits)$(memory_kv "$memory_stat_file" anon file shmem rss cache)${sample_label:+ label=$sample_label}"
}

stop_sampler() {
  if [ -f "$sampler_pid_file" ]; then
    kill "$(cat "$sampler_pid_file")" 2> /dev/null || :
    rm -f "$sampler_pid_file"
  fi
}

case "${1:-}" in
start)
  resolve_cgroup
  echo "cgroup memory accounting: ${memory_current_file:-not found}"
  if [ -n "$memory_current_file" ]; then
    (
      while :; do
        one_sample
        sleep 30
      done
    ) &
    echo $! > "$sampler_pid_file"
  fi
  ;;
sample)
  resolve_cgroup
  one_sample "${2:-}"
  ;;
stop)
  stop_sampler
  ;;
report)
  resolve_cgroup
  stop_sampler
  # memory_probe_ok distinguishes "no cgroup accounting readable" from a
  # genuine zero in the other measures.
  MEMORY_PROBE_OK=$(if [ -n "$memory_current_file" ]; then echo 1; else echo 0; fi)
  MEMORY_PEAK_BYTES=$(if [ -n "$memory_peak_file" ]; then cat "$memory_peak_file"; else echo 0; fi)
  # cgroup v2 spells an unlimited cgroup "max"; report 0 in that case.
  MEMORY_LIMIT_BYTES=$(if [ -n "$memory_limit_file" ]; then cat "$memory_limit_file"; else echo 0; fi)
  [ "$MEMORY_LIMIT_BYTES" = "max" ] && MEMORY_LIMIT_BYTES=0 || :
  MEMORY_LIMIT_HITS=$(memory_limit_hits)
  [ "$MEMORY_LIMIT_HITS" = "NA" ] && MEMORY_LIMIT_HITS=0 || :
  echo "MEMORY_PROBE_OK=$MEMORY_PROBE_OK"
  echo "MEMORY_PEAK_BYTES=$MEMORY_PEAK_BYTES"
  echo "MEMORY_LIMIT_BYTES=$MEMORY_LIMIT_BYTES"
  echo "MEMORY_LIMIT_HITS=$MEMORY_LIMIT_HITS"
  if command -v datadog-ci > /dev/null 2>&1; then
    DATADOG_SITE=datadoghq.eu datadog-ci measure --level job \
      --measures memory_probe_ok:"$MEMORY_PROBE_OK" \
      --measures memory_peak_bytes:"$MEMORY_PEAK_BYTES" \
      --measures memory_limit_bytes:"$MEMORY_LIMIT_BYTES" \
      --measures memory_limit_hits:"$MEMORY_LIMIT_HITS" || :
  else
    echo "'datadog-ci' not installed, no measures sent to Datadog"
  fi
  ;;
*)
  echo "Usage: $0 start|sample [label]|stop|report" >&2
  exit 1
  ;;
esac
