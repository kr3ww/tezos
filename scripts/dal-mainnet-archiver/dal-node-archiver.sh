#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Tezos DAL Archiver - launcher & supervisor
# ------------------------------------------------------------------------------
# What this does
#   - Starts ONE Octez L1 node + MANY Octez DAL archiver nodes on a single host.
#   - Distributes DAL slot profiles round-robin over a user-defined slot range.
#   - Auto-restarts processes on crash (configurable).
#   - Finds binaries from PATH (octez-node, octez-dal-node) or falls back to ./.
#   - Keeps data under a single working directory for easy status/stop.
#
# Process model
#   - `start` launches a background "supervisor" and returns immediately. The
#     supervisor starts the L1 node (optional) and all DAL nodes, then keeps
#     itself alive so `status`/`stop`/`kill` can find it.
#   - `run` does the same work as `start` but in the foreground (blocking). This
#     is ideal as a Docker ENTRYPOINT/CMD: the process remains PID 1 and logs go
#     to stdout/stderr. NOTE: with `run`, --capture-stdout-logs has no effect;
#     view logs with `docker logs <container-name>`.
#   - Each DAL/L1 process can run under a small restart loop if enabled.
#   - `status` discovers processes by their --data-dir (no PID files).
#
# Data layout (under --working-dir, default: $HOME/tezos-dal-archives)
#   - L1 : $WORKDIR/octez-l1-node-archiver
#   - DAL: $WORKDIR/octez-dal-node-archiver-<id>  (id = first slot of the node)
#
# Port scheme (per DAL node with first-slot = i)
#   - p2p     : 12000 + i   (binds 0.0.0.0, advertised via --public-addr)
#   - RPC     : 13000 + i   (binds 127.0.0.1 by default)
#   - metrics : 14000 + i   (binds 127.0.0.1 by default)
#   - L1 RPC  : ${L1_RPC_HOST}:${L1_RPC_PORT} (default 127.0.0.1:8732) when --start-l1-node=true;
#               otherwise DAL connects to --external-l1-rpc-url (required; include http(s)://).
#
# Slot mapping (round-robin)
#   - Slot range is inclusive [SLOT_MIN..SLOT_MAX].
#   - Number of DAL nodes = ceil(total_slots / slots_per_dal_node).
#   - Node k gets slots: SLOT_MIN+k, SLOT_MIN+k+N, SLOT_MIN+k+2N, ...
#     (N = number of DAL nodes). Profiles are passed as CSV.
#
# Subcommands
#   start [options]     Start the background supervisor and return immediately.
#   run   [options]     Foreground/blocking supervisor (Docker-friendly).
#   status              Show L1, all DAL nodes, and the supervisor.
#   stop                Graceful shutdown (SIGTERM to supervisor and children).
#   kill                Hard shutdown (SIGKILL to supervisor and children).
#   --help              Show runtime options and notes.
#
# Important defaults & options (override with start/run options)
#   --public-addr=127.0.0.1
#   --import-l1-snapshot=false          # true|false|/path/to/file (foreground import)
#   --l1-snapshot-url=https://snapshots.tzinit.org/mainnet/rolling
#   --start-l1-node=true                # if false, you must provide an external L1 RPC
#   --external-l1-rpc-url=<URL>         # required when --start-l1-node=false
#   --l1-rpc-addr=${L1_RPC_HOST}        # default 127.0.0.1
#   --l1-metrics-addr=${L1_METRICS_HOST}# default 127.0.0.1
#   --dal-rpc-addr=${DAL_RPC_HOST}      # default 127.0.0.1
#   --dal-metrics-addr=${DAL_METRICS_HOST} # default 127.0.0.1
#   --slot-indices-ranges=0-31          # inclusive
#   --slots-per-dal-node=4
#   --dal-history-mode=full             # full | auto
#                                       # auto = profile default (~3 months for operator)
#   --working-dir=$HOME/tezos-dal-archives
#   --restart-on-crash=true
#   --capture-stdout-logs=false         # if true, supervisor logs -> $WORKDIR/supervisor.log
#                                       # ONLY affects `start`; ignored by `run`
#
# Security defaults
#   - DAL RPC and metrics bind to 127.0.0.1 (local only).
#   - DAL p2p binds 0.0.0.0 but is only *advertised* via --public-addr.
#   To expose RPC/metrics remotely, change bind addresses or proxy them
#   (and protect with a firewall/reverse proxy).
#
# Notes & constraints
#   - --external-l1-rpc-url is mutually exclusive with --start-l1-node=true.
#     When starting the L1 locally, the DAL endpoint is set to
#     http://${L1_RPC_HOST}:${L1_RPC_PORT}.
#   - Snapshot download/import options only make sense when --start-l1-node=true.
#
# Examples
#   # Start with defaults (L1 + 8 DAL nodes over slots 0..31) in background
#   ./tezos-dal-archiver.sh start
#
#   # Foreground (blocking) --- good for Docker entrypoint
#   ./tezos-dal-archiver.sh run --public-addr=203.0.113.10
#
#   # Use a public p2p address and a different working dir
#   ./tezos-dal-archiver.sh start \
#     --public-addr=203.0.113.10 \
#     --working-dir=/data/tezos-dal
#
#   # Import snapshot before starting L1 (background mode captures to supervisor.log)
#   ./tezos-dal-archiver.sh start \
#     --import-l1-snapshot=true \
#     --capture-stdout-logs=true
#
#   # Connect DAL nodes to an external L1 (no local L1)
#   ./tezos-dal-archiver.sh start \
#     --start-l1-node=false \
#     --external-l1-rpc-url=http://l1.example.org:8732
#
#   # Fewer DAL nodes with bigger profiles (8 slots per node)
#   ./tezos-dal-archiver.sh start --slots-per-dal-node=8
#
#   # Shorter on-disk retention for DAL shards (keep last 50k blocks)
#   ./tezos-dal-archiver.sh start --dal-history-mode=50000
#
#   # See what's running / stop / force kill
#   ./tezos-dal-archiver.sh status
#   ./tezos-dal-archiver.sh stop
#   ./tezos-dal-archiver.sh kill
#
# Troubleshooting
#   - No output with `start`? Use `--capture-stdout-logs=true` and inspect:
#       tail -n 200 $WORKDIR/supervisor.log
#   - Using `run` (e.g., in Docker)? `--capture-stdout-logs` has no effect.
#       View logs via the terminal or with:  docker logs -f <container-name>
#   - Port conflicts:
#       lsof -iTCP:8732 -sTCP:LISTEN          # L1 RPC
#       lsof -iTCP:12000-14099 -sTCP:LISTEN   # DAL p2p/RPC/metrics range
#   - "Too many supervisors" in status:
#       You may see multiple "run" entries due to loop subshells. That's normal.
#       `stop`/`kill` targets supervisor and all children together.
#
# Requirements
#   - macOS or Linux with: bash, curl, pgrep/pkill, lsof (optional).
#   - Binaries: `octez-node` and `octez-dal-node` in PATH or alongside this script.
#   - The script imports snapshots into the same L1 --data-dir it later runs with.
#
# ==============================================================================

