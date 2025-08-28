#!/usr/bin/env bash
set -euo pipefail

# Minimal nginx helper for DAL archives
# Commands:
#   server gen [--workdir=PATH] [--output=FILE] [--listen=PORT] [--prefix=/node] [--server-name=_]
#   server deploy [--workdir=PATH] [--output=FILE]
#   status [--workdir=PATH] [--listen=PORT] [--prefix=/node] [--host=HOST]
#   server status [...]   # alias of status
#   check [--workdir=PATH]
#
# Defaults (override via env or flags):
WORKDIR="${WORKDIR:-$HOME/tezos-dal-archives}"
SERVER_NAME="${SERVER_NAME:-_}"
LISTEN="${LISTEN:-80}"
URL_PREFIX="${URL_PREFIX:-/node}"
VERBOSE="${VERBOSE:-false}"

usage() {
  cat <<EOF
Usage:
  $(basename "$0") server gen    [--workdir=PATH] [--output=FILE] [--listen=PORT] [--prefix=/node] [--server-name=_]
  $(basename "$0") server deploy [--workdir=PATH] [--output=FILE]
  $(basename "$0") status        [--workdir=PATH] [--listen=PORT] [--prefix=/node] [--host=HOST]
  $(basename "$0") server status [same as: status]
  $(basename "$0") check         [--workdir=PATH]

Notes:
  - Discovers nodes under: \$WORKDIR/octez-dal-node-archiver-<id>
  - Generates one vhost with per-id locations:
      <prefix>/<id>/v0/slots/by_published_level/<level>_<slot>_<size>
EOF
}


# --- colored tags (auto-disables if not a TTY or NO_COLOR=1) ---
if [[ -t 1 ]] && [[ "${NO_COLOR:-}" != "1" ]]; then
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_BLUE=$'\033[33m'; C_RESET=$'\033[0m'
else
  C_RED=''; C_GREEN=''; C_BLUE=''; C_RESET=''
fi
log_ok()   { printf "%s[GOOD]%s %s\n"   "$C_GREEN" "$C_RESET" "$*"; }
log_warn() { printf "%s[WARN]%s %s\n" "$C_RED"   "$C_RESET" "$*"; }
log_info() { printf "%s[INFO]%s %s\n" "$C_BLUE"  "$C_RESET" "$*"; }


# Optional override: export NGINX_BIN=/full/path/nginx
NGINX_BIN="${NGINX_BIN:-}"

find_nginx_bin() {
  # honor env override first
  if [ -n "$NGINX_BIN" ] && [ -x "$NGINX_BIN" ]; then
    printf '%s\n' "$NGINX_BIN"; return 0
  fi
  # PATH lookup
  if command -v nginx >/dev/null 2>&1; then
    command -v nginx; return 0
  fi
  # common locations (Debian/Ubuntu, source installs, etc.)
  for p in /usr/sbin/nginx /usr/local/sbin/nginx /usr/bin/nginx /usr/local/bin/nginx /sbin/nginx; do
    [ -x "$p" ] && { printf '%s\n' "$p"; return 0; }
  done
  # last resort: if it's running, try to read the master path (Linux only)
  if command -v pgrep >/dev/null 2>&1; then
    mpid="$(pgrep -xo nginx || true)"
    if [ -n "$mpid" ] && [ -r "/proc/$mpid/exe" ]; then
      readlink -f "/proc/$mpid/exe"
      return 0
    fi
  fi
  return 1
}

parse_flag() {
  # sets global variables if present in args
  for a in "$@"; do
    case "$a" in
      --workdir=*)     WORKDIR="${a#*=}";;
      --output=*)      OUTPUT="${a#*=}";;
      --listen=*)      LISTEN="${a#*=}";;
      --prefix=*)      URL_PREFIX="${a#*=}";;
      --server-name=*) SERVER_NAME="${a#*=}";;
      --host=*)        HOST_OVERRIDE="${a#*=}";;
      --verbose)       VERBOSE=true;;
      --help|-h)       usage; exit 0;;
    esac
  done
}

default_output_file() {
  if [ -d /etc/nginx/sites-available ]; then
    printf '%s\n' "/etc/nginx/sites-available/dal-archives.conf"
  else
    printf '%s\n' "$WORKDIR/nginx/dal-archives.conf"
  fi
}

enabled_link_for() {
  if [ -d /etc/nginx/sites-enabled ]; then
    printf '%s\n' "/etc/nginx/sites-enabled/$(basename "$1")"
  else
    printf '%s\n' ""
  fi
}

discover_ids() {
  shopt -s nullglob
  for d in "$WORKDIR"/octez-dal-node-archiver-*; do
    [ -d "$d" ] || continue
    id="${d##*-}"
    [[ "$id" =~ ^[0-9]+$ ]] && echo "$id"
  done | sort -n
  shopt -u nullglob
}

