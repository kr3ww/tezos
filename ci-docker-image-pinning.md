# CI Docker Image Pinning Audit

Goal: identify all Docker image references in CI that are not pinned to an
immutable tag or digest, and assess the risk of each.

All image declarations live in the OCaml sources under `ci/` (never edit the
generated YAML directly). The canonical source of truth for external images is
`Images_external` in `ci/lib_tezos_ci/tezos_ci.ml`.

---

## 1. Fully pinned — no action needed

These images are already pinned to an immutable reference.

| Image | Pin type | Source |
|-------|----------|--------|
| `aquasec/trivy:0.69.3@sha256:bcc376…` | tag + digest | `tezos_ci.ml:1432` |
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

**Note on `trivy`**: it is the only image pinned by both tag _and_ digest —
the gold standard. All other images rely solely on tag immutability, which is
only as strong as the registry's tag-protection policy.

---

## 2. Floating / mutable tags — action required

These references resolve to a tag that can be silently overwritten.

### 2a. `jsonnet:master` — used in sanity job

```
${GCP_PROTECTED_REGISTRY}/tezos/tezos/jsonnet:master
```

- **Defined**: `tezos_ci.ml:1744–1747` (`Images.jsonnet_master`)
- **Used by**: `sanity.ml:141` (`oc.check_jsonnet_linting` job)
- **Risk**: any push to the `master` branch of the jsonnet image build pipeline
  silently moves this tag; a CI run may use a different image from the one used
  the day before without any change to the CI code.
- **Fix**: replace `:master` with a commit-hash tag (e.g. `:master-d79172a8`),
  consistent with how all other `Base_images` are pinned.

### 2b. `ci/*:amd64--master` — used in sanity jobs

```
${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/prebuild:amd64--master
${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/build:amd64--master
${GCP_PROTECTED_REGISTRY}/tezos/tezos/ci/test:amd64--master
```

- **Defined**: `tezos_ci.ml:1792–1826` (`Images.CI.mk_ci_image_master`,
  `prebuild_master`, `build_master`, `test_master`)
- **Used by**: sanity jobs that need to compare the current MR's build output
  against the current master's CI image.
- **Risk**: same as `jsonnet:master` — the tag moves on every master push.
  A CI regression introduced to the master CI image may affect sanity job
  results before developers notice.
- **Mitigation**: the intent here is to track master closely (sanity comparison),
  so a floating tag is partially intentional. However, the floating tag means
  the exact image used is not reproducible from the YAML alone.
- **Fix options**:
  1. Accept the mutable tag but add a digest pin (digest can be queried at
     generation time with `docker manifest inspect`).
  2. Introduce a variable (e.g. `CI_MASTER_IMAGE_TAG`) updated by the
     master pipeline, similar to how `ci_image_tag` is propagated via dotenv.

### 2c. `build-debian:trixie` and `build-ubuntu:24.04` — used in compile-sources jobs

```
${GCP_PROTECTED_REGISTRY}/tezos/tezos/build-debian:trixie
${GCP_PROTECTED_REGISTRY}/tezos/tezos/build-ubuntu:24.04
```

- **Defined**: constructed inline in `installation.ml:77` using
  `Base_images.path_prefix ^ "/" ^ image_name` where `image_name` is the raw
  distro string, **without** the `master-<hash>` suffix that all other
  `Base_images` entries carry.
- **Used by**: `job_compile_sources_doc_latest_debian`,
  `job_compile_sources_doc_latest_ubuntu`, `job_compile_sources_doc`
  (`installation.ml:82–101`)
- **Risk**: these tags are structurally inconsistent with the rest of
  `Base_images`. If the registry allows tag overwriting (or periodically
  refreshes `:trixie`/`:24.04`), jobs will silently use a different image.
- **Fix**: apply the same `common_version` suffix as the rest of `Base_images`:
  ```ocaml
  (* Before *)
  ~image_name:"build-debian:trixie"
  (* After *)
  ~image_name:("build-debian:trixie-" ^ Tezos_ci.Images.Base_images.common_version)
  ```
  Or, if `build-debian` and `build-ubuntu` images are not versioned together
  with `common_version`, expose a dedicated `build_version` constant in
  `Base_images` and use it here.

---

## 3. Dynamically constructed at runtime — acceptable

These images are built within the same pipeline run; the exact tag is written
into a dotenv artifact and consumed by downstream jobs. They are effectively
pinned to the current commit.

| Variable | Built by |
|----------|----------|
| `${ci_image_name}/prebuild:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${ci_image_name}/build:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${ci_image_name}/test:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${ci_image_name}/e2etest:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${ci_image_name}/runtime:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${ci_image_name}/monitoring:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${ci_image_name}/release-page:${ci_image_tag}` | `oc.docker:ci:amd64/arm64` |
| `${client_libs_dependencies_image_name}:${client_libs_dependencies_image_tag}` | `oc.docker:client-libs-dependencies` |
| `${jsonnet_image_name}:${jsonnet_image_tag}` | `oc.docker:jsonnet:amd64` |
| `${rust_sdk_bindings_image_name}:${rust_sdk_bindings_image_tag}` | `oc.docker:rust-sdk-bindings:amd64` |
| `$DEP_IMAGE:${RELEASE}-${CI_COMMIT_REF_SLUG}-${CI_COMMIT_SHORT_SHA}` | packaging build jobs |

---

## 4. GitLab-managed runner images — limited control

```
macos-15-xcode-16
macos-26-xcode-26
```

- **Defined**: `tezos_ci.ml:1427` (`Images_external.macosx_15`);
  `homebrew.ml:61` adds `macos-26-xcode-26` via a matrix variable.
- These are GitLab SaaS runner image names, not Docker images. No digest
  pinning is possible. The tag format `macos-15-xcode-16` refers to a specific
  macOS + Xcode version combination managed by GitLab and does not move
  arbitrarily, but it is not cryptographically immutable.
- **No action required** unless GitLab changes its versioning policy.

---

## 5. Summary of action items

| Priority | Item | File | Fix |
|----------|------|------|-----|
| Medium | `jsonnet:master` floating tag | `tezos_ci.ml:1746` | Pin to `jsonnet:master-<hash>` |
| Medium | `build-debian:trixie` / `build-ubuntu:24.04` unversioned | `installation.ml:77,87,94,101` | Append `common_version` suffix |
| Low | `ci/*:amd64--master` floating tags | `tezos_ci.ml:1793–1795` | Add digest pin or propagate via variable from master pipeline |
| Enhancement | Add digest pins to semver-tagged external images | `tezos_ci.ml:1387–1411` | Query digests and pin like `trivy` |
