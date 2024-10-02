# Octez base Docker images

This directory contains different Docker images and artefacts used in
[Octez](https://gitlab.com/tezos/tezos) CI jobs:

- `zcash-params/` contains the Sapling parameters
- `scripts/` contains miscellaneous scripts

## Dockerfiles

The images defined in this directory are used in the CI pipelines of
[Octez](https://gitlab.com/tezos/tezos), and as base images for the
[Octez Docker distribution](https://hub.docker.com/r/tezos/tezos).

All images except `e2etest`, are built on top of each
other, such that the contents of image N is also in N+1[^1]. The image
`e2etest` is built on top of
`dependencies` and additionally copies some binaries from
`build`:

```mermaid
graph TB
  dependencies -->|FROM| prebuild
  dependencies -->|FROM| e2etest
  prebuild -->|FROM| build
  build -->|FROM| test
  test -.->|COPY bisect-ppx-report, ocamlformat| e2etest
```

The images, their content and intended usage, are:

| Image          | Contents                           | Usage                             |
|----------------|------------------------------------|-----------------------------------|
| `dependencies` | run-time libraries + zcash-params  | distributing Octez executables    |
| `prebuild`     | OCaml + opam package cache + Cargo | CI: OPAM installability tests     |
| `build`        | opam packages                      | CI: Building Octez                |
| `test`         | Python + NVM + ShellCheck          | CI: Octez tests and documentation |
| `e2etest`      | `eth-cli` + cast                   | CI: Octez integration tests       |

For more details on the contents and usage of each image, see the
header comment of each corresponding layer in the Dockerfile.

## Adding OPAM dependencies

The images built in this repository are used to in the CI of
[tezos/tezos](https://gitlab.com/tezos/tezos). To update the
dependencies for `tezos/tezos`, these images have to be modified. For an
in-depth guide, see the Tezos technical documentation's guide on [how
to add or update opam
dependencies](https://tezos.gitlab.io/developer/contributing-adding-a-new-opam-dependency.html).

## Poetry files

`poetry.lock` and `pyproject.toml` defines the Python environment used
to build the Octez documentation. This environment is installed in the
image `test` and used in the Octez CI to
build documentation.

[^1]: There are exceptions. For instance, the
    `prebuild` image contains the sources of the
    OPAM packages from `packages/`, which are used in the `opam` tests
    of `tezos/tezos`. However, they serve no use and are not present
    in the images that build on top of it
    (`build` etc).


### Docker image names:


#### Octez Distribution Docker images (not used in CI): SHOULD NOT APPEAR IN LOGS

created from scripts/ci/docker_initialize.sh (TODO mv to other file the distribution tasks at the end of the script)

us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/build:bruno_datadog-trace
us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/debug:bruno_datadog-trace
us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/bare:bruno_datadog-trace
us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos:bruno_datadog-trace

#### CI images

Image us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/runtime:amd64--30b683c9eb8f215870a43c0ffa03b588ea243a25 does not exists in the registry, re-build.
Image us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/prebuild:amd64--30b683c9eb8f215870a43c0ffa03b588ea243a25 does not exists in the registry, re-build.
Image us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/build:amd64--30b683c9eb8f215870a43c0ffa03b588ea243a25 does not exists in the registry, re-build.
Image us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/test:amd64--30b683c9eb8f215870a43c0ffa03b588ea243a25 does not exists in the registry, re-build.
Image us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/e2etest:amd64--30b683c9eb8f215870a43c0ffa03b588ea243a25 does not exists in the registry, re-build.


### KT

images/

- CI/
- rust-toolchain
- jsonnet
- client-libs dependencies

images/ci


- list of images (in order) TODO write dependencies
ci/runtime
ci/prebuild
ci/build
ci/test
ci/e2etest


- images/ci/Dockerfile: builds all CI Docker images

- for each family of images, there are 2 scripts:

- one for local build
- a second for CI build (that calls the first script): ci_*

ex. for CI images:
images/create_ci_images.sh
images/ci_create_ci_images.sh


### local build

- debug: gnu-getopt
- ../create_ci_images.sh --layer-targets runtime (datadog-ci in =runtime= image)
- to run docker image:
=docker run -it us-central1-docker.pkg.dev/nl-gitlab-runner/protected-registry/tezos/tezos/ci/runtime:amd64--dd60e958f0001b2cd30dab4d4841eb0011e6290a=
