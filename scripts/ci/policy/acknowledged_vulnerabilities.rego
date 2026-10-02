# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# Acknowledged (waived) vulnerabilities for released Octez Docker images.
#
# This is the waiver list consumed by vulnerabilities.rego (same [main]
# package). A waiver means: "we know about this CRITICAL/HIGH finding, it
# is accepted for release". Keeping the list in Rego (rather than an
# external data file) avoids any ambiguity about how conftest roots loaded
# data — the value is simply in scope for the policy.
#
# Each entry is an object:
#
#   {
#     "id": "CVE-2026-12345",     # required: scanner vulnerability id
#     "reason": "why accepted",   # required: be specific, link an issue
#     "expires": "2026-12-31",    # optional: UTC date the waiver expires.
#   }                             #   Omit only for genuinely permanent
#                                 #   findings (e.g. won't-fix upstream).
#
# Review checklist before adding a waiver:
#   - prefer fixing/upgrading the package over waiving;
#   - always set [expires] unless the finding is provably permanent;
#   - link a tracking issue in [reason] so the waiver can be revisited.

package main

acknowledged_vulnerabilities := [
	# Example (commented out — keep the list empty when there is nothing to waive):
	# {
	# 	"id": "CVE-2026-12345",
	# 	"reason": "Not exploitable: affected code path unreachable. See #1234.",
	# 	"expires": "2026-12-31",
	# },
]
