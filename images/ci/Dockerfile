# runtime dependencies
#
# This image includes
# - alpine
# - runtime dependencies (libraries linked at load time of the process)
#
# This image is intended for
# - distributing the Tezos binaries in
# - building the CI images on top of it in the image stack (see README.md)

ARG BUILD_IMAGE
# hadolint ignore=DL3006
FROM ${BUILD_IMAGE} as runtime

# We must re-introduce BUILD_IMAGE in the scope to use it in the label.
ARG BUILD_IMAGE
LABEL org.opencontainers.image.base.name="${BUILD_IMAGE}"

# Use alpine /bin/ash and set shell options
# See https://docs.docker.com/build/building/best-practices/#using-pipes
SHELL ["/bin/ash", "-euo", "pipefail", "-c"]

# Open Container Initiative
# https://github.com/opencontainers/image-spec/blob/main/annotations.md
LABEL org.opencontainers.image.authors="contact@nomadic-labs.com" \
      org.opencontainers.image.description="Octez - GitLab CI docker image" \
      org.opencontainers.image.documentation="https://tezos.gitlab.io/" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.source="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.title="runtime" \
      org.opencontainers.image.url="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.vendor="Nomadic Labs"

USER root

# Create a static system group and system user (no password + login shell)
# Prepare sudo, ssh and run
RUN echo 'tezos:x:1000:tezos' >> /etc/group \
 && echo 'tezos:x:1000:1000:tezos:/home/tezos:/bin/sh' >> /etc/passwd \
 && echo 'tezos:!::0:::::' >> /etc/shadow \
 && mkdir -pv /home/tezos/.ssh /run/tezos/client /run/tezos/node \
 && chown -R tezos:tezos /home/tezos /run/tezos \
 && chmod 700 /home/tezos/.ssh \
 && mkdir -pv /etc/sudoers.d \
 && echo 'tezos ALL=(ALL:ALL) NOPASSWD:ALL' > /etc/sudoers.d/tezos \
 && chmod 440 /etc/sudoers.d/tezos

# Sapling parameters
COPY ./zcash-params/sapling-output.params ./zcash-params/sapling-spend.params /usr/share/zcash-params/

# hadolint ignore=DL3018
RUN apk update \
 && apk add --no-cache \
    binutils \
    gcc \
    gmp \
    libgmpxx \
    hidapi \
    libc-dev \
    libev \
    libffi \
    sudo \
    # sqlite-libs \ required by [sqlite-dev]
    # Used by teztale
    openssl-libs-static \
    postgresql-dev

# Add [datadog-ci] to instrument CI jobs. Requires [npm].
#
# For stability reasons, we need a recent version of [node], hence installing [npm] from [alpine:3.2].
# cf. reported hanging issues:
# - https://github.com/npm/cli/issues/4028
# - https://gitlab.alpinelinux.org/alpine/aports/-/merge_requests/75639
# NB: for compatibility reasons, this requires to have [sqlite-dev] from 3.21 as well.
#


# We may need to stop using npm from 3.21 and go back from 3.20
# breaks too many things in later images (build, when doing opam install)
# https://pkgs.alpinelinux.org/package/v3.21/main/x86_64/sqlite-dev depends on [pkgconfig]
# pkgconfig depends on too many things
# https://pkgs.alpinelinux.org/package/v3.21/main/x86_64/pkgconf required by a lot of packages, so needs to be installed from [3.20]
# installed later to have [pkgconfig] from [3.20]

# hadolint ignore=DL3018
RUN apk add --no-cache sqlite-dev npm --repository=https://dl-cdn.alpinelinux.org/alpine/v3.21/main

# Version number of [datadog-ci] should be kept in sync with the
# [datadog/ci] Docker image one.  (cf. ci/bin/common.ml)
#hadolint ignore=DL3059
RUN npm --verbose install -g "@datadog/datadog-ci@2.44.0"

USER tezos
ENV USER=tezos
WORKDIR /home/tezos

# runtime + prebuild dependencies
#
# This image builds upon the `runtime` image, see its
# header for details on its content.
#
# It adds upon the contents of `runtime`:
# - non-opam build-dependencies (rust dependencies)
# - cache for opam build-dependencies
#
# This image is intended for
# - testing the buildability of tezos opam packages
# - building images on top of it in the image stack (see README.md)

FROM runtime as prebuild

LABEL org.opencontainers.image.title="prebuild"

USER root

# SHELL already set in runtime

WORKDIR /tmp

# Automatically set if you use Docker buildx
ARG TARGETARCH

# why the git config???
COPY --chown=tezos:tezos .gitconfig /home/tezos/

