# Docker build for the testnet experiment tools

This directory is a standalone fork of the root Octez Docker distribution
build (`build.Dockerfile`, `Dockerfile` and `scripts/create_docker_image.sh`
at the repository root), trimmed down to build the images used by the testnet
experiment tools with plain `docker build`.

Being a fork, it does not automatically follow changes to the root build.

## Warning: drift from the root build (#8357)

Issue #8357 removed the internal rust-toolchain image from the root build.
The changes below have NOT been ported here and must be taken into account
when updating or re-syncing this build:

- !22409 merged the `RUST_TOOLCHAIN_IMAGE_NAME` + `RUST_TOOLCHAIN_IMAGE_TAG`
  pair into a single full reference, `RUST_TOOLCHAIN_IMAGE`; the root
  `create_docker_image.sh` now takes `--rust-toolchain-image`.
- !22410 builds the EVM artifacts directly `FROM debian-rust:trixie` and
  requires `--rust-toolchain-image` for with-EVM targets. It also dropped the
  `rust_toolchain_image_name` export from `scripts/version.sh`, which the
  `create_docker_image.sh` here sources.
- !22430 deleted the internal rust-toolchain image entirely
  (`images/rust-toolchain/` and its `oc.docker:rust-toolchain` builder job):
  `<registry>/tezos/tezos/rust-toolchain:*` images are no longer published
  and existing tags will be garbage-collected by the registry retention
  policy.

Impact on this directory: the `RUST_TOOLCHAIN_IMAGE_NAME` /
`RUST_TOOLCHAIN_IMAGE_TAG` plumbing (positional arguments `$8`/`$9` of
`create_docker_image.sh`, forwarded to `build.Dockerfile` ARGs) is dead code —
the ARGs are declared but consumed by no stage (this build has no
`layer2-builder` stage) — and any value passed would now name an image that no
longer exists. Drop it when syncing.

Unrelated to #8357 but relevant to a wholesale re-sync: the root build has
since moved from plain `docker build` to `docker buildx bake`
(`docker-bake.hcl`), with the runtime and build-dependencies images passed as
explicit full references.

Also part of #8281: the CI images this build starts FROM are now the static
`alpine-*` suite (`images/ci/ci-images.hcl`), not the per-pipeline `ci/*`
images tagged by input hash. `create_docker_image.sh` here no longer computes
an input-hash tag; its `$3`/`$4` default to the registry and tag of a local
bake (`octez-local-ci` / `latest`). To build FROM the images the CI uses, pass
the protected-registry reference and the `base_images_tag` value from
`ci/lib_tezos_ci/tezos_ci.ml`.

## Warning: drift from the root build (#8223)

Issue #8223 removed the EVM artifacts from the root build entirely: the root
`build.Dockerfile` no longer has `layer2-builder` / `with-evm-artifacts`
stages nor a `RUST_TOOLCHAIN_IMAGE` ARG, the root `Dockerfile` no longer
copies `evm_kernel` files into the published images, and the root
`create_docker_image.sh` / `scripts/ci/docker_release.sh` no longer take
`--rust-toolchain-image`.

Impact on this directory: on top of the dead plumbing described in the #8357
section above, the `evm_kernel` copies in the `Dockerfile` here (fed by no
stage) and the `without-evm-artifacts` stage naming are now pure drift from
the root build. This directory's EVM leftovers are to be cleaned up
separately.
