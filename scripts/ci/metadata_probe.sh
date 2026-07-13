#!/bin/sh
# TEMP diagnostic (#8351) — DROP before merge.
# Enumerate which GCE metadata paths a job pod can actually read, with HTTP
# status codes, to determine what the GKE (Workload Identity) metadata server
# exposes vs conceals. Never prints the SA token.
set -u

echo "host=$(hostname)"
echo "curl=$(command -v curl || echo MISSING)"
echo "resolves metadata.google.internal -> $(getent hosts metadata.google.internal 2>/dev/null || echo '?')"
echo "---- path => HTTP status / body (first 160 chars) ----"

probe() {
  _path="$1"
  _host="${2:-metadata.google.internal}"
  _code=$(curl -s -m 5 -o /tmp/mdbody -w '%{http_code}' \
    -H 'Metadata-Flavor: Google' \
    "http://${_host}/computeMetadata/v1/${_path}" 2>/dev/null)
  _crc=$?
  _body=$(tr '\n' ' ' </tmp/mdbody 2>/dev/null | cut -c1-160)
  echo "HTTP ${_code} (curl_rc=${_crc})  ${_path}  =>  ${_body}"
}

# preemption / scheduling (the ones we need)
probe "instance/preempted"
probe "instance/scheduling/preemptible"
probe "instance/scheduling/"
probe "instance/maintenance-event"
# basic instance attributes (should exist on a real metadata server)
probe "instance/zone"
probe "instance/hostname"
probe "instance/name"
probe "instance/machine-type"
probe "instance/id"
# a known Workload-Identity-served path (proves the proxy works) — email, not token
probe "instance/service-accounts/"
probe "instance/service-accounts/default/email"
# directory listings: show exactly what IS exposed
probe "instance/attributes/"
probe "instance/"
probe ""

echo "---- bypass DNS: hit 169.254.169.254 directly ----"
probe "instance/preempted" "169.254.169.254"
