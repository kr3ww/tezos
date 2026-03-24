#!/usr/bin/env bash
# sqlite_zstd_vfs benchmark — evaluates page-level VFS compression on an EVM
# node SQLite database.  Measures read latency before/after compression and
# reports space savings, compression time, and per-RPC overhead.
#
# Prerequisites:
#   - sqlite3 CLI (with .load support, i.e. not the macOS system sqlite3)
#   - zstd_vfs extension built from https://github.com/mlin/sqlite_zstd_vfs
#
# Building the VFS extension:
#
#   git clone https://github.com/mlin/sqlite_zstd_vfs /tmp/sqlite_zstd_vfs
#   cd /tmp/sqlite_zstd_vfs
#
#   # Linux (Debian/Ubuntu):
#   #   apt install libsqlite3-dev libzstd-dev libcurl4-openssl-dev cmake g++
#   cmake -DCMAKE_BUILD_TYPE=Release -B build
#   cmake --build build -j $(nproc) --target zstd_vfs
#   # produces build/zstd_vfs.so
#
#   # macOS with MacPorts:
#   #   port install sqlite3 zstd curl
#   cmake -DCMAKE_BUILD_TYPE=Release -B build \
#     -DSQLite3_INCLUDE_DIR=/opt/local/include \
#     -DSQLite3_LIBRARY=/opt/local/lib/libsqlite3.dylib \
#     -DCMAKE_CXX_FLAGS="-I/opt/local/include" \
#     -DCMAKE_SHARED_LINKER_FLAGS="-L/opt/local/lib -lsqlite3 -lzstd"
#   cmake --build build -j $(sysctl -n hw.ncpu) --target zstd_vfs
#   # produces build/zstd_vfs.dylib
#
#   # macOS with Homebrew:
#   #   brew install sqlite3 zstd curl
#   cmake -DCMAKE_BUILD_TYPE=Release -B build \
#     -DSQLite3_INCLUDE_DIR=$(brew --prefix sqlite3)/include \
#     -DSQLite3_LIBRARY=$(brew --prefix sqlite3)/lib/libsqlite3.dylib \
#     -DCMAKE_CXX_FLAGS="-I$(brew --prefix zstd)/include" \
#     -DCMAKE_SHARED_LINKER_FLAGS="-L$(brew --prefix sqlite3)/lib -L$(brew --prefix zstd)/lib -lsqlite3 -lzstd"
#   cmake --build build -j $(sysctl -n hw.ncpu) --target zstd_vfs
#   # produces build/zstd_vfs.dylib
#
# Usage:
#   bench_zstd_vfs.sh --db PATH --vfs-ext PATH [--queries N] [--level N] [--cache-size KB]

set -euo pipefail

# ──────────────────────────── defaults ────────────────────────────────────
DB_PATH=""
VFS_EXT=""
NUM_QUERIES=100
LEVEL=3
CACHE_SIZE_KB=102400 # ~100 MB

# ──────────────────────────── arg parse ───────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
  --db)
    DB_PATH="$2"
    shift 2
    ;;
  --vfs-ext)
    VFS_EXT="$2"
    shift 2
    ;;
  --queries)
    NUM_QUERIES="$2"
    shift 2
    ;;
  --level)
    LEVEL="$2"
    shift 2
    ;;
  --cache-size)
    CACHE_SIZE_KB="$2"
    shift 2
    ;;
  -h | --help)
    echo "Usage: $0 --db PATH --vfs-ext PATH [--queries N] [--level N] [--cache-size KB]"
    exit 0
    ;;
  *)
    echo "Unknown option: $1"
    exit 1
    ;;
  esac
done

if [[ -z "$DB_PATH" ]]; then
  echo "Error: --db PATH is required" >&2
  exit 1
fi
if [[ ! -f "$DB_PATH" ]]; then
  echo "Error: database not found: $DB_PATH" >&2
  exit 1
fi
if [[ -z "$VFS_EXT" ]]; then
  echo "Error: --vfs-ext PATH is required (path to zstd_vfs.so)" >&2
  exit 1
fi
if [[ ! -f "$VFS_EXT" ]]; then
  echo "Error: VFS extension not found: $VFS_EXT" >&2
  exit 1
fi

# ──────────────────────────── helpers ─────────────────────────────────────
TMPDIR_BENCH=$(mktemp -d)
trap 'rm -rf "$TMPDIR_BENCH"' EXIT

COMPRESSED_DB="$TMPDIR_BENCH/compressed.db"

file_size() {
  if [[ -f "$1" ]]; then
    stat -f%z "$1" 2> /dev/null || stat -c%s "$1" 2> /dev/null || echo 0
  else
    echo 0
  fi
}