# Default Options of values. Could be changed with the options in `help_all` below
PUBLIC_ADDR="127.0.0.1"
IMPORT_L1_SNAPSHOT="false"
L1_SNAPSHOT_URL="https://snapshots.tzinit.org/mainnet/rolling"
START_L1_NODE="true"
SLOT_RANGE="0-31"
SLOTS_PER_DAL_NODE=4
DEFAULT_WORKDIR="$HOME/tezos-dal-archives"
WORKDIR="$DEFAULT_WORKDIR"
RESTART_ON_CRASH="true"
CAPTURE_STDOUT_LOGS="false"
L1_RPC_HOST="127.0.0.1"
L1_METRICS_HOST="127.0.0.1"
DAL_RPC_HOST="127.0.0.1"
DAL_METRICS_HOST="127.0.0.1"

L1_RPC_PORT=8732     # default/local L1 default port
L1_METRICS_PORT=9932 # local L1 metrics default port
L1_RPC_URL=""        # Implicit default value: http://$L1_RPC_HOST:$L1_RPC_PORT

DAL_HISTORY_MODE="full" # "full" | "auto"

help_all() {
  cat << EOF
Usage:
  tezos-dal-archiver.sh start [options]
  tezos-dal-archiver.sh run   [options]
  tezos-dal-archiver.sh status
  tezos-dal-archiver.sh stop
  tezos-dal-archiver.sh kill
  tezos-dal-archiver.sh --help

Subcommand notes:
  - start : Launches a background supervisor and returns immediately.
            If --capture-stdout-logs=true, supervisor stdout/stderr go to
            \$WORKDIR/supervisor.log.
  - run   : Same as "start" but foreground/blocking (Docker-friendly).
            --capture-stdout-logs is ignored; logs stay on stdout/stderr
            (use "docker logs <container-name>" in containers).

Options for "start"/"run" (all optional):
  --public-addr=<ADDR>           (default $PUBLIC_ADDR)
  --import-l1-snapshot=<true | false | /path/to/file>
                               (default $IMPORT_L1_SNAPSHOT)
                               - true  : download from --l1-snapshot-url then import (foreground)
                               - false : skip download/import
                               - FILE  : import the given local snapshot file (foreground)
  --l1-snapshot-url=<url>        (default $L1_SNAPSHOT_URL)
  --start-l1-node=<bool>         (default $START_L1_NODE)
  --external-l1-rpc-url=<URL>    (mutually exclusive with --start-l1-node=true; required if --start-l1-node=false)
  --l1-rpc-addr=<HOST>           (default ${L1_RPC_HOST})
  --l1-metrics-addr=<HOST>       (default ${L1_METRICS_HOST})
  --dal-rpc-addr=<HOST>          (default ${DAL_RPC_HOST})
  --dal-metrics-addr=<HOST>      (default ${DAL_METRICS_HOST})
  --slot-indices-ranges=<a>-<b>  (default $SLOT_RANGE) inclusive
  --slots-per-dal-node=<n>       (default $SLOTS_PER_DAL_NODE)
  --dal-history-mode=<full|auto>
                               (default $DAL_HISTORY_MODE)
                               - full : keep all shards (no deletion)
                               - auto : profile default (~3 months for operator)
  --working-dir=<path>           (default \$DEFAULT_WORKDIR)
  --restart-on-crash=<bool>      (default $RESTART_ON_CRASH)
  --capture-stdout-logs=<bool>   (default $CAPTURE_STDOUT_LOGS)
                               - start: if true, write supervisor stdout/stderr to \$WORKDIR/supervisor.log
                               - run  : IGNORED (logs are on stdout/stderr)

Notes: rpc+metrics bind 127.0.0.1; p2p net-addr binds 0.0.0.0; processes are discovered via --data-dir (--working-dir).
For more details, examples, and troubleshooting, read the documentation at the beginning of this script.
EOF
}

