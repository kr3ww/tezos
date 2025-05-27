#!/bin/bash
set -u

IMAGE=tezos/tezos
TAGS=("master" "latest" "octez-v22.0-rc3" "octez-evm-node-v0.25")

touch report.container.scanning.json
touch report.codequality.json

for TAG in "${TAGS[@]}"; do
  echo "================="
  echo "SCANNING IMAGE: $IMAGE:$TAG"
  echo "================="
  ./trivy image --scanners vuln,secret,misconfig --list-all-pkgs --format json --output "scanresult.image.$TAG.json" "$IMAGE:$TAG"
done
echo "================="
echo "SCANNING CODEBASE"
echo "================="
./trivy filesystem --scanners vuln,secret,misconfig --list-all-pkgs --format json --output "scanresult.codebase.json" .

echo "================"
echo "SBOMs GENERATION"
echo "================"
for TAG in "${TAGS[@]}"; do
  ./trivy convert --scanners vuln --format cyclonedx --output "sbom.image.$TAG.cdx" "scanresult.image.$TAG.json"
done
./trivy convert --scanners vuln --format cyclonedx --output "sbom.codebase.cdx" "scanresult.codebase.json"

echo "=========================="
echo "CONTAINER SCANNING REPORTS"
echo "=========================="
# Update @contrib/gitlab.tpl to manage report aggregation compatibility: unique id given
# Report schema: https://gitlab.com/gitlab-org/security-products/security-report-schemas/-/blob/master/dist/container-scanning-report-format.json
sed -i 's/"id": "{{ .VulnerabilityID }}",/"id": "{{ uuidv4 }}",/g' contrib/gitlab.tpl
# This template modification will add the package name after the image name to avoid GitLab Deduplication process
# https://docs.gitlab.com/user/application_security/vulnerability_report/pipeline/#deduplication-process
# shellcheck disable=SC2016
sed -i 's/"image": "{{ $image }}"/"image": "{{ $image }}:{{ .PkgName }}"/g' contrib/gitlab.tpl
# Container scanning reports
# Template: https://github.com/aquasecurity/trivy/blob/main/contrib/gitlab.tpl
for TAG in "${TAGS[@]}"; do
  ./trivy convert --format template --template "@contrib/gitlab.tpl" --output "report.container.scanning.$TAG.json" "scanresult.image.$TAG.json"
done
# Container scanning report aggregation
jq -s '
  {
    TAG: .[0].TAG,
    scan: .[0].scan,
    vulnerabilities: map(.vulnerabilities[]),
    remediations: map(.remediations[])
  }
' report.container.scanning.*.json > report.container.scanning.json

echo "===================="
echo "CODE QUALITY REPORTS"
echo "===================="
# Template: https://github.com/aquasecurity/trivy/blob/main/contrib/gitlab-codequality.tpl
for TAG in "${TAGS[@]}"; do
  ./trivy convert --format template --template "@contrib/gitlab-codequality.tpl" --output "report.codequality.image.$TAG.json" "scanresult.image.$TAG.json"
done
./trivy convert --format template --template "@contrib/gitlab-codequality.tpl" --output "report.codequality.codebase.json" "scanresult.codebase.json"
# Code quality report aggregation
jq -s 'add' report.codequality.*.json > report.codequality.json

# Print reports
for TAG in "${TAGS[@]}"; do
  echo "================="
  echo "IMAGE SCANNED: $IMAGE:$TAG"
  echo "================="
  ./trivy image --scanners vuln,secret,misconfig --exit-code 1 --severity HIGH,CRITICAL $IMAGE
done
echo "================"
echo "CODEBASE SCANNED"
echo "================"
./trivy filesystem --scanners vuln,secret,misconfig --exit-code 1 --severity HIGH,CRITICAL .

exit 0
