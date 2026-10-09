#!/bin/sh
# shellcheck disable=SC2034,SC3040,SC2015
set -euo pipefail

# Configurable via env
: "${NET_SLUG:=weeklynet}" # set NET_SLUG=seoulnet to test another
: "${TEZTNETS_URL:=https://teztnets.com/index.json}"

log() { printf '%s %s\n' "[$(date +%H:%M:%S)]" "$*" >&2; }

# Wait for systemd to be ready
for i in $(seq 1 90); do
  if systemctl is-system-running --wait --quiet; then break; fi
  sleep 1
done

INST="${NET_SLUG}"
DATA="/srv/octez/${INST}"
RPC="127.0.0.1:18732"
P2P="0.0.0.0:19732"

# Resolve network JSON & snapshot from teztnets index, with fallback
NET_URL="$(curl -fsSL https://teztnets.com/weeklynet-about |
  sed -n 's/.*--network \(https:\/\/teztnets\.com\/weeklynet-[0-9-]*\).*/\1/p' | head -n1)"

echo "Using network JSON: $NET_URL"

SNAP_URL=""
if command -v jq > /dev/null 2>&1; then
  log "Fetching teztnets index: ${TEZTNETS_URL}"
  # Try to resolve by slug, or by URL containing /<slug>
  json="$(curl -fsSL "${TEZTNETS_URL}" || true)"
  if [ -n "${json}" ]; then
    NET_URL="$(printf '%s' "$json" | jq -r --arg s "$NET_SLUG" '
      map(select((.slug?==$s) or (.network_json_url? | test("/"+$s+"$")))) | .[0].network_json_url // empty')"
    SNAP_URL="$(printf '%s' "$json" | jq -r --arg s "$NET_SLUG" '
      map(select((.slug?==$s) or (.network_json_url? | test("/"+$s+"$")))) | .[0].snapshots.rolling // empty')"
  fi
fi

# Fallbacks
[ -n "${NET_URL}" ] || NET_URL="https://teztnets.com/${NET_SLUG}"
[ -n "${SNAP_URL}" ] || SNAP_URL="https://snapshots.tzinit.org/${NET_SLUG}/rolling"

log "Resolved network URL: ${NET_URL}"
log "Resolved snapshot URL: ${SNAP_URL}"

# Create node via script (config init happens inside)
/opt/octez-setup --backend systemd node \
  --instance "${INST}" \
  --network "${NET_URL}" \
  --rpc-addr "${RPC}" \
  --net-addr "${P2P}" \
  --data-dir "${DATA}" \
  --init-from snapshot \
  --history-mode rolling \
  --snapshot "${SNAP_URL}" \
  --enable --start || true

# If config init failed (e.g., 404), do not import into a default/mainnet dir
if [ ! -f "${DATA}/config.json" ]; then
  log "ERROR: ${DATA}/config.json not found. Likely network config init failed (e.g., 404 at ${NET_URL})."
  log "Tip: set NET_SLUG=seoulnet (or ghostnet) and re-run, or update the teztnets index URL."
  exit 124
fi

# Verify snapshot file chain matches (best-effort)
TMP_SNAP="$(mktemp -t octez-snapshot.XXXXXX)"
log "Downloading snapshot to ${TMP_SNAP}"
curl -L --fail -o "${TMP_SNAP}" "${SNAP_URL}"

if octez-node snapshot info --json "${TMP_SNAP}" > /tmp/_snapinfo.json 2> /dev/null; then
  CHAIN="$(jq -r '.chain_name // empty' /tmp/_snapinfo.json || true)"
  MODE="$(jq -r '.history_mode // empty' /tmp/_snapinfo.json || true)"
  log "Snapshot info: chain='${CHAIN}' mode='${MODE}'"
  if [ -n "${CHAIN}" ]; then
    # quick consistency check: slug appears in chain (best effort)
    case "${NET_SLUG}" in
    mainnet | ghostnet) : ;; # skip heuristic
    *)
      echo "${CHAIN}" | grep -qi "${NET_SLUG%%net}" || log "WARN: chain '${CHAIN}' does not look like '${NET_SLUG}' (heuristic)"
      ;;
    esac
  fi
else
  log "WARN: could not read snapshot info; proceeding anyway."
fi

log "Importing snapshot"
octez-node snapshot import --data-dir "${DATA}" "${TMP_SNAP}" || {
  log "ERROR: snapshot import failed."
  exit 125
}

log "Enabling and starting service"
systemctl enable --now "octez-node@${INST}" || true

log "Service state:"
systemctl is-active --quiet "octez-node@${INST}" && echo "OK (${INST} active)" || {
  systemctl status "octez-node@${INST}" --no-pager || true
  exit 126
}

# Show list and effective unit
/opt/octez-setup --backend systemd list || true
systemctl cat "octez-node@${INST}" || true

echo "OK (${INST} + rolling snapshot)"