DAL_NODES_DIR_PREFIX=octez-dal-node-archiver
L1_NODE_DIR=octez-l1-node-archiver
NUM_DAL_NODES=0 # Will be set by parse_start_opts

# Resolve binaries from PATH, fallback to ./, or fail
OCTEZ_NODE_BIN="$(command -v octez-node 2> /dev/null || true)"
if [[ -z "$OCTEZ_NODE_BIN" && -x "./octez-node" ]]; then OCTEZ_NODE_BIN="./octez-node"; fi
if [[ -z "$OCTEZ_NODE_BIN" ]]; then
  echo "Error: octez-node not found in PATH or ./octez-node"
  exit 1
fi

OCTEZ_DAL_NODE_BIN="$(command -v octez-dal-node 2> /dev/null || true)"
if [[ -z "$OCTEZ_DAL_NODE_BIN" && -x "./octez-dal-node" ]]; then OCTEZ_DAL_NODE_BIN="./octez-dal-node"; fi
if [[ -z "$OCTEZ_DAL_NODE_BIN" ]]; then
  echo "Error: octez-dal-node not found in PATH or ./octez-dal-node"
  exit 1
fi

parse_start_opts() {
  for a in "$@"; do
    case "$a" in
    --public-addr=*) PUBLIC_ADDR="${a#*=}" ;;
    --import-l1-snapshot=*) IMPORT_L1_SNAPSHOT="${a#*=}" ;;
    --l1-snapshot-url=*) L1_SNAPSHOT_URL="${a#*=}" ;;
    --start-l1-node=*) START_L1_NODE="${a#*=}" ;;
    --slot-indices-ranges=*) SLOT_RANGE="${a#*=}" ;;
    --slots-per-dal-node=*) SLOTS_PER_DAL_NODE="${a#*=}" ;;
    --working-dir=*) WORKDIR="${a#*=}" ;;
    --restart-on-crash=*) RESTART_ON_CRASH="${a#*=}" ;;
    --capture-stdout-logs=*) CAPTURE_STDOUT_LOGS="${a#*=}" ;;
    --l1-rpc-addr=*) L1_RPC_HOST="${a#*=}" ;;
    --l1-metrics-addr=*) L1_METRICS_HOST="${a#*=}" ;;
    --dal-rpc-addr=*) DAL_RPC_HOST="${a#*=}" ;;
    --dal-metrics-addr=*) DAL_METRICS_HOST="${a#*=}" ;;
    --external-l1-rpc-url=*) L1_RPC_URL="${a#*=}" ;;
    --dal-history-mode=*) DAL_HISTORY_MODE="${a#*=}" ;;
    --help)
      help_all
      exit 0
      ;;
    *)
      echo "Unknown option: $a"
      help_all
      exit 1
      ;;
    esac
  done
  [[ "$SLOT_RANGE" =~ ^([0-9]+)-([0-9]+)$ ]] || {
    echo "Bad --slot-indices-ranges"
    exit 1
  }
  SLOT_MIN="${BASH_REMATCH[1]}"
  SLOT_MAX="${BASH_REMATCH[2]}"
  ((SLOT_MIN <= SLOT_MAX)) || {
    echo "min>max"
    exit 1
  }
  if ! [[ "$SLOTS_PER_DAL_NODE" =~ ^[0-9]+$ ]] || ! ((SLOTS_PER_DAL_NODE > 0)); then
    echo "slots-per-dal-node must be >0"
    exit 1
  fi
  TOTAL_SLOTS=$((SLOT_MAX - SLOT_MIN + 1))
  NUM_DAL_NODES=$(((TOTAL_SLOTS + SLOTS_PER_DAL_NODE - 1) / SLOTS_PER_DAL_NODE))
  mkdir -p "$WORKDIR"

  # Normalize scheme if set without http(s)://
  if [[ "$START_L1_NODE" == "true" ]]; then
    if [[ -n "$L1_RPC_URL" ]]; then
      echo "[CFG] Cannot use --external-l1-rpc-url when --start-l1-node=true."
      exit 1
    fi
    # Use a *connect* host suitable for clients (DAL), not the wildcard bind.
    local _connect_host="$L1_RPC_HOST"
    case "$_connect_host" in
    0.0.0.0)
      _connect_host="127.0.0.1"
      echo "[CFG] --l1-rpc-addr=0.0.0.0 is a bind address; using 127.0.0.1 for DAL endpoint."
      ;;
    :: | \[::\])
      _connect_host="::1"
      echo "[CFG] --l1-rpc-addr=$L1_RPC_HOST is a wildcard; using ::1 for DAL endpoint."
      ;;
    esac
    L1_RPC_URL="http://${_connect_host}:${L1_RPC_PORT}"
  else
    if [[ -z "$L1_RPC_URL" ]]; then
      echo "[CFG] --start-l1-node=false requires --external-l1-rpc-url=<URL>."
      exit 1
    fi
  fi

  if [[ "$START_L1_NODE" != "true" && "$IMPORT_L1_SNAPSHOT" != "false" && -n "$IMPORT_L1_SNAPSHOT" ]]; then
    echo "[CFG] Snapshot import options require --start-l1-node=true."
    exit 1
  fi

}

