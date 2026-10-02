# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Unit tests for vulnerabilities.rego, run with [conftest verify] by
# docker_verify_vulnerabilities.sh before every gate evaluation.
# The predicate is mocked with [with input as] and the waiver list with
# [with acknowledged_vulnerabilities as].

package main

import future.keywords.if

critical_vuln := {
	"severity": "CRITICAL",
	"id": "CVE-2026-0001",
	"package": "libtest",
	"installedVersion": "1.0-r0",
	"fixedVersion": "1.0-r1",
	"url": "https://example.com/CVE-2026-0001",
}

predicate(vulns) := {"scanner": {"result": {
	"image": "registry.example/tezos/tezos:test",
	"vulnerabilities": vulns,
}}}

# Waiver for [critical_vuln]; [extra] adds/overrides fields (e.g. expires).
waiver(extra) := object.union(
	{"id": "CVE-2026-0001", "reason": "test waiver"},
	extra,
)

# Pass: a predicate without a [vulnerabilities] key (clean GCP scan).
test_missing_vulnerabilities_key_passes if {
	count(deny) == 0 with input as {"scanner": {"result": {"image": "img"}}}
}

# Pass: an empty vulnerability list.
test_empty_scan_passes if {
	count(deny) == 0 with input as predicate([])
}

# Pass: severities below the blocking set do not deny.
test_non_blocking_severity_passes if {
	v := object.union(critical_vuln, {"severity": "MEDIUM"})
	count(deny) == 0 with input as predicate([v])
}

# Deny: an unacknowledged CRITICAL.
test_unacknowledged_critical_denies if {
	count(deny) == 1 with input as predicate([critical_vuln])
}

# Deny: severity matching is case-insensitive ("high" blocks like "HIGH").
test_severity_matching_is_case_insensitive if {
	v := object.union(critical_vuln, {"severity": "high"})
	count(deny) == 1 with input as predicate([v])
}

# Deny: a waiver past its [expires] date no longer acknowledges.
test_expired_waiver_denies if {
	count(deny) == 1 with input as predicate([critical_vuln])
		with acknowledged_vulnerabilities as [waiver({"expires": "2020-01-01"})]
}

# Deny: a waiver for a different id does not acknowledge this one.
test_waiver_for_other_id_denies if {
	count(deny) == 1 with input as predicate([critical_vuln])
		with acknowledged_vulnerabilities as [{
			"id": "CVE-2026-9999",
			"reason": "unrelated",
		}]
}

# Warn (not deny): a valid, unexpired waiver.
test_valid_waiver_warns_instead_of_denying if {
	acks := [waiver({"expires": "2099-01-01"})]
	count(deny) == 0 with input as predicate([critical_vuln])
		with acknowledged_vulnerabilities as acks
	count(warn) == 1 with input as predicate([critical_vuln])
		with acknowledged_vulnerabilities as acks
}

# Warn (not deny): a waiver without [expires] never expires.
test_permanent_waiver_warns_instead_of_denying if {
	acks := [waiver({})]
	count(deny) == 0 with input as predicate([critical_vuln])
		with acknowledged_vulnerabilities as acks
	count(warn) == 1 with input as predicate([critical_vuln])
		with acknowledged_vulnerabilities as acks
}
