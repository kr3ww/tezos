#!/usr/bin/env bash
set -euo pipefail

# Default values (optional – you can remove if you want them mandatory)
CLIENT="./octez-client"
ENDPOINT=""
FUNDING_SRC=""
SRC_PER_CLUSTER=""
TPS_TARGET=""
TRANSFERS_PER_CLUSTER=""
NB_CLUSTERS=""

usage() {
  cat <<EOF
Usage: $0 \\
  --src-per-cluster <int> \\
  --tps-target <int> \\
  --transfers-per-cluster <int> \\
  --nb-clusters <int> \\
  --endpoint <url> \\
  --funding-src <tz1...>

Example:
  $0 \\
    --src-per-cluster 100 \\
    --tps-target 30 \\
    --transfers-per-cluster 300 \\
    --nb-clusters 4 \\
    --endpoint http://127.0.0.1:30047/tezlink \\
    --funding-src tz1PQ31MZXHPJuRFa7gHTMzabo3B8kEd3fpX
EOF
  exit 1
}

# Parse named arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --src-per-cluster)
      SRC_PER_CLUSTER="$2"
      shift 2
      ;;
    --tps-target)
      TPS_TARGET="$2"
      shift 2
      ;;
    --transfers-per-cluster)
      TRANSFERS_PER_CLUSTER="$2"
      shift 2
      ;;
    --nb-clusters)
      NB_CLUSTERS="$2"
      shift 2
      ;;
    --endpoint)
      ENDPOINT="$2"
      shift 2
      ;;
    --funding-src)
      FUNDING_SRC="$2"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "Unknown option: $1"
      usage
      ;;
  esac
done

# Check mandatory args
if [[ -z "${SRC_PER_CLUSTER}" || -z "${TPS_TARGET}" || -z "${TRANSFERS_PER_CLUSTER}" || -z "${NB_CLUSTERS}" || -z "${ENDPOINT}" || -z "${FUNDING_SRC}" ]]; then
  echo "Error: missing required argument."
  usage
fi

echo "Preparing ${NB_CLUSTERS} clusters..."
for ((id=1; id<=NB_CLUSTERS; id++)); do
  SOURCES_FILE="sources_${id}.json"

  echo "[Cluster ${id}] Generating ${SRC_PER_CLUSTER} keys -> ${SOURCES_FILE}"
  "${CLIENT}" -E "${ENDPOINT}" stresstest gen keys "${SRC_PER_CLUSTER}" > "${SOURCES_FILE}"

  echo "[Cluster ${id}] Funding accounts from ${FUNDING_SRC}"
  "${CLIENT}" -E "${ENDPOINT}" stresstest fund accounts from "${SOURCES_FILE}" "${FUNDING_SRC}"
done

echo "Launching transfers for all clusters in parallel..."
pids=()
for ((id=1; id<=NB_CLUSTERS; id++)); do
  SOURCES_FILE="sources_${id}.json"
  echo "[Cluster ${id}] Transfers: ${TRANSFERS_PER_CLUSTER} @ ${TPS_TARGET} TPS using ${SOURCES_FILE}"

  "${CLIENT}" -E "${ENDPOINT}" \
    stresstest transfer using "${SOURCES_FILE}" \
    --tps "${TPS_TARGET}" \
    --transfers "${TRANSFERS_PER_CLUSTER}" &
  pids+=($!)
done

echo "Waiting for all clusters to finish..."
for pid in "${pids[@]}"; do
  wait "$pid"
done

echo "All clusters completed."
