# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Release gate policy for Octez Docker images.
#
# Input: the cosign-vuln predicate produced by
# [scripts/ci/container_scanning_gcp.sh] (the same document that is
# attached to released images as a [--type vuln] cosign attestation).
# Its shape is:
#
#   {
#     "scanner": {
#       "result": {
#         "image": "...",
#         "vulnerabilities": [
#           { "severity": "CRITICAL", "id": "CVE-...",
#             "package": "...", "installedVersion": "...",
#             "fixedVersion": "...", "url": "..." }
#         ]
#       }
#     }
#   }
#
# A release is denied when a vulnerability whose severity is in
# [blocking_severities] is present and is NOT explicitly acknowledged in
# the [acknowledged_vulnerabilities] list (defined in
# acknowledged_vulnerabilities.rego, same package).
# Acknowledged-but-still-present vulnerabilities are reported as warnings so
# they stay visible in the job log.

package main

import future.keywords.contains
import future.keywords.if
import future.keywords.in

# Severities that block a release unless explicitly acknowledged.
blocking_severities := {"CRITICAL", "HIGH"}

# All vulnerabilities reported by the scanner (empty when the predicate
# carries no [vulnerabilities] array).
vulnerabilities := vs if {
	vs := input.scanner.result.vulnerabilities
} else := []

# IDs that are acknowledged and whose acknowledgement has not expired.
acknowledged contains id if {
	some ack in acknowledged_vulnerabilities
	id := ack.id
	not ack_expired(ack)
}

# An acknowledgement with an [expires: "YYYY-MM-DD"] field is expired once
# the current UTC date is past it. Acknowledgements without [expires] never
# expire (use sparingly).
ack_expired(ack) if {
	expires_ns := time.parse_rfc3339_ns(sprintf("%sT00:00:00Z", [ack.expires]))
	time.now_ns() > expires_ns
}

# Deny: a blocking-severity vulnerability that is not acknowledged.
# [acknowledged[v.id]] tests set membership; it is undefined (i.e. false
# under [not]) when [v.id] is not waived.
deny contains msg if {
	some v in vulnerabilities
	blocking_severities[upper(v.severity)]
	not acknowledged[v.id]
	msg := sprintf(
		"%s vulnerability %s in package %s (installed %s, fixed %s) is not acknowledged: %s",
		# [v["package"]] (not [v.package]): [package] is a reserved Rego keyword.
		[upper(v.severity), v.id, v["package"], v.installedVersion, v.fixedVersion, v.url],
	)
}

# Warn: a blocking-severity vulnerability that IS acknowledged. Kept visible
# so reviewers periodically reassess the waiver list.
warn contains msg if {
	some v in vulnerabilities
	blocking_severities[upper(v.severity)]
	acknowledged[v.id]
	msg := sprintf(
		"%s vulnerability %s in package %s is acknowledged (waiver in scripts/ci/policy/acknowledged_vulnerabilities.rego)",
		[upper(v.severity), v.id, v["package"]],
	)
}
