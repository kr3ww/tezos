# CI Docker Image Pinning Audit

Goal: identify all Docker image references in CI that are not pinned to an
immutable tag or digest, and assess the risk of each.

There are two layers to audit:

1. **Runner images** — the `image:` field in job YAML; what the GitLab runner
   pulls to execute the job. Declared in `Images_external` /
   `Images.Base_images` in `ci/lib_tezos_ci/tezos_ci.ml`.
2. **Base images used to build our own images** — the `FROM` lines in
   Dockerfiles under `images/base-images/`, plus images run by
   `scripts/ci/build-base-images.sh` at build time. These determine what goes
   _inside_ the images pushed to our registry.

---

## Part A — Runner images (job `image:` field)

### A1. Fully pinned — no action needed

| Image | Pin type | Source |
|-------|----------|--------|
| `aquasec/trivy:0.69.3@sha256:bcc376…` | tag + digest (gold standard) | `tezos_ci.ml:1432` |
| `returntocorp/semgrep-agent:sha-c6cd7cf` | commit SHA tag | `tezos_ci.ml:1422` |
| `nixos/nix:2.22.1` | semver tag | `tezos_ci.ml:1387` |
| `datadog/ci:v4.1.0` | semver tag | `tezos_ci.ml:1409` |
| `hadolint/hadolint:2.12.0-alpine` | semver tag | `tezos_ci.ml:1411` |
| `${GCP_RELEASE_REGISTRY}/tezos/docker-images/ci-docker:v1.13.0` | semver tag | `tezos_ci.ml:1399` |
| `${GCP_RELEASE_REGISTRY}/tezos/docker-images/ci-release:v1.8.0` | semver tag | `tezos_ci.ml:1631` |
| `${GCP_PROTECTED_REGISTRY}/tezos/tezos/debian:*-master-d79172a8` | commit hash | `tezos_ci.ml:1591` |
| `${GCP_PROTECTED_REGISTRY}/tezos/tezos/debian-rust:*-master-d79172a8` | commit hash | `tezos_ci.ml:1591` |
| `${GCP_PROTECTED_REGISTRY}/tezos/tezos/debian-homebrew:*-master-d79172a8` | commit hash | `tezos_ci.ml:1617` |
| `${GCP_PROTECTED_REGISTRY}/tezos/tezos/rockylinux:*-master-d79172a8` | commit hash | `tezos_ci.ml:1607` |
| `${GCP_PROTECTED_REGISTRY}/tezos/tezos/fedora:*-master-d79172a8` | commit hash | `tezos_ci.ml:1613` |
| `${GCP_PROTECTED_REGISTRY}/tezos/tezos/ubuntu:*-master-d79172a8` | commit hash | `tezos_ci.ml:1601` |

`trivy` is the only image pinned by both tag _and_ digest. All others rely on
tag immutability, which is only as strong as the registry's tag-protection
policy.

### A2. Floating / mutable runner image tags — action required

#### `jsonnet:master` (sanity job)

```
${GCP_PROTECTED_REGISTRY}/tezos/tezos/jsonnet:master
```

- **Source**: `tezos_ci.ml:1746` (`Images.jsonnet_master`), used in
  `sanity.ml:141`
- **Risk**: tag moves on every push to the jsonnet image build pipeline; CI
  runs may silently use different images across runs.
- **Fix**: replace `:master` with a commit-hash tag (e.g. `:master-d79172a8`),
  consistent with all other `Base_images` entries.

#### `ci/*:amd64--master` (sanity jobs)

```
${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/prebuild:amd64--master
${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/build:amd64--master
${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/test:amd64--master
```

- **Source**: `tezos_ci.ml:1792–1826` (`Images.CI.mk_ci_image_master`)
- **Risk/intent**: intentionally tracks master for sanity comparison jobs, so a
  floating tag is partly by design. But not reproducible from the YAML alone.
- **Fix options**: (a) add a digest pin queried at generation time, or (b)
  propagate a stable tag from the master pipeline via a variable, similar to
  how `ci_image_tag` works.

#### `build-debian:trixie` / `build-ubuntu:24.04` (compile-sources jobs)

```
${GCP_PROTECTED_REGISTRY}/tezos/tezos/build-debian:trixie
${GCP_PROTECTED_REGISTRY}/tezos/tezos/build-ubuntu:24.04
```