# hadolint ignore=DL3018,DL3019
RUN apk update \
# Do not use [apk --no-cache] without [apk update] here because opam needs the cache.
# See https://github.com/ocaml/opam/issues/5186
 && apk add --no-cache \
    autoconf \
    automake \
    bash \
    build-base \
    ca-certificates \
    cargo \
    cmake \
    coreutils \
    eudev-dev \
    git \
    gmp-dev \
    jq \
    libev-dev \
    libffi-dev \
    libtool \
    linux-headers \
    m4 \
    ncurses-dev \
    openssh-client \
    openssl-dev \
    patch \
    perl \
    postgresql14-dev \
    rsync \
    tar \
    unzip \
    wget \
    xz \
    zlib-dev \
    zlib-static \
    libusb-dev \
    hidapi-dev \
    sccache \
    shfmt \
    upx \
    protobuf \
    protobuf-dev \
    sqlite-static \
    sqlite-dev \
 # Opam from Edge is Opam 2.2
 && apk add --no-cache \
    opam --repository=https://dl-cdn.alpinelinux.org/alpine/edge/community \
# Cleanup
 && rm -rf /tmp/*

USER tezos
WORKDIR /home/tezos

# Create an opam-repository directory that is a clone of the public opam repository
# filtered to only keep packages which we actually need.
COPY --chown=tezos:tezos scripts/create_opam_repo.sh scripts/version.sh octez-deps.opam.locked ./

COPY --chown=tezos:tezos stdcompat.opam.locked ./

# Run the script, then clean up; we only need the result of the script (the opam repository).
RUN ./create_opam_repo.sh \
  && rm create_opam_repo.sh \
  && rm octez-deps.opam.locked \
  && rm stdcompat.opam.locked \
  && rm version.sh

# Needed by 'opam admin cache' below
WORKDIR /home/tezos/opam-repository

# Install OCaml
ARG OCAML_VERSION
# hadolint ignore=SC2046,DL4006
RUN opam init --disable-sandboxing --no-setup --yes \
              --compiler ocaml-base-compiler.${OCAML_VERSION} \
              tezos /home/tezos/opam-repository \
 && opam clean

# Add opam cache
RUN opam admin cache \
 && opam update \
 && opam clean

ENTRYPOINT [ "opam", "exec", "--" ]
CMD [ "/bin/sh" ]

# runtime + build dependencies
#
# This image builds upon the `prebuild` image,
# see its header for details on its content.
#
# It removes the `cache for opam build-dependencies` from that image, and adds:
# - opam build-dependencies
#
# This image is intended for
# - building tezos from source
# - building images on top of it in the image stack (see README.md)

FROM prebuild as build

LABEL org.opencontainers.image.title="build"

# SHELL already set in runtime

USER tezos
WORKDIR /home/tezos

# Build blst used by ocaml-bls12-381 without ADX to support old CPU
# architectures.
# See https://gitlab.com/tezos/tezos/-/issues/1788 and
# https://gitlab.com/dannywillems/ocaml-bls12-381/-/merge_requests/135/
ENV BLST_PORTABLE=yes


# package | 3.0 | 3.21
# sqlite-dev | 3.45.3 | 3.48.0
# pkgconf | 2.2.0 | 2.3.0


# delete [sqlite-dev] from [3.21] (cf. [runtime] image) and reinstall
# it from 3.20, otherwise [opam install] breaks
# hadolint ignore=DL3004
RUN sudo apk del sqlite-dev \
 && sudo apk add sqlite-dev

# ~/opam-repository $ sudo apk add pkgconf=2.2.0
# ERROR: unable to select packages:
#   pkgconf-2.3.0-r0:
#     breaks: world[pkgconf=2.2.0]
#     satisfies: abseil-cpp-dev-20240722.0-r0[pkgconfig] openssl-dev-3.3.3-r0[pkgconfig] hidapi-dev-0.14.0-r0[pkgconfig] icu-dev-74.2-r0[pkgconfig] libecpg-dev-16.8-r0[pkgconfig] sqlite-dev-3.48.0-r0[pkgconfig] ncurses-dev-6.5_p20241006-r3[pkgconfig]
#                eudev-dev-3.2.14-r5[pkgconfig] libpq-dev-16.8-r0[pkgconfig] libusb-dev-1.0.27-r0[pkgconfig] zlib-dev-1.3.1-r2[pkgconfig] gmp-dev-6.3.0-r2[pkgconfig] libffi-dev-3.4.7-r0[pkgconfig] protobuf-dev-24.4-r4[pkgconfig] libev-dev-4.33-r1[pkgconfig]


# hadolint ignore=SC2046,DL4006
RUN opam install --yes $(opam list --all --short | grep -v ocaml-option-) \
    && opam clean

# Reinstall
# hadolint ignore=DL3004
RUN sudo apk del sqlite-libs sqlite-dev npm \
 && sudo apk add --no-cache sqlite-libs sqlite-dev npm --repository=https://dl-cdn.alpinelinux.org/alpine/v3.21/main

# Version number of [datadog-ci] should be kept in sync with the
# [datadog/ci] Docker image one.  (cf. ci/bin/common.ml)
#hadolint ignore=DL3059
# RUN npm --verbose install -g "@datadog/datadog-ci@2.44.0"


# ENTRYPOINT and CMD already set in prebuild

# runtime + build + test dependencies
#
# This image builds upon the `build` image, see
# its header for details on its content.
#
# It adds upon the contents of `build`:
# - shellcheck
# - a python environment for building the octez documentation
# - nvm for javascript backend testing (TODO probably not needed)
#
# This image is intended for
# - running certain tests in the tezos/tezos repo (unit tests, shellcheck)
# - building the documentation
# - building images on top of it in the image stack (see README.md)


FROM build as test

LABEL org.opencontainers.image.title="test"

# SHELL already set in runtime

USER root

WORKDIR /tmp

# hadolint ignore=DL3018,SC2046
RUN apk --no-cache add \
        python3-dev \
        poetry \
        shellcheck

USER tezos
WORKDIR /home/tezos

### Javascript env setup as tezos user

# TODO: https://gitlab.com/tezos/tezos/-/issues/5026
# The js dependencies could be downloaded from tezos/tezos and installed
# here.

COPY --chown=tezos:tezos scripts/install-nvm.sh /tmp/install-nvm.sh
RUN /tmp/install-nvm.sh \
 && rm -rf /tmp/*

### Python setup

# Required to have poetry in the path in the CI
ENV PATH="/home/tezos/.local/bin:${PATH}"

# Copy poetry files to install the dependencies in the docker image
COPY --chown=tezos:tezos ./poetry.lock ./pyproject.toml ./

# Poetry will create the virtual environment in $(pwd)/.venv.
# The containers running this image can load the virtualenv with
# $(pwd)/.venv/bin/activate and do not require to run `poetry install`
# It speeds up the Tezos CI and simplifies the .gitlab-ci.yml file
# by avoiding duplicated poetry setup checks.
RUN poetry config virtualenvs.in-project true \
 && poetry install \
 && rm -rf /tmp/* /home/tezos/.cache/pip /home/tezos/.cache/pypoetry

# ENTRYPOINT and CMD already set in prebuild

# runtime + end-to-end test dependencies
#
# This image builds on the runtime dependencies and additionally includes:
#
# - ocamlformat and bisect-ppx-report, copied from the
#   build image.
# - eth-cli, installed from npm
# - some utilities used in the Tezt integration test suite: curl, git, file
# - some utilities used in the [unified_coverage] job: make, jq
#
# This image is intended for
# - Running end-to-end tests (mostly Tezt) in the tezos/tezos CI.

ARG OCAML_IMAGE
ARG BUILD_IMAGE

# hadolint ignore=DL3006
FROM runtime as e2etest

LABEL org.opencontainers.image.title="e2etest"

USER root

# SHELL already set in runtime

WORKDIR /tmp

# Automatically set if you use Docker buildx
ARG TARGETARCH

# Retrieve ocamlformat, used in the snoop tests.
ARG OCAML_VERSION
COPY --from=build \
    /home/tezos/.opam/ocaml-base-compiler.${OCAML_VERSION}/bin/ocamlformat \
    /home/tezos/.opam/ocaml-base-compiler.${OCAML_VERSION}/bin/bisect-ppx-report \
    /bin/

# TODO: https://gitlab.com/tezos/tezos/-/issues/5026
# We could install npm via nvm if we tackle this issue.
# In the meantime, removes nvm installed in test and
# install npm via apk.

# Fixing some ipv6 issues on the runner. Always prioritizing ipv4
ENV NODE_OPTIONS="--dns-result-order=ipv4first"

# We need curl since a bunch of tezt tests use curl.
# Same, some tests use [file].

# Use alpine /bin/ash and set shell options
# See https://docs.docker.com/build/building/best-practices/#using-pipes
SHELL ["/bin/ash", "-euo", "pipefail", "-c"]

# hadolint ignore=DL3018,DL3019
RUN apk update \
 && apk add --no-cache curl git file make jq websocat gcc clang lld \
 && apk add --no-cache ca-certificates build-base musl-dev libusb-dev linux-headers procps-ng

# Install dal SRS setup (need curl)
COPY scripts/install_dal_trusted_setup.sh scripts/version.sh /tmp/
RUN mkdir -p /usr/share/dal-trusted-setup && \
    DAL_TRUSTED_SETUP=/usr/share/dal-trusted-setup \
    sh /tmp/install_dal_trusted_setup.sh && \
    rm /tmp/install_dal_trusted_setup.sh /tmp/version.sh

# We need [eth-cli] in Etherlink e2e tests. This requires git as well.
RUN npm --verbose install -g eth-cli@2.0.2 \
 # We need [solc] to compile solidity smart-contracts
 && npm --verbose install -g solc@0.8.26 \
 && PATH="/root/.cargo/bin:${PATH}" \
 && curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | ash -s -- -y \
 && RUSTFLAGS="-C linker=clang -C link-arg=-fuse-ld=lld" cargo install \
 --git https://github.com/foundry-rs/foundry/ foundry-cast --profile release --force --locked \
 --tag nightly-07a1f67114565968b188d1abf42fe2c5c57bfca5 \
 # Foundry releases nightly build. We pick the commit of the day (at the time
 # of proposing the change)
 && cp /root/.cargo/bin/cast /bin \
 # Clean up
 && rm -rf /tmp/* && rm -rf /root/.cargo

USER tezos
WORKDIR /home/tezos