import_local_snapshot_fg() {
  local snapfile="$1"
  local l1dir="$WORKDIR/$L1_NODE_DIR"
  mkdir -p "$l1dir"
  echo "[L1] Importing local snapshot: $snapfile"
  "$OCTEZ_NODE_BIN" snapshot import "$snapfile" --data-dir "$l1dir" --no-check
  echo "[L1] Local snapshot import complete."
}

# Foreground snapshot download + import with live output
snapshot_download_and_import_fg() {
  local l1dir="$WORKDIR/$L1_NODE_DIR"
  mkdir -p "$l1dir"

  local tmp
  tmp="$(mktemp)"
  trap 'rm -f "$tmp"' EXIT INT TERM

  echo "[L1] Downloading snapshot (foreground): $L1_SNAPSHOT_URL"
  if [[ -t 1 ]]; then
    # show a progress bar if running in a TTY
    curl -A "tezos-dal-archiver-import-snapshot" -fL -# "$L1_SNAPSHOT_URL" -o "$tmp"
  else
    # non-TTY: still prints errors/progress lines from octez import
    curl -A "tezos-dal-archiver-import-snapshot" -fL "$L1_SNAPSHOT_URL" -o "$tmp"
  fi

  echo "[L1] Importing snapshot into $l1dir (foreground)..."
  "$OCTEZ_NODE_BIN" snapshot import "$tmp" --data-dir "$l1dir" --no-check

  rm -f "$tmp"
  trap - EXIT INT TERM
  echo "[L1] Snapshot download+import complete."
}

