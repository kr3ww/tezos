#!/usr/bin/env bash
# List all CI/CD variables (secrets) in a GitLab group/namespace.
#
# Fetches group-level CI/CD variables via the GitLab API and optionally
# recurses into every project in the group.
#
# USAGE
#   list_gitlab_secrets.sh [OPTIONS] <group>
#
# ARGUMENTS
#   group   GitLab group path (e.g. tezos) or numeric group ID.
#
# OPTIONS
#   -p, --projects   Also list variables for every project in the group.
#   -d, --debug      Print raw API responses to stderr for troubleshooting.
#   -h, --help       Show this help message and exit.
#
# ENVIRONMENT
#   GITLAB_TOKEN   GitLab personal access token with api scope (required).
#   GITLAB_URL     GitLab base URL (default: https://gitlab.com).
#
# EXAMPLES
#   # Group-level variables only
#   GITLAB_TOKEN=glpat-xxx list_gitlab_secrets.sh tezos
#
#   # Group + all project variables
#   GITLAB_TOKEN=glpat-xxx list_gitlab_secrets.sh tezos --projects
#
#   # Self-hosted instance, with debug output
#   GITLAB_URL=https://gitlab.mycompany.com \
#   GITLAB_TOKEN=glpat-xxx list_gitlab_secrets.sh mygroup --projects --debug

set -euo pipefail

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
INCLUDE_PROJECTS=false
DEBUG=false
GROUP=""

usage() {
  python3 - "$0" << 'PYEOF'
import sys
in_doc = False
for line in open(sys.argv[1]):
    if line.startswith('#'):
        text = line[1:].lstrip('\n')
        text = text[1:] if text.startswith(' ') else text
        if not in_doc and text.strip().startswith('List all'):
            in_doc = True
        if in_doc:
            print(text, end='')
    elif in_doc:
        break
PYEOF
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  -h | --help) usage 0 ;;
  -p | --projects)
    INCLUDE_PROJECTS=true
    shift
    ;;
  -d | --debug)
    DEBUG=true
    shift
    ;;
  -*)
    echo "Unknown option: $1" >&2
    usage 1
    ;;
  *)
    GROUP="$1"
    shift
    ;;
  esac
done

if [[ -z "$GROUP" ]]; then
  echo "Error: <group> argument is required." >&2
  usage 1
fi

if [[ -z "${GITLAB_TOKEN:-}" ]]; then
  echo "Error: GITLAB_TOKEN is not set." >&2
  exit 1
fi

GITLAB_URL="${GITLAB_URL:-https://gitlab.com}"
API="${GITLAB_URL}/api/v4"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# URL-encode a string (/ → %2F, etc.)
urlencode() {
  python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1],safe=''))" "$1"
}

# Append query parameters to a URL that may or may not already have a '?'
append_query() {
  local url="$1"
  local params="$2"
  if [[ "$url" == *"?"* ]]; then
    echo "${url}&${params}"
  else
    echo "${url}?${params}"
  fi
}

# GET a URL, exit with a clear error on HTTP failure.
# Prints the response body to stdout.
api_get() {
  local url="$1"
  local tmp http_code body
  tmp=$(mktemp)
  http_code=$(curl --silent --write-out "%{http_code}" \
    --output "$tmp" \
    --header "PRIVATE-TOKEN: ${GITLAB_TOKEN}" \
    "$url")
  body=$(cat "$tmp")
  rm -f "$tmp"

  if $DEBUG; then
    echo "[DEBUG] GET $url  →  HTTP $http_code" >&2
    echo "[DEBUG] $body" >&2
  fi

  if [[ "$http_code" -lt 200 || "$http_code" -ge 300 ]]; then
    echo "Error: API request failed (HTTP $http_code) for $url" >&2
    echo "Response: $body" >&2
    exit 1
  fi
  echo "$body"
}

# Fetch all pages of a paginated endpoint.
# Prints one JSON object per line to stdout.
fetch_all_pages() {
  local base_url="$1"
  local page=1
  while true; do
    local url response count
    url=$(append_query "$base_url" "per_page=100&page=${page}")
    response=$(api_get "$url")
    count=$(echo "$response" | python3 -c "
import sys, json
data = json.load(sys.stdin)
if not isinstance(data, list):
    sys.stderr.write('Error: expected JSON array\n')
    sys.exit(1)
print(len(data))
")
    [[ "$count" -eq 0 ]] && break
    echo "$response" | python3 -c "
import sys, json, signal
signal.signal(signal.SIGPIPE, signal.SIG_DFL)
for item in json.load(sys.stdin):
    print(json.dumps(item))
"
    page=$((page + 1))
  done
}

# Print CI/CD variables as a formatted table.
# Reads one JSON variable object per line from stdin.
print_variables_table() {
  python3 - << 'PYEOF'
import sys, json, signal
signal.signal(signal.SIGPIPE, signal.SIG_DFL)

rows = []
for line in sys.stdin:
    line = line.strip()
    if line:
        rows.append(json.loads(line))

if not rows:
    print("  (no variables)")
    sys.exit(0)

KEY_W = max(max(len(v["key"]) for v in rows), 3)
print(f"  {'KEY':<{KEY_W}}  {'TYPE':<8}  {'PROTECTED':<9}  {'MASKED':<6}  {'HIDDEN':<6}  SCOPE")
print(f"  {'-'*KEY_W}  {'-'*8}  {'-'*9}  {'-'*6}  {'-'*6}  {'-'*20}")
for v in sorted(rows, key=lambda x: x["key"]):
    print(
        f"  {v['key']:<{KEY_W}}"
        f"  {v.get('variable_type','env_var'):<8}"
        f"  {'yes' if v.get('protected') else 'no':<9}"
        f"  {'yes' if v.get('masked') else 'no':<6}"
        f"  {'yes' if v.get('hidden') else 'no':<6}"
        f"  {v.get('environment_scope','*')}"
    )
PYEOF
}

# Fetch and print variables for a given API URL, with a section header.
show_variables() {
  local label="$1"
  local url="$2"
  echo "$label"
  fetch_all_pages "$url" | print_variables_table
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
GROUP_ENC=$(urlencode "$GROUP")

show_variables "=== Group variables: ${GROUP} ===" \
  "${API}/groups/${GROUP_ENC}/variables"

if $INCLUDE_PROJECTS; then
  echo ""
  echo "=== Project variables ==="

  # Collect all project paths first into an array to avoid running the
  # while loop inside a pipeline subshell (which would lose exit codes
  # and interact badly with set -euo pipefail).
  mapfile -t project_paths < <(
    fetch_all_pages \
      "${API}/groups/${GROUP_ENC}/projects?include_subgroups=true" |
      python3 -c "
import sys, json, signal
signal.signal(signal.SIGPIPE, signal.SIG_DFL)
paths = []
for line in sys.stdin:
    item = json.loads(line)
    path = item.get('path_with_namespace', '')
    if path:
        paths.append(path)
for p in sorted(paths):
    print(p)
"
  )

  if [[ ${#project_paths[@]} -eq 0 ]]; then
    echo "  (no projects found)"
  else
    for project_path in "${project_paths[@]}"; do
      echo ""
      proj_enc=$(urlencode "$project_path")
      show_variables "--- Project: ${project_path} ---" \
        "${API}/projects/${proj_enc}/variables"
    done
  fi
fi
