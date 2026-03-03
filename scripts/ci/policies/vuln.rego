# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Rego policy for container vulnerability gating via conforma (ec).
#
# Conforma fetches in-toto attestations from the OCI registry, verifies
# their cosign signature, then evaluates this policy against the
# attestation data.  The input structure is:
#
#   input.attestations[].statement.predicateType  — attestation type URI
#   input.attestations[].statement.predicate      — the predicate payload
#
# For cosign-vuln predicates produced by Trivy, the vulnerability
# results live at:
#
#   predicate.scanner.result.Results[].Vulnerabilities[]
#
# Each Vulnerability object has at least:
#   VulnerabilityID, PkgName, InstalledVersion, Severity
#   and optionally FixedVersion, Title.
#
# Usage (via CI):
#   ec validate image --image <ref> --public-key key.pem \
#     --policy scripts/ci/policies/policy.yaml --ignore-rekor

package main

import rego.v1

# Cosign-vuln predicate type URI
_vuln_predicate_type := "cosign.sigstore.dev/attestation/vuln/v1"

# Collect all attestations whose predicateType matches cosign-vuln.
_vuln_attestations := [att |
	some att in input.attestations
	att.statement.predicateType == _vuln_predicate_type
]

# -----------------------------------------------------------------
# deny: blocks the pipeline (non-zero exit from ec)
# -----------------------------------------------------------------

# Deny if no vulnerability scan attestation exists on the image.
# This ensures that every release image has been scanned.
deny contains result if {
	count(_vuln_attestations) == 0
	result := {
		"code": "vuln.missing_attestation",
		"msg": "No vulnerability scan attestation found on image",
	}
}

# Deny when a CRITICAL vulnerability is present.
deny contains result if {
	some att in _vuln_attestations
	some scan_result in att.statement.predicate.scanner.result.Results
	some vuln in scan_result.Vulnerabilities
	vuln.Severity == "CRITICAL"
	result := {
		"code": "vuln.critical",
		"msg": sprintf(
			"CRITICAL vulnerability %s in package %s %s (fixed in %s) — %s",
			[
				vuln.VulnerabilityID,
				vuln.PkgName,
				vuln.InstalledVersion,
				object.get(vuln, "FixedVersion", "no fix available"),
				object.get(vuln, "Title", "no title"),
			],
		),
	}
}

# -----------------------------------------------------------------
# warn: informational, does not block the pipeline
# -----------------------------------------------------------------

# Warn when a HIGH vulnerability is found.  These should be tracked
# and remediated but do not gate the release.
warn contains result if {
	some att in _vuln_attestations
	some scan_result in att.statement.predicate.scanner.result.Results
	some vuln in scan_result.Vulnerabilities
	vuln.Severity == "HIGH"
	result := {
		"code": "vuln.high",
		"msg": sprintf(
			"HIGH vulnerability %s in package %s %s (fixed in %s)",
			[
				vuln.VulnerabilityID,
				vuln.PkgName,
				vuln.InstalledVersion,
				object.get(vuln, "FixedVersion", "no fix available"),
			],
		),
	}
}
