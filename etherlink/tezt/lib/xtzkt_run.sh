#!/usr/bin/env bash
# Launch a xtzkt TezosX indexer against a tezt-spawned evm-node.
# All parameters come from the environment (set by etherlink/tezt/lib/xtzkt.ml):
#   XTZKT_DIR, XTZKT_DB, XTZKT_EVM_ENDPOINT, XTZKT_PG_{HOST,PORT,USER,PASS},
#   XTZKT_HTTP_PORT, XTZKT_LOG_FILE
set -u

EP="$XTZKT_EVM_ENDPOINT"
BODY='{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}'

# Wait for the evm-node RPC to answer (test may still be initializing it).
R=""
for _ in $(seq 1 600); do
  R=$(curl -sf -X POST -H 'Content-Type: application/json' -d "$BODY" "$EP" 2>/dev/null || true)
  case "$R" in *'"result"'*) break ;; esac
  sleep 0.2
done
case "$R" in
  *'"result"'*) : ;;
  *)
    echo "xtzkt_run: evm-node never became ready at $EP" >&2
    exit 1
    ;;
esac

export PGPASSWORD="$XTZKT_PG_PASS"
# In CI, psql is bundled in the xtzkt.build artifact (no root on e2etest).
PSQL=psql
[ -x "$XTZKT_DIR/tools/psql" ] && PSQL="$XTZKT_DIR/tools/psql"
"$PSQL" -h "$XTZKT_PG_HOST" -p "$XTZKT_PG_PORT" -U "$XTZKT_PG_USER" -d postgres \
  -v ON_ERROR_STOP=1 \
  -c "DROP DATABASE IF EXISTS \"$XTZKT_DB\"" \
  -c "CREATE DATABASE \"$XTZKT_DB\"" > /dev/null

cd "$XTZKT_DIR"
export Db__ConnectionString="host=$XTZKT_PG_HOST;port=$XTZKT_PG_PORT;database=$XTZKT_DB;username=$XTZKT_PG_USER;password=$XTZKT_PG_PASS;"
export EvmNode__Endpoint="$EP"
export TezosNode__Endpoint="$EP/tezlink"
export Observer__Debounce=false
export Observer__Period="${XTZKT_PERIOD:-200}"
# Short RPC timeouts: on test chains some node RPCs hang (missing tezlink
# blocks, debug traces); fail fast so the indexer's 5s retry loop can cycle.
export TezosNode__Timeout="${XTZKT_TEZOS_TIMEOUT:-10}"
export EvmNode__Timeout="${XTZKT_EVM_TIMEOUT:-30}"
export ASPNETCORE_HTTP_PORTS="$XTZKT_HTTP_PORT"

echo "xtzkt_run: starting indexer (db=$XTZKT_DB, node=$EP, log=$XTZKT_LOG_FILE)"
if [ -x ./Xtzkt.Indexers.TezosX ]; then
  # self-contained publish (CI artifact)
  exec ./Xtzkt.Indexers.TezosX > "$XTZKT_LOG_FILE" 2>&1
else
  exec dotnet Xtzkt.Indexers.TezosX.dll > "$XTZKT_LOG_FILE" 2>&1
fi