launch_l1() {
  local l1dir="$WORKDIR/$L1_NODE_DIR"

  if [[ "$START_L1_NODE" == "true" ]]; then
    echo "[L1] Start octez-node (data-dir=$l1dir)"
    mkdir -p "$l1dir"

    if [[ "$RESTART_ON_CRASH" == "true" ]]; then
      (
        while true; do
          "$OCTEZ_NODE_BIN" run \
            --rpc-addr "$L1_RPC_HOST:$L1_RPC_PORT" \
            --metrics-addr "$L1_METRICS_HOST:$L1_METRICS_PORT" \
            --data-dir "$l1dir" || true
          echo "[L1] crashed, restarting in 2s..."
          sleep 2
        done
      ) &
    else
      "$OCTEZ_NODE_BIN" run \
        --rpc-addr "$L1_RPC_HOST:$L1_RPC_PORT" \
        --metrics-addr "$L1_METRICS_HOST:$L1_METRICS_PORT" \
        --data-dir "$l1dir" &
      sleep 1
    fi
  else
    echo "[L1] Skipped."
  fi
}

launch_dal_node() {
  # $1 contains the operator profiles (e.g. "0,8,16,24")
  local profiles="$1"
  # #2 contains the id of the DAL node. Usually, it's the first slot in the
  # #$profiles list
  local id="$2"

  local net=$((12000 + id)) rpc=$((13000 + id)) met=$((14000 + id))
  local dir="$WORKDIR/${DAL_NODES_DIR_PREFIX}-$id"
  mkdir -p "$dir"
  echo "[DAL $id] $profiles net=$net rpc=$rpc met=$met dir=$dir"

  if [[ "$RESTART_ON_CRASH" == "true" ]]; then
    (while true; do
      "$OCTEZ_DAL_NODE_BIN" run \
        --net-addr 0.0.0.0:"$net" \
        --rpc-addr "$DAL_RPC_HOST:$rpc" \
        --metrics-addr "$DAL_METRICS_HOST:$met" \
        --public-addr "$PUBLIC_ADDR:$net" \
        --operator-profiles "$profiles" \
        --history-mode "$DAL_HISTORY_MODE" \
        --disable-amplification \
        --endpoint "$L1_RPC_URL" \
        --data-dir "$dir" || true
      echo "[DAL $id] crashed, restarting in 2s..."
      sleep 2
    done) &
  else
    "$OCTEZ_DAL_NODE_BIN" run \
      --net-addr 0.0.0.0:"$net" \
      --rpc-addr "$DAL_RPC_HOST:$rpc" \
      --metrics-addr "$DAL_METRICS_HOST:$met" \
      --public-addr "$PUBLIC_ADDR:$net" \
      --operator-profiles "$profiles" \
      --history-mode "$DAL_HISTORY_MODE" \
      --disable-amplification \
      --endpoint "$L1_RPC_URL" \
      --data-dir "$dir" &
  fi
}

