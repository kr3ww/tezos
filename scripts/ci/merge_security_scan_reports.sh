#!/bin/sh

set -e

jq -s '
  {
    version: .[0].version,
    scan: .[0].scan,
    vulnerabilities: map(.vulnerabilities[]),
    remediations: map(.remediations[])
  }
' gl-container-scanning-*-report.json > gl-container-scanning-report.json