slot_store() {
  printf '%s/octez-dal-node-archiver-%s/store/slot_store' "$WORKDIR" "$1"
}

# Try to discover nginx worker user from running processes first; fallback to config.
nginx_user() {
  local u=""
  # Prefer a non-root worker's user from process list
  if command -v ps >/dev/null 2>&1; then
    u="$(ps -eo user,comm | awk '$2=="nginx" && $1!="root"{print $1; exit}')"
  fi
  # Fallback: parse config (avoid set -e/pipefail killing the script)
  if [ -z "$u" ]; then
    local nbin
    nbin="$(find_nginx_bin 2>/dev/null || true)"
    if [ -n "$nbin" ]; then
      set +e
      u="$("$nbin" -T 2>/dev/null | awk '/^[[:space:]]*user[[:space:]]+/ {gsub(/;$/, "", $2); print $2; exit}')"
      set -e
    fi
  fi
  printf '%s\n' "$u"
}


# Symbolic permission string for dir (Linux/macOS)
perm_sym() {
  if stat --version >/dev/null 2>&1; then stat -c '%A' "$1"; else stat -f '%Sp' "$1"; fi
}

others_has_x()      { local p; p="$(perm_sym "$1")" || return 1; [[ "${p: -3}" == *x* ]]; }
others_has_rx_dir() { local p; p="$(perm_sym "$1")" || return 1; [[ "${p: -3}" == r-x || "${p: -3}" == rwx ]]; }

can_traverse_as_nginx() {
  local d="$1" u="$2"
  if command -v sudo >/dev/null 2>&1 && [ -n "$u" ]; then
    sudo -n -u "$u" test -x "$d" 2>/dev/null && return 0
  fi
  others_has_x "$d"
}

can_read_dir_as_nginx() {
  local d="$1" u="$2"
  if command -v sudo >/dev/null 2>&1 && [ -n "$u" ]; then
    sudo -n -u "$u" test -r "$d" -a -x "$d" 2>/dev/null && return 0
  fi
  others_has_rx_dir "$d"
}