launch_all_dal_nodes() {
  for ((k = 0; k < NUM_DAL_NODES; k++)); do
    local first=$((SLOT_MIN + k))
    local s=$first
    local count=0
    local arr=()
    while ((s <= SLOT_MAX && count < SLOTS_PER_DAL_NODE)); do
      arr+=("$s")
      count=$((count + 1))
      s=$((s + NUM_DAL_NODES))
    done
    local prof
    prof=$(
      IFS=,
      echo "${arr[*]}"
    )
    launch_dal_node "$prof" "$first"
  done
}

may_download_and_import_snapshot() {
  # Snapshot logic (foreground):
  # - "true"  => download from URL then import
  # - "false" => do nothing
  # - file    => import that local file
  case "$IMPORT_L1_SNAPSHOT" in
  true)
    snapshot_download_and_import_fg
    ;;
  false | "")
    # no-op
    ;;
  *)
    if [[ -f "$IMPORT_L1_SNAPSHOT" ]]; then
      import_local_snapshot_fg "$IMPORT_L1_SNAPSHOT"
    else
      echo "[L1] Skipping snapshot: --import-l1-snapshot is neither 'true'/'false' nor an existing file: $IMPORT_L1_SNAPSHOT"
      exit 1
    fi
    ;;
  esac
}

cmd_run() {
  shift || true
  parse_start_opts "$@"

  if [[ "$START_L1_NODE" == "true" ]]; then
    may_download_and_import_snapshot
  fi

  launch_l1
  launch_all_dal_nodes
  # keep supervisor alive so stop/kill can find and stop it
  while true; do sleep 3600; done
}

cmd_start() {
  shift || true
  parse_start_opts "$@"

  # prevent double-start: supervisor (run) OR another start in progress
  if pgrep -f "$0[[:space:]]+run([[:space:]]|$)" | grep -v -w "$$" > /dev/null 2>&1; then
    echo "$0 run already exists."
    exit 0
  fi
  if pgrep -f "$0[[:space:]]+start([[:space:]]|$)" | grep -v -w "$$" > /dev/null 2>&1; then
    echo "$0 start already running."
    exit 0
  fi

  if [[ "$START_L1_NODE" == "true" ]]; then
    may_download_and_import_snapshot
  fi

  echo "[SUP] Starting (run) in background..."

  if [[ "$CAPTURE_STDOUT_LOGS" == "true" ]]; then
    nohup "$0" run "$@" --import-l1-snapshot=false --working-dir="$WORKDIR" > "$WORKDIR/supervisor.log" 2>&1 &
    echo "[SUP] Log: $WORKDIR/supervisor.log"
  else
    nohup "$0" run "$@" --import-l1-snapshot=false --working-dir="$WORKDIR" > /dev/null 2>&1 &
  fi

  echo "[SUP] Done. Use: $0 status | $0 stop | $0 kill"
}

# Print "PID COMMAND" for all processes (Linux/macOS) and strip any grep lines
ps_all() {
  if ps -eo pid=,args= > /dev/null 2>&1; then
    ps -eo pid=,args=
  else
    ps ax -o pid= -o command=
  fi | grep -v -E '(^|/|[[:space:]])grep([[:space:]]|$)'
}

parse_working_dir_opt() {
  for a in "$@"; do
    case "$a" in
    --working-dir=*) WORKDIR="${a#*=}" ;;
    esac
  done
}

other_running_instances() {
  echo "[STATUS] List of running instances with a different working dir, if any:"
  # Show PIDs and full command lines, exclude those that contain this WORKDIR.
  local me
  me="$(basename "$0")"
  pgrep -fa "${me}[[:space:]]+run" | grep -v -- "$WORKDIR" || true
  pgrep -fa "${me}[[:space:]]+start" | grep -v -- "$WORKDIR" || true
}