total_db_size() {
  local db="$1"
  local s
  local shm
  local wal
  s=$(file_size "$db")
  shm=$(file_size "${db}-shm")
  wal=$(file_size "${db}-wal")
  echo $((s + shm + wal))
}

human_bytes() {
  local b=$1
  if ((b >= 1073741824)); then
    awk "BEGIN{printf \"%.2f GB\", $b/1073741824}"
  elif ((b >= 1048576)); then
    awk "BEGIN{printf \"%.2f MB\", $b/1048576}"
  else
    awk "BEGIN{printf \"%.2f KB\", $b/1024}"
  fi
}

# Compute stats from a file of float values (one per line).
# Outputs: count avg p50 p90 p99 min max
compute_stats() {
  local file="$1"
  sort -g "$file" | awk '
  {vals[NR] = $1; sum += $1}
  END {
    n = NR
    if (n == 0) { print "0 0 0 0 0 0 0"; exit }
    avg = sum / n
    p50 = vals[int((n-1)*0.50)+1]
    p90 = vals[int((n-1)*0.90)+1]
    p99 = vals[int((n-1)*0.99)+1]
    printf "%d %.1f %.1f %.1f %.1f %.1f %.1f\n", n, avg, p50, p90, p99, vals[1], vals[n]
  }'
}

# ──────────────────── generate & run benchmark SQL ────────────────────────

# run_bench DB_PATH RPC_NAME QUERY_TEMPLATE KEYS_FILE [PREAMBLE]
#   QUERY_TEMPLATE: SQL with %s placeholder for the key value
#   Outputs per-query wall-clock µs to $TMPDIR_BENCH/${RPC_NAME}.lat
run_bench() {
  local db="$1" rpc="$2" query_tpl="$3" keys_file="$4"
  local preamble="${5:-}"
  local sql_file="$TMPDIR_BENCH/${rpc}.sql"
  local lat_file="$TMPDIR_BENCH/${rpc}.lat"

  {
    if [[ -n "$preamble" ]]; then
      echo "$preamble"
    fi
    echo ".timer on"
    while IFS= read -r key; do
      # shellcheck disable=SC2059
      printf "$query_tpl\\n" "$key"
    done < "$keys_file"
  } > "$sql_file"

  local n_keys
  n_keys=$(wc -l < "$keys_file" | tr -d ' ')
  printf "  %-26s (%s queries)... " "$rpc" "$n_keys"

  # .timer on prints "Run Time: real X.XXX ..." to stdout
  sqlite3 "$db" < "$sql_file" > "$TMPDIR_BENCH/${rpc}.out" 2> "$TMPDIR_BENCH/${rpc}.stderr" || true

  # Parse real times from stdout, convert to µs
  awk '/^Run Time:/{print $4 * 1000000}' "$TMPDIR_BENCH/${rpc}.out" > "$lat_file"
  echo "done"
}

# Same as run_bench but opens through the VFS
run_bench_vfs() {
  local rpc="$1" query_tpl="$2" keys_file="$3"
  local sql_file="$TMPDIR_BENCH/${rpc}_vfs.sql"
  local lat_file="$TMPDIR_BENCH/${rpc}_vfs.lat"

  {
    echo ".load $VFS_EXT"
    echo ".open 'file:$COMPRESSED_DB?vfs=zstd&mode=ro'"
    echo "PRAGMA cache_size=-${CACHE_SIZE_KB};"
    echo ".timer on"
    while IFS= read -r key; do
      # shellcheck disable=SC2059
      printf "$query_tpl\\n" "$key"
    done < "$keys_file"
  } > "$sql_file"

  local n_keys
  n_keys=$(wc -l < "$keys_file" | tr -d ' ')
  printf "  %-26s (%s queries)... " "$rpc" "$n_keys"

  sqlite3 < "$sql_file" > "$TMPDIR_BENCH/${rpc}_vfs.out" 2> "$TMPDIR_BENCH/${rpc}_vfs.stderr" || true

  awk '/^Run Time:/{print $4 * 1000000}' "$TMPDIR_BENCH/${rpc}_vfs.out" > "$lat_file"
  echo "done"
}

# ──────────────────────────── main ────────────────────────────────────────

echo "═══════════════════════════════════════════════════════════════"
echo " sqlite_zstd_vfs benchmark"
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "Database        : $DB_PATH"
echo "VFS extension   : $VFS_EXT"
echo "Queries per RPC : $NUM_QUERIES"
echo "Compression lvl : $LEVEL"
echo "Cache size      : ${CACHE_SIZE_KB} KB"
echo ""

# 1. Original size
SIZE_BEFORE=$(total_db_size "$DB_PATH")
echo "DB size before  : $(human_bytes "$SIZE_BEFORE")"
echo ""

# 2. Sample random keys
echo "Sampling $NUM_QUERIES random keys..."

