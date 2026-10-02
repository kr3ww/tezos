#!/bin/sh

# Run GCP on-demand vulnerability scanning on released Docker images.
#
# By default every released image variant is scanned (minimal, debug,
# bare — keep in sync with [docker_targets] in scripts/ci/docker.sh),
# producing a single GitLab container-scanning report covering all
# variants and one cosign-vuln predicate per variant, so that each
# variant can be attested with a predicate that describes it.
# Setting [GCP_IMAGE] overrides the variant list with that single image
# (e.g. images in a different AR repository, or the canary validation
# described in scripts/ci/policy/README.md).
#
# Usage: container_scanning_gcp.sh <report> [vuln_predicate]
#   <report>          — output filename for the GitLab container-scanning
#                       JSON report (written to $CI_PROJECT_DIR/<report>).
#   [vuln_predicate]  — optional output filename for the minimal image's
#                       cosign-vuln predicate (written to
#                       $CI_PROJECT_DIR/<vuln_predicate>). The other
#                       variants get <vuln_predicate minus .json>-<variant>.json.
#
# Requires the On-Demand Scanning API (ondemandscanning.googleapis.com)
# enabled on the GCP project.
#
# Security gate: exits non-zero when CRITICAL or HIGH vulnerabilities are
# found in any scanned variant.
#
# Expected environment (set by docker_image_names.sh / docker.env):
#   DOCKER_IMAGE_TAG, GCP_RELEASE_REGISTRY,
#   CI_PROJECT_NAMESPACE, CI_PROJECT_NAME, CI_PROJECT_DIR.

set -eu

REPORT="${1:?Usage: container_scanning_gcp.sh <report> [vuln_predicate]}"
VULN_PREDICATE="${2:-}"

scripts_dir="${CI_PROJECT_DIR}/scripts/ci"

# Authenticate to GCP (sets up gcloud credentials).
# The CI service account requires the following GCP roles:
#   - Container Analysis Viewer  (roles/containeranalysis.viewer)
#   - On-Demand Scanning Admin   (roles/ondemandscanning.admin)
# shellcheck source=scripts/ci/gcp_auth.sh
. "${scripts_dir}/gcp_auth.sh"

# TODO: remove this runtime install once the ci-docker base image is rebuilt
# with local-extract (see images/base-images/Dockerfile.alpine-docker-ci).
echo "==> Installing on-demand scanning component..."
gcloud components install local-extract --quiet 2> /dev/null || true

# Released variants to scan. We always scan the GCP copies even when
# CI_DOCKER_HUB=true (Docker Hub images are not scanned here), hence
# explicit GCP references instead of [docker_images] from docker.sh.
SCAN_TARGETS="minimal debug bare"
if [ -n "${GCP_IMAGE:-}" ]; then
  # Single-image mode: scan only the caller-provided reference.
  SCAN_TARGETS="minimal"
fi

# GCP Artifact Registry reference of a variant (minimal has no suffix).
gcp_image_for() {
  base="${GCP_RELEASE_REGISTRY}/${CI_PROJECT_NAMESPACE}/${CI_PROJECT_NAME}"
  case "$1" in
  minimal) echo "${GCP_IMAGE:-${base}:${DOCKER_IMAGE_TAG}}" ;;
  *) echo "${base}/$1:${DOCKER_IMAGE_TAG}" ;;
  esac
}

# Predicate output file of a variant. The minimal image keeps the plain
# <vuln_predicate> name: it is the one referenced by VULN_PREDICATE in
# docker-promote.sh.
predicate_for() {
  case "$1" in
  minimal) echo "${VULN_PREDICATE}" ;;
  *) echo "${VULN_PREDICATE%.json}-$1.json" ;;
  esac
}

workdir=$(mktemp -d)
trap 'rm -rf "${workdir}"' EXIT

CRITICAL_TOTAL=0
HIGH_TOTAL=0