cmd_status() {
  parse_working_dir_opt "$@"
  local l1dir="$WORKDIR/$L1_NODE_DIR"

  echo "[WORKDIR] $WORKDIR"
  echo

  echo "[STATUS] L1:"

  # 1) DOWNLOADING snapshot? (curl UA: tezos-dal-archiver-import-snapshot)
  local downloading
  downloading="$(ps_all | grep -F 'tezos-dal-archiver-import-snapshot' || true)"
  if [[ -n "$downloading" ]]; then
    echo "  (DOWNLOADING snapshot)"
    echo "$downloading" | awk '!seen[$0]++'
  else
    # 2) IMPORTING snapshot?
    local importing
    importing="$(ps_all |
      grep -E '(^|/|[[:space:]])octez-node([[:space:]]|$)' |
      grep -E '[[:space:]]snapshot[[:space:]]+import([[:space:]]|$)' |
      grep -F -- "--data-dir $l1dir" || true)"
    if [[ -n "$importing" ]]; then
      echo "  (IMPORTING snapshot)"
      echo "$importing" | awk '!seen[$0]++'
    else
      # 3) RUNNING node?
      local running
      running="$(ps_all |
        grep -E '(^|/|[[:space:]])octez-node([[:space:]]|$)' |
        grep -E '[[:space:]]run([[:space:]]|$)' |
        grep -F -- "--data-dir $l1dir" || true)"
      if [[ -n "$running" ]]; then
        echo "$running" | awk '!seen[$0]++'
      else
        echo "  (not running)"
      fi
    fi
  fi

  echo
  echo "[STATUS] DAL:"
  # Any dal-node that belongs to our WORKDIR
  local dal_lines
  dal_lines="$(ps_all |
    grep -E '(^|/|[[:space:]])octez-dal-node([[:space:]]|$)' |
    grep -E '[[:space:]]run([[:space:]]|$)' |
    grep -F -- "--data-dir $WORKDIR/${DAL_NODES_DIR_PREFIX}-" || true)"
  if [[ -n "$dal_lines" ]]; then
    echo "$dal_lines" | awk '!seen[$0]++'
  else
    echo "  (none running)"
  fi

  echo
  other_running_instances
}