# ---- commands ----------------------------------------------------------------
cmd_server_gen() {
  parse_flag "$@"
  OUTPUT="${OUTPUT:-$(default_output_file)}"

  mapfile -t IDS < <(discover_ids)
  (( ${#IDS[@]} > 0 )) || { echo "No DAL nodes found under $WORKDIR"; exit 1; }

  # ensure parent dir exists if not under /etc
  if [[ "$OUTPUT" != /etc/* ]]; then
    mkdir -p "$(dirname "$OUTPUT")"
  fi

  # write config (use sudo only if needed)
  tmp="$(mktemp)"
  {
    echo "server {"
    echo "    listen ${LISTEN};"
    echo "    server_name ${SERVER_NAME};"
    echo "    autoindex on;"
    echo "    autoindex_exact_size off;"
    echo "    autoindex_localtime on;"
    echo
    for id in "${IDS[@]}"; do
        p="$(slot_store "$id")"
        echo "    location ${URL_PREFIX}/${id}/v0/slots/by_published_level/ {"
        echo "        alias ${p}/;"
        echo "        limit_except GET HEAD { deny all; }"
        echo "    }"
    done
    echo "}"
  } > "$tmp"

  if [[ "$OUTPUT" == /etc/* ]]; then
    sudo cp -f "$tmp" "$OUTPUT"
  else
    cp -f "$tmp" "$OUTPUT"
  fi
  rm -f "$tmp"

  log_ok "Wrote vhost: $OUTPUT"
  echo "Hints if nginx cannot read:"
  echo "  chmod o+x \$WORKDIR"
  echo "  chmod o+x \$WORKDIR/octez-dal-node-archiver-<id>/store"
  echo "  chmod o+rx \$WORKDIR/octez-dal-node-archiver-<id>/store/slot_store"
}

cmd_server_deploy() {
  parse_flag "$@"
  OUTPUT="${OUTPUT:-$(default_output_file)}"
  [ -f "$OUTPUT" ] || { echo "Missing vhost: $OUTPUT (run: server gen)"; exit 1; }

  nbin="$(find_nginx_bin || true)"
  [ -n "$nbin" ] || { echo "nginx binary not found; install nginx or set NGINX_BIN=/path/to/nginx"; exit 1; }

  link="$(enabled_link_for "$OUTPUT")"
  if [ -n "$link" ]; then
      sudo ln -sf "$OUTPUT" "$link"
      log_ok "Enabled: $link -> $OUTPUT"
  else
      log_info "No /etc/nginx/sites-enabled directory; ensure your nginx.conf includes:"
      echo "       include $(dirname "$OUTPUT")/*.conf;"
  fi

  sudo "$nbin" -t
  if command -v systemctl >/dev/null 2>&1 && systemctl -q is-active nginx >/dev/null 2>&1; then
      sudo systemctl reload nginx
  else
      sudo "$nbin" -s reload
  fi
  log_ok "nginx reloaded."

}

cmd_status() {
  parse_flag "$@"
  mapfile -t IDS < <(discover_ids)
  (( ${#IDS[@]} > 0 )) || { echo "No DAL nodes found under $WORKDIR"; exit 1; }

  host="${HOST_OVERRIDE:-http://localhost}"
  base="${host%/}:${LISTEN}${URL_PREFIX}"

  echo "Configured URLs:"
  for id in "${IDS[@]}"; do
    echo "  ${base}/${id}/v0/slots/by_published_level/"
  done

  if command -v curl >/dev/null; then
    echo
    echo "HTTP checks (HEAD):"
    for id in "${IDS[@]}"; do
      url="${base}/${id}/v0/slots/by_published_level/"
      code="$(curl -s -o /dev/null -w '%{http_code}' -I "$url" || true)"
      echo "  [$code] $url"
    done
  fi
}

cmd_check() {
  parse_flag "$@"

  # nginx binary
  nbin="$(find_nginx_bin || true)"
  if [ -n "$nbin" ]; then
    log_ok "nginx: $nbin ($("$nbin" -v 2>&1))"
  else
    log_warn "nginx not found. Install it or set NGINX_BIN=/full/path/to/nginx"
  fi

  # nginx service
  if pgrep -x nginx >/dev/null 2>&1; then
    log_ok "nginx service: running (master PID: $(pgrep -xo nginx))"
  else
    log_info "nginx service: not running"
  fi

  # working dir / nodes
  if [ ! -d "$WORKDIR" ]; then
    log_warn "working dir missing: $WORKDIR"
  fi

  mapfile -t IDS < <(discover_ids || true)
  if (( ${#IDS[@]} == 0 )); then
    log_warn "no DAL nodes found under $WORKDIR (expected octez-dal-node-archiver-<id>)"
  else
    u="$(nginx_user || true)"
    if [ -n "$u" ]; then
      [[ "$VERBOSE" == "true" ]] && log_info "nginx worker user: $u"
    else
      [[ "$VERBOSE" == "true" ]] && log_info "nginx worker user: unknown (checking 'others' perms)"
    fi

    bad=0
    issues=()

    for id in "${IDS[@]}"; do
      base="$WORKDIR/octez-dal-node-archiver-$id"
      sstore="$base/store/slot_store"

      # Only collect warnings; keep OK path quiet unless --verbose
      for d in "$WORKDIR" "$base" "$base/store"; do
        if [ -d "$d" ]; then
          if ! can_traverse_as_nginx "$d" "$u"; then
            issues+=("id=$id: cannot traverse: $d  (hint: chmod o+x '$d')")
            ((bad++))
          else
            [[ "$VERBOSE" == "true" ]] && log_ok "traverse: $d"
          fi
        else
          issues+=("id=$id: missing dir: $d")
          ((bad++))
        fi
      done

      if [ -d "$sstore" ]; then
        if ! can_read_dir_as_nginx "$sstore" "$u"; then
          issues+=("id=$id: slot_store not readable: $sstore  (hint: chmod o+rx '$sstore')")
          ((bad++))
        else
          [[ "$VERBOSE" == "true" ]] && log_ok "read+exec: $sstore"
        fi
      else
        issues+=("id=$id: slot_store not found: $sstore (OK if not populated yet)")
        # not counted as 'bad'
      fi
    done

    if (( bad == 0 )); then
      log_ok "permissions: nginx can read/traverse all ${#IDS[@]} slot_store trees"
    else
      log_warn "permissions: $bad issue(s) detected:"
      printf '  - %s\n' "${issues[@]}"
    fi
  fi

  # vhost target hint
  def_out="$(default_output_file)"
  if [ -d /etc/nginx/sites-available ]; then
    log_ok "vhost target: $def_out (Debian-style layout)"
  else
    log_info "vhost target: $def_out (no sites-available; will write under $WORKDIR/nginx)"
  fi
}


# ---- dispatch ----------------------------------------------------------------
(( $# >= 1 )) || { usage; exit 0; }
case "$1" in
  server)
    sub="${2:-}"; shift 2 || true
    case "$sub" in
      gen)    cmd_server_gen "$@";;
      deploy) cmd_server_deploy "$@";;
      status) cmd_status "$@";;
      *) usage; exit 1;;
    esac
    ;;
  status)    shift || true; cmd_status "$@";;
  check)     shift || true; cmd_check "$@";;
  -h|--help|help) usage;;
  *) usage; exit 1;;
esac