# ---------------------------------------------------------------------------
# Scan one variant: trigger an on-demand scan (blocks until complete),
# fetch the vulnerability occurrences, tally severities, and emit the
# GitLab report fragment plus the variant's cosign-vuln predicate.
# ---------------------------------------------------------------------------
scan_variant() {
  target="$1"
  image=$(gcp_image_for "${target}")
  occurrences="${workdir}/${target}.occurrences.json"

  echo "==> Scanning image: ${image}"
  echo "==> Starting on-demand scan..."

  SCAN_ERR=$(mktemp)
  SCAN_OUTPUT=$(gcloud artifacts docker images scan "${image}" \
    --remote --quiet --format=json 2> "${SCAN_ERR}") || {
    echo "ERROR: On-demand scan failed:"
    cat "${SCAN_ERR}"
    rm -f "${SCAN_ERR}"
    exit 1
  }
  rm -f "${SCAN_ERR}"

  SCAN_RESOURCE=$(printf '%s' "${SCAN_OUTPUT}" | jq -r '.response.scan // empty')
  if [ -z "${SCAN_RESOURCE}" ]; then
    echo "ERROR: Could not extract scan resource from output:"
    printf '%s' "${SCAN_OUTPUT}" | jq .
    exit 1
  fi

  echo "==> Scan complete: ${SCAN_RESOURCE}"

  # -------------------------------------------------------------------------
  # Fetch vulnerability occurrences.
  # -------------------------------------------------------------------------
  echo "==> Fetching vulnerability results..."

  VULNS_ERR=$(mktemp)
  gcloud artifacts docker images list-vulnerabilities \
    "${SCAN_RESOURCE}" --format=json > "${occurrences}" 2> "${VULNS_ERR}" || {
    echo "ERROR: Failed to list vulnerabilities:"
    cat "${VULNS_ERR}"
    rm -f "${VULNS_ERR}"
    exit 1
  }
  rm -f "${VULNS_ERR}"

  # -------------------------------------------------------------------------
  # Tally vulnerabilities by severity.
  # -------------------------------------------------------------------------
  CRITICAL=$(jq '[.[] | select(.vulnerability.effectiveSeverity == "CRITICAL")] | length' "${occurrences}")
  HIGH=$(jq '[.[] | select(.vulnerability.effectiveSeverity == "HIGH")] | length' "${occurrences}")
  MEDIUM=$(jq '[.[] | select(.vulnerability.effectiveSeverity == "MEDIUM")] | length' "${occurrences}")
  LOW=$(jq '[.[] | select(.vulnerability.effectiveSeverity == "LOW")] | length' "${occurrences}")
  TOTAL=$(jq 'length' "${occurrences}")

  echo ""
  echo "==> Vulnerability summary for ${image}"
  echo "    CRITICAL : ${CRITICAL}"
  echo "    HIGH     : ${HIGH}"
  echo "    MEDIUM   : ${MEDIUM}"
  echo "    LOW      : ${LOW}"
  echo "    TOTAL    : ${TOTAL}"

  CRITICAL_TOTAL=$((CRITICAL_TOTAL + CRITICAL))
  HIGH_TOTAL=$((HIGH_TOTAL + HIGH))

  # -------------------------------------------------------------------------
  # GitLab report fragment: this variant's [vulnerabilities] array entries
  # (merged into a single report below).
  # https://gitlab.com/gitlab-org/security-products/security-report-schemas
  # -------------------------------------------------------------------------
  jq --arg image "${image}" '
  [
    .[]
    | .vulnerability as $v
    | ($v.packageIssue // [{}] | .[0] // {}) as $pkg
    | {
        id:       ([$v.shortDescription // "unknown", $pkg.affectedPackage // ""]
                    | join("_")),
        category: "container_scanning",
        severity: (
          { "CRITICAL": "Critical", "HIGH": "High",
            "MEDIUM": "Medium", "LOW": "Low" }
          [$v.effectiveSeverity // ""] // "Unknown"
        ),
        name:        ($v.shortDescription // "Unknown vulnerability"),
        description: ($v.longDescription  // $v.shortDescription // ""),
        location: {
          image:            $image,
          operating_system: (
            ($pkg.affectedCpeUri // "")
            | split(":")
            | if length > 4 then .[3] + " " + .[4] else "unknown" end
          ),
          dependency: {
            package: { name: ($pkg.affectedPackage // "unknown") },
            version: (($pkg.affectedVersion // {}).fullName // "unknown")
          }
        },
        identifiers: [
          (
            {
              type:  "cve",
              name:  ($v.shortDescription // ""),
              value: ($v.shortDescription // "")
            }
            + (
              ((($v.relatedUrl // [])[0] // {}).url // "")
              | if test("^(https?|ftp)://") then {url: .} else {} end
            )
          )
        ],
        links: [($v.relatedUrl // [])[] | select(. != null) | {url}]
      }
  ]' "${occurrences}" > "${workdir}/${target}.report.json"

  # -------------------------------------------------------------------------
  # Cosign-vuln predicate for this variant (consumed by the
  # docker:vulnerability_policy gate and by downstream attestation).
  # -------------------------------------------------------------------------
  if [ -n "${VULN_PREDICATE:-}" ]; then
    predicate=$(predicate_for "${target}")
    echo "==> Generating cosign-vuln predicate for ${target}"
    SCAN_TS=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

    jq --arg image "${image}" --arg ts "${SCAN_TS}" '
    {
      invocation: {
        parameters: [],
        uri:          "https://cloud.google.com/artifact-registry/docs/analysis",
        event_id:     "",
        "builder.id": "GCP On-Demand Scanning"
      },
      scanner: {
        uri:     "https://cloud.google.com/artifact-registry",
        version: "on-demand-scanning",
        result: {
          image: $image,
          vulnerabilities: [
            .[]
            | .vulnerability as $v
            | ($v.packageIssue // [{}] | .[0] // {}) as $pkg
            | {
                severity:         ($v.effectiveSeverity // "UNKNOWN"),
                id:               ($v.shortDescription // ""),
                package:          ($pkg.affectedPackage // "unknown"),
                installedVersion: (($pkg.affectedVersion // {}).fullName // ""),
                fixedVersion:     (($pkg.fixedVersion    // {}).fullName // ""),
                url:              ((($v.relatedUrl // [])[0] // {}).url  // "")
              }
          ]
        }
      },
      metadata: {
        scanStartedOn:  $ts,
        scanFinishedOn: $ts
      }
    }' "${occurrences}" > "${CI_PROJECT_DIR}/${predicate}"

    echo "==> Predicate written to ${predicate}"
  fi
}

for scan_target in ${SCAN_TARGETS}; do
  scan_variant "${scan_target}"
done

# ---------------------------------------------------------------------------
# GitLab Container Scanning report, merging every variant's fragment.
# ---------------------------------------------------------------------------
SCAN_TIME=$(date -u +"%Y-%m-%dT%H:%M:%S")

jq -s --arg scan_time "${SCAN_TIME}" '
(
  {
    id: "gcp-artifact-registry",
    name: "GCP Artifact Registry Vulnerability Scanning",
    version: "latest",
    vendor: { name: "Google Cloud Platform" }
  }
) as $scanner |
{
  version: "15.0.6",
  scan: {
    start_time: $scan_time,
    end_time:   $scan_time,
    status:     "success",
    type:       "container_scanning",
    scanner:    $scanner,
    analyzer:   $scanner
  },
  vulnerabilities: (add // [])
}' "${workdir}"/*.report.json > "${CI_PROJECT_DIR}/${REPORT}"

echo "==> GitLab report written to ${REPORT}"

# ---------------------------------------------------------------------------
# Security gate — fail on CRITICAL or HIGH (optional).
#
# Set [SECURITY_GATE_DISABLED=true] to report findings without failing the
# job (e.g. for the scheduled security scans pipeline that should always
# publish results to the vulnerability dashboard).
# ---------------------------------------------------------------------------
if [ "${SECURITY_GATE_DISABLED:-false}" = "true" ]; then
  echo "==> Security gate disabled (SECURITY_GATE_DISABLED=true)"
  exit 0
fi

GATE_COUNT=$((CRITICAL_TOTAL + HIGH_TOTAL))
if [ "${GATE_COUNT}" -gt 0 ]; then
  echo ""
  echo "SECURITY GATE FAILED: ${CRITICAL_TOTAL} critical + ${HIGH_TOTAL} high vulnerabilities found"
  exit 1
fi

echo "==> Security gate passed (0 critical/high vulnerabilities)"