send_stop_signal() {
  local sig="$1"
  shift || true

  # allow: stop/kill --working-dir=...
  for a in "$@"; do case "$a" in --working-dir=*) WORKDIR="${a#*=}" ;; esac done

  local l1dir="$WORKDIR/$L1_NODE_DIR"
  local dalpref="$WORKDIR/${DAL_NODES_DIR_PREFIX}-"
  local me
  me="$(basename "$0")"

  echo "[$sig] WORKDIR: $WORKDIR"
  echo

  # ps output (Linux/macOS), strip grep lines
  local ps_out
  if ps -eo pid=,args= > /dev/null 2>&1; then
    ps_out="$(ps -eo pid=,args=)"
  else
    ps_out="$(ps ax -o pid= -o command=)"
  fi
  ps_out="$(printf '%s\n' "$ps_out" | grep -v -E '(^|/|[[:space:]])grep([[:space:]]|$)')"

  # helper: print label and kill newline-separated PIDs with xargs
  kill_list() {
    local label="$1"
    shift
    local list="$1"
    if [[ -n "$list" ]]; then
      echo "[$sig] $label: $(printf '%s\n' "$list" | tr '\n' ' ')"
      printf '%s\n' "$list" | xargs kill -"$sig" 2> /dev/null || true
    else
      echo "[$sig] $label: none"
    fi
  }

  _uniq() { awk '!seen[$0]++'; }

  # Limit supervisors to this WORKDIR:
  #  - If WORKDIR == DEFAULT_WORKDIR: match lines with explicit --working-dir=WORKDIR
  #    OR lines without any --working-dir at all.
  #  - Else: only lines with explicit --working-dir=WORKDIR.
  _collect_sup() {
    local mode="$1" cand a b none out
    cand="$(printf '%s\n' "$ps_out" | grep -F "$me" | grep -E "[[:space:]]$mode([[:space:]]|$)" || true)"
    # explicit "--working-dir=<WORKDIR>" OR "--working-dir <WORKDIR>"
    a="$(printf '%s\n' "$cand" | grep -F -- "--working-dir=$WORKDIR" || true)"
    b="$(printf '%s\n' "$cand" | grep -F -- "--working-dir $WORKDIR" || true)"
    out="$(printf '%s\n%s\n' "$a" "$b" | _uniq)"
    if [[ "$WORKDIR" == "$DEFAULT_WORKDIR" ]]; then
      none="$(printf '%s\n' "$cand" | grep -v -- "--working-dir" || true)"
      out="$(printf '%s\n%s\n' "$out" "$none" | _uniq)"
    fi
    printf '%s\n' "$out" | awk '{print $1}' | _uniq
  }

  # Collect PIDs (newline separated)
  local SUP_RUN SUP_START CURL_SNAP L1_IMPORT DAL_RUN L1_RUN

  SUP_RUN="$(_collect_sup run)"
  SUP_START="$(_collect_sup start)"

  CURL_SNAP="$(printf '%s\n' "$ps_out" | awk '
    index($0,"tezos-dal-archiver-import-snapshot"){print $1}')"

  L1_IMPORT="$(printf '%s\n' "$ps_out" | awk -v d="$l1dir" '
    $0 ~ /(^|\/|[[:space:]])octez-node([[:space:]]|$)/ &&
    $0 ~ /[[:space:]]snapshot[[:space:]]+import([[:space:]]|$)/ &&
    ( index($0, "--data-dir " d) || index($0, "--data-dir=" d) ) { print $1 }')"

  DAL_RUN="$(printf '%s\n' "$ps_out" | awk -v pref="$dalpref" '
    $0 ~ /(^|\/|[[:space:]])octez-dal-node([[:space:]]|$)/ &&
    $0 ~ /[[:space:]]run([[:space:]]|$)/ &&
    ( index($0, "--data-dir " pref) || index($0, "--data-dir=" pref) ) { print $1 }')"

  L1_RUN="$(printf '%s\n' "$ps_out" | awk -v d="$l1dir" '
    $0 ~ /(^|\/|[[:space:]])octez-node([[:space:]]|$)/ &&
    $0 ~ /[[:space:]]run([[:space:]]|$)/ &&
    ( index($0, "--data-dir " d) || index($0, "--data-dir=" d) ) { print $1 }')"

  # Kill in order (stop restarts first, then activities, then services)
  kill_list "Supervisor (run)" "$SUP_RUN"
  kill_list "Supervisor (start)" "$SUP_START"
  kill_list "Snapshot download" "$CURL_SNAP"
  kill_list "Snapshot import" "$L1_IMPORT"
  kill_list "DAL nodes" "$DAL_RUN"
  kill_list "L1 node" "$L1_RUN"

  echo
  other_running_instances
}

cmd_stop() {
  parse_working_dir_opt "$@"
  send_stop_signal TERM "$@"
}
cmd_kill() {
  parse_working_dir_opt "$@"
  send_stop_signal KILL "$@"
}

# Dispatcher
if (($# == 0)); then
  help_all
  exit 0
fi
case "$1" in
--help | help) help_all ;;
start) cmd_start "$@" ;;
run) cmd_run "$@" ;; # internal
status)
  shift || true
  [[ "${1:-}" == "--help" ]] && {
    help_all
    exit 0
  }
  cmd_status "$@"
  ;;
stop)
  shift || true
  [[ "${1:-}" == "--help" ]] && {
    help_all
    exit 0
  }
  cmd_stop "$@"
  ;;
kill)
  shift || true
  [[ "${1:-}" == "--help" ]] && {
    help_all
    exit 0
  }
  cmd_kill "$@"
  ;;
*)
  echo "Unknown subcommand: $1"
  help_all
  exit 1
  ;;
esac
