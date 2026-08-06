# Release vulnerability policy

OPA/Rego policy enforced as a release gate on Octez Docker images.

## Files

- `vulnerabilities.rego` — the policy. Denies a release when the image
  carries a `CRITICAL`/`HIGH` vulnerability that is not acknowledged.
- `acknowledged_vulnerabilities.rego` — the waiver list, as a same-package
  Rego value consumed by the policy.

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
```

## Adding a waiver

Edit `acknowledged_vulnerabilities.rego`. Prefer upgrading the affected
package over waiving; always set an `expires` date and link a tracking
issue unless the finding is provably permanent. See the comments in that
file for the schema.