- **Source**: `installation.ml:77` — constructed as
  `Base_images.path_prefix ^ "/" ^ image_name` using a bare distro name,
  **without** the `master-<hash>` suffix that all other `Base_images` carry.
- **Fix**: add `common_version` suffix, consistent with the rest of
  `Base_images`:
  ```ocaml
  ~image_name:("build-debian:trixie-" ^ Tezos_ci.Images.Base_images.common_version)
  ```

---

## Part B — Base images used to build our own images

These are the upstream Docker Hub (or other public registry) images that serve
as `FROM` in the Dockerfiles for the `base_images` pipeline
(`ci/lib_tezos_ci_jobs/base_images.ml`). A supply-chain compromise or silent
tag update here propagates into every image we build and push to our registry.

### B1. Distro base images (`IMAGE_PATH` build-arg)

All `images.debian`, `images.ubuntu`, etc. jobs pass `IMAGE_PATH` as a
`--build-arg IMAGE=` to the Dockerfile. The value is constructed in
`base_images.ml` as `<distro>:$RELEASE`.

| Job | IMAGE_PATH value | Dockerfile |
|-----|-----------------|------------|
| `images.debian` (×3) | `debian:unstable` / `debian:bookworm` / `debian:trixie` | `Dockerfile.debian` |
| `images.ubuntu` (×3) | `ubuntu:22.04` / `ubuntu:24.04` / `ubuntu:25.10` | `Dockerfile.debian` |
| `images.ci-release` | `debian:trixie` | `Dockerfile.debian-release` |
| `images.fedora` (disabled) | `fedora:39` / `fedora:42` | `Dockerfile.rpm` |
| `images.rockylinux` (disabled) | `rockylinux/rockylinux:9` / `rockylinux/rockylinux:10` | `Dockerfile.rpm` |

**All of these are unversioned Docker Hub tags.** `debian:trixie`,
`ubuntu:22.04`, etc. are mutable and updated regularly (security patches, minor
changes). Any `docker pull` may fetch a different layer set than the previous
build.

**Risk**: a malicious or broken package update pushed to the official Docker Hub
image will be silently incorporated into our CI base images on the next
`base_images.daily` pipeline run.

**Fix**: pin each upstream image to its current digest, e.g.:
```
debian:trixie@sha256:<digest>
```
Digests can be obtained with:
```sh
docker manifest inspect debian:trixie | jq '.manifests[] | select(.platform.architecture=="amd64") | .digest'
# or for single-arch images:
docker pull debian:trixie && docker inspect debian:trixie --format '{{index .RepoDigests 0}}'
```
Update digests on a regular cadence (e.g. monthly) or when security patches
are needed.

### B2. Multi-stage images in `Dockerfile.alpine-docker-ci`

This Dockerfile builds the `alpine-docker-ci` image (our CI-in-Docker runner)
using four external images as build stages. Versions are passed via `--build-arg`
from `base_images.ml` / the YAML.

| Stage | Image | Version variable | Current value | Source |
|-------|-------|-----------------|---------------|--------|
| `gcloud` | `gcr.io/google.com/cloudsdktool/google-cloud-cli` | `GCLOUD_VERSION` | `543.0.0` | `base_images.ml`, `Dockerfile.alpine-docker-ci` |
| `hadolint` | `hadolint/hadolint` | `HADOLINT_VERSION` | `2.10.0` | `base_images.ml` |
| `regctl` | `ghcr.io/regclient/regctl` | `REGCTL_VERSION` | `v0.4.3` | `base_images.ml` |
| base | `docker` | `DOCKER_VERSION` | `28.5.1` | `base_images.ml` |

All four are version-tagged but **not digest-pinned**.

**Inconsistency**: `hadolint` appears twice at different versions:
- Inside `Dockerfile.alpine-docker-ci`: `hadolint/hadolint:2.10.0-alpine`
  (baked into the ci-docker image)
- As a standalone runner image in `Images_external` (`tezos_ci.ml:1411`):
  `hadolint/hadolint:2.12.0-alpine`

These should be kept in sync.

### B3. Docker-in-Docker service image

Every `job_docker_authenticated` job runs `docker:${DOCKER_VERSION}-dind` as a
GitLab service. The version is set as:

- `24.0.7` — for all standard image build jobs (`job_docker_authenticated` in
  `tezos_ci.ml:1457`)