BLOCK_LEVELS="$TMPDIR_BENCH/block_levels.txt"
TX_HASHES="$TMPDIR_BENCH/tx_hashes.txt"
BLUEPRINT_IDS="$TMPDIR_BENCH/blueprint_ids.txt"

sqlite3 "$DB_PATH" "SELECT level FROM blocks ORDER BY RANDOM() LIMIT $NUM_QUERIES;" > "$BLOCK_LEVELS"
sqlite3 "$DB_PATH" "SELECT hash FROM transactions ORDER BY RANDOM() LIMIT $NUM_QUERIES;" > "$TX_HASHES"
sqlite3 "$DB_PATH" "SELECT id FROM blueprints ORDER BY RANDOM() LIMIT $NUM_QUERIES;" 2> /dev/null > "$BLUEPRINT_IDS" || true

N_BLOCKS=$(wc -l < "$BLOCK_LEVELS" | tr -d ' ')
N_TXS=$(wc -l < "$TX_HASHES" | tr -d ' ')
N_BPS=$(wc -l < "$BLUEPRINT_IDS" | tr -d ' ')
echo "  blocks: $N_BLOCKS, transactions: $N_TXS, blueprints: $N_BPS"
echo ""

# 3. Benchmark reads on UNCOMPRESSED database
echo "Running read benchmark on UNCOMPRESSED database..."

run_bench "$DB_PATH" "get_block" \
  "SELECT length(block) FROM blocks WHERE level = %s;" "$BLOCK_LEVELS"

run_bench "$DB_PATH" "get_receipt" \
  "SELECT length(receipt_fields) FROM transactions WHERE hash = '%s';" "$TX_HASHES"

run_bench "$DB_PATH" "get_object" \
  "SELECT length(object_fields) FROM transactions WHERE hash = '%s';" "$TX_HASHES"

run_bench "$DB_PATH" "get_block_receipts" \
  "SELECT length(receipt_fields) FROM transactions WHERE block_number = %s;" "$BLOCK_LEVELS"

if [[ "$N_BPS" -gt 0 ]]; then
  run_bench "$DB_PATH" "get_blueprint" \
    "SELECT length(payload) FROM blueprints WHERE id = %s;" "$BLUEPRINT_IDS"
fi
echo ""

# 4. Compress via VACUUM INTO
echo "Compressing database via VACUUM INTO (level=$LEVEL)..."

COMPRESS_SQL="$TMPDIR_BENCH/compress.sql"
cat > "$COMPRESS_SQL" << EOSQL
.load $VFS_EXT
VACUUM INTO 'file:$COMPRESSED_DB?vfs=zstd&level=$LEVEL';
EOSQL

T_COMPRESS_START=$(date +%s.%N 2> /dev/null || python3 -c 'import time; print(f"{time.time():.3f}")')

# Use /usr/bin/time for peak RSS
TIME_OUTPUT="$TMPDIR_BENCH/time_output.txt"
if [[ "$(uname)" == "Darwin" ]]; then
  /usr/bin/time -l sqlite3 "$DB_PATH" < "$COMPRESS_SQL" 2> "$TIME_OUTPUT" || true
  PEAK_RSS_KB=$(grep 'maximum resident set size' "$TIME_OUTPUT" | awk '{print int($1/1024)}')
else
  /usr/bin/time -v sqlite3 "$DB_PATH" < "$COMPRESS_SQL" 2> "$TIME_OUTPUT" || true
  PEAK_RSS_KB=$(grep 'Maximum resident set size' "$TIME_OUTPUT" | awk '{print $NF}')
fi

T_COMPRESS_END=$(date +%s.%N 2> /dev/null || python3 -c 'import time; print(f"{time.time():.3f}")')
COMPRESS_TIME=$(awk "BEGIN{printf \"%.1f\", $T_COMPRESS_END - $T_COMPRESS_START}")
PEAK_RSS_MB=$(awk "BEGIN{printf \"%.1f\", ${PEAK_RSS_KB:-0}/1024}")

SIZE_AFTER=$(file_size "$COMPRESSED_DB")
SPACE_SAVED=$((SIZE_BEFORE - SIZE_AFTER))
if ((SIZE_BEFORE > 0)); then
  RATIO=$(awk "BEGIN{printf \"%.2f\", $SIZE_BEFORE / $SIZE_AFTER}")
  SAVINGS_PCT=$(awk "BEGIN{printf \"%.1f\", 100.0 * $SPACE_SAVED / $SIZE_BEFORE}")
else
  RATIO="N/A"
  SAVINGS_PCT="0.0"
fi

echo "  done in ${COMPRESS_TIME}s"
echo "  compressed size: $(human_bytes "$SIZE_AFTER")  (${RATIO}x, ${SAVINGS_PCT}% saved)"
echo ""

