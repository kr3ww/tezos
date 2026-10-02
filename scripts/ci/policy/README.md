# Release vulnerability policy

OPA/Rego policy enforced as a release gate on Octez Docker images.

## Files

- `vulnerabilities.rego` — the policy. Denies a release when the image
  carries a `CRITICAL`/`HIGH` vulnerability that is not acknowledged.
- `acknowledged_vulnerabilities.rego` — the waiver list, as a same-package
  Rego value consumed by the policy.
- `vulnerabilities_test.rego` — Rego unit tests for the policy, run with
  `conftest verify` by `docker_verify_vulnerabilities.sh` before every gate
  evaluation (deny/waiver/expiry logic is regression-tested on every run).

## Input

The policy is evaluated against the **cosign-vuln predicate** produced by
`scripts/ci/container_scanning_gcp.sh` — the same document attached to
released images as a `cosign attest --type vuln` attestation. This is the
asset consumers can independently verify with
`cosign verify-attestation --type vuln`.

## Running locally

The wrapper script runs conftest via `docker run`, but you can also install
the [conftest][conftest] binary and invoke it directly. Use the same version
the CI job pins (`v0.56.0`):

```sh
curl -sSL -o conftest.tar.gz \
  https://github.com/open-policy-agent/conftest/releases/download/v0.56.0/conftest_0.56.0_Linux_x86_64.tar.gz
tar xzf conftest.tar.gz conftest && sudo mv conftest /usr/local/bin/
```

[conftest]: https://www.conftest.dev/

```sh
# Against the predicate artifact produced by the container_scanning job:
scripts/ci/docker_verify_vulnerabilities.sh vuln-predicate.json

# Against the attestation actually attached to a released image
# (fetches + verifies it with cosign first):
GCP_SIGN_KEY_URL=https://keyserver.nomadic-labs.com/cosign/nl-prod-docker-sign-key.pem \
  scripts/ci/docker_verify_vulnerabilities.sh --image tezos/tezos:latest

# Or run conftest directly:
conftest test --policy scripts/ci/policy vuln-predicate.json

# Run the policy unit tests only:
conftest verify --policy scripts/ci/policy
```

## Canary validation (scanner side)

The unit tests validate the policy logic on synthetic predicates; they
cannot prove that GCP's real scanner output (severity values, CVE ids)
matches what the policy expects. To validate that end-to-end, scan a
deliberately outdated image and check that the gate denies:

```sh
# GCP_IMAGE overrides the scanned image; pick an old released tag in the
# GCP release registry (stale base image, accumulated CRITICAL/HIGHs).
GCP_IMAGE="${GCP_RELEASE_REGISTRY}/tezos/tezos:octez-v20.1" \
  scripts/ci/container_scanning_gcp.sh report.json canary-predicate.json

scripts/ci/docker_verify_vulnerabilities.sh canary-predicate.json  # must FAIL
```

Then add a throwaway waiver for one reported CVE in
`acknowledged_vulnerabilities.rego` (with a future `expires`) and re-run:
the gate must now warn for that CVE instead of denying it. Do not commit
the throwaway waiver. This is a one-off validation to record in the MR —
do not wire it as a permanent job: an outdated image fails by design.

## Adding a waiver

Edit `acknowledged_vulnerabilities.rego`. Prefer upgrading the affected
package over waiving; always set an `expires` date and link a tracking
issue unless the finding is provably permanent. See the comments in that
file for the schema.