- `28.5.1` — for `images.alpine-docker-ci` (matches the `FROM docker:28.5.1`
  base of that Dockerfile)

Both are version-tagged but not digest-pinned. Not a critical risk (Docker
daemon, not code being compiled), but worth noting for completeness.

### B4. `tonistiigi/binfmt` — QEMU emulator for cross-platform builds

Used in `scripts/ci/build-base-images.sh` to enable `linux/arm64` emulation on
amd64 runners:

```sh
BINFMT_VERSION=9.2.2-52
docker run --privileged --rm "tonistiigi/binfmt:qemu-v${BINFMT_VERSION}" --install "arm64"
```

- Version-pinned (`9.2.2-52`) but not digest-pinned.
- Runs with `--privileged`, so a compromised image could affect the host runner.
- **Higher risk than most**: privileged execution + Docker Hub image.
- **Fix**: add a digest pin.

### B5. `curl https://sh.rustup.rs` in `Dockerfile.debian-build`

```dockerfile
RUN curl -s https://sh.rustup.rs > rustup-init.sh && \
    chmod +x rustup-init.sh && \
    ./rustup-init.sh --profile minimal \
      --default-toolchain "$recommended_rust_version" -y
```

- The rustup **toolchain version** is pinned via `recommended_rust_version` from
  `scripts/version.sh` (currently `1.88.0`).
- The **installer script itself** (`sh.rustup.rs`) is fetched from the internet
  with no version pin or hash check. A compromised or modified
  `sh.rustup.rs` would be executed undetected.
- **Fix**: either vendor the installer (commit a specific version of
  `rustup-init.sh` alongside the Dockerfile, similar to how
  `homebrew_install.sh` is handled), or add a SHA-256 checksum verification:
  ```sh
  curl -s https://sh.rustup.rs -o rustup-init.sh
  echo "<known-sha256>  rustup-init.sh" | sha256sum -c
  ```

### B6. `homebrew_install.sh` (Dockerfile.debian-homebrew)

```dockerfile
COPY scripts/packaging/homebrew_install.sh /tmp
RUN /tmp/homebrew_install.sh
```

The file header reads:

> _This is a copy of the Homebrew installation script, to mitigate supply-chain
> attacks. It was obtained with `curl -fsSL
> https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh`._

The script is vendored (committed in the repo), which is the right mitigation.
However:
- It was fetched from `HEAD` (no pinned commit or tag), so the version is
  untracked.
- The script itself downloads and installs Homebrew from GitHub at runtime.

**Risk**: lower than an unpinned `curl | sh` because the installer is
committed, but the installed Homebrew version and its packages are still
resolved at build time from whatever is current on GitHub.

---

## Summary of action items

| Priority | Item | Location | Fix |
|----------|------|----------|-----|
| **High** | Distro base images (`debian:*`, `ubuntu:*`) unversioned | `base_images.ml` (IMAGE_PATH) | Pin all to digest |
| **High** | `tonistiigi/binfmt` runs privileged, no digest | `build-base-images.sh:6,33` | Add digest pin |
| **High** | `curl https://sh.rustup.rs` — no hash check on installer | `Dockerfile.debian-build:46` | Vendor installer or add SHA-256 check |
| **Medium** | `jsonnet:master` floating tag (runner image) | `tezos_ci.ml:1746` | Pin to `jsonnet:master-<hash>` |
| **Medium** | `build-debian:trixie` / `build-ubuntu:24.04` missing hash suffix | `installation.ml:77,87,94,101` | Append `common_version` |
| **Medium** | `hadolint` version mismatch (2.10.0 vs 2.12.0) | `Dockerfile.alpine-docker-ci` vs `tezos_ci.ml:1411` | Align to same version |
| **Medium** | `Dockerfile.alpine-docker-ci` build stages not digest-pinned | `Dockerfile.alpine-docker-ci` | Add `@sha256` to all 4 FROM lines |
| **Low** | `docker:*-dind` service not digest-pinned | `tezos_ci.ml:1457`, `base_images.ml` | Add digest pin |
| **Low** | `ci/*:amd64--master` floating tags (runner images) | `tezos_ci.ml:1793–1795` | Add digest or propagate via pipeline var |
| **Enhancement** | Add digest pins to all semver-tagged external runner images | `tezos_ci.ml:1387–1411` | Pin like `trivy` (tag + digest) |