# 5. Benchmark reads on COMPRESSED database
echo "Running read benchmark on COMPRESSED database (VFS)..."

run_bench_vfs "get_block" \
  "SELECT length(block) FROM blocks WHERE level = %s;" "$BLOCK_LEVELS"

run_bench_vfs "get_receipt" \
  "SELECT length(receipt_fields) FROM transactions WHERE hash = '%s';" "$TX_HASHES"

run_bench_vfs "get_object" \
  "SELECT length(object_fields) FROM transactions WHERE hash = '%s';" "$TX_HASHES"

run_bench_vfs "get_block_receipts" \
  "SELECT length(receipt_fields) FROM transactions WHERE block_number = %s;" "$BLOCK_LEVELS"

if [[ "$N_BPS" -gt 0 ]]; then
  run_bench_vfs "get_blueprint" \
    "SELECT length(payload) FROM blueprints WHERE id = %s;" "$BLUEPRINT_IDS"
fi
echo ""

# ────────────────────────────── Report ────────────────────────────────────

echo ""
echo "┌─────────────────────────────────────────────────────────────┐"
echo "│ sqlite_zstd_vfs compression benchmark                       │"
echo "├─────────────────────────────────────────────────────────────┤"
printf "│ Compression level  : %-38s │\n" "$LEVEL"
printf "│ Cache size         : %-38s │\n" "${CACHE_SIZE_KB} KB"
printf "│ Compression time   : %-38s │\n" "${COMPRESS_TIME} s"
printf "│ Peak RSS           : %-38s │\n" "${PEAK_RSS_MB} MB"
echo "├─────────────────────────────────────────────────────────────┤"
printf "│ DB size before     : %-38s │\n" "$(human_bytes "$SIZE_BEFORE")"
printf "│ DB size after      : %-38s │\n" "$(human_bytes "$SIZE_AFTER")"
printf "│ Ratio              : %-38s │\n" "${RATIO}x"
printf "│ Space saved        : %-38s │\n" "$(human_bytes "$SPACE_SAVED") (${SAVINGS_PCT}%)"
echo "└─────────────────────────────────────────────────────────────┘"
echo ""

# Latency comparison table
RPCS="get_block get_receipt get_object get_block_receipts"
if [[ "$N_BPS" -gt 0 ]]; then
  RPCS="$RPCS get_blueprint"
fi

RPC_LABELS=(
  "eth_getBlockByNumber"
  "eth_getTxReceipt"
  "eth_getTxByHash"
  "eth_getBlockReceipts"
  "get_blueprint"
)

printf "  %-26s %7s %7s %7s %7s %7s %7s  %8s\n" \
  "RPC" "avg" "p50" "p90" "p99" "min" "max" "overhead"
echo "  $(printf '%0.s─' {1..90})"

i=0
for rpc in $RPCS; do
  label="${RPC_LABELS[$i]}"
  lat_before="$TMPDIR_BENCH/${rpc}.lat"
  lat_after="$TMPDIR_BENCH/${rpc}_vfs.lat"

  if [[ ! -s "$lat_before" || ! -s "$lat_after" ]]; then
    printf "  %-26s  (no data)" "$label"
    [[ ! -s "$lat_before" ]] && printf " [before: missing/empty, stderr: %d lines]" "$(wc -l < "$TMPDIR_BENCH/${rpc}.stderr" 2> /dev/null || echo 0)"
    [[ ! -s "$lat_after" ]] && printf " [after: missing/empty, stderr: %d lines]" "$(wc -l < "$TMPDIR_BENCH/${rpc}_vfs.stderr" 2> /dev/null || echo 0)"
    echo ""
    i=$((i + 1))
    continue
  fi

  read -r n_b avg_b p50_b p90_b p99_b min_b max_b <<< "$(compute_stats "$lat_before")"
  read -r n_a avg_a p50_a p90_a p99_a min_a max_a <<< "$(compute_stats "$lat_after")"

  overhead=$(awk "BEGIN{if ($avg_b > 0) printf \"%+.1f%%\", ($avg_a - $avg_b)/$avg_b*100; else print \"N/A\"}")

  printf "  %-26s %7.0f %7.0f %7.0f %7.0f %7.0f %7.0f  (before, n=%d)\n" \
    "$label" "$avg_b" "$p50_b" "$p90_b" "$p99_b" "$min_b" "$max_b" "$n_b"
  printf "  %-26s %7.0f %7.0f %7.0f %7.0f %7.0f %7.0f  %s (after, n=%d)\n" \
    "" "$avg_a" "$p50_a" "$p90_a" "$p99_a" "$min_a" "$max_a" "$overhead" "$n_a"

  i=$((i + 1))
done

echo ""
echo "  All latencies in µs.  Overhead = (after_avg - before_avg) / before_avg."
echo ""
