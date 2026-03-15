# Combined multi-stage CI Dockerfile for Dagger builds.
# Follows images/ci/Dockerfile.{runtime,monitoring,prebuild,build,test} exactly,
# but skips gcloud SDK and datadog (not needed for CI sanity checks).
#
# Build context: images/ci/ directory + locked files + poetry files overlaid.
# Targets: runtime, monitoring, prebuild, build, test

# ── Stage 1: runtime ────────────────────────────────────────────
ARG BUILD_IMAGE=alpine:3.20
# hadolint ignore=DL3006
FROM ${BUILD_IMAGE} AS runtime

SHELL ["/bin/ash", "-euo", "pipefail", "-c"]

USER root

# Create tezos user (matches Dockerfile.runtime)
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
 && apk upgrade \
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
    sqlite-libs \
    openssl-libs-static \
    sqlite-dev \
    postgresql-dev

USER tezos
ENV USER=tezos
WORKDIR /home/tezos

# ── Stage 2: monitoring (simplified — no gcloud/datadog) ─────────
FROM runtime AS monitoring

USER root

# hadolint ignore=DL3018,DL3019
RUN apk update && apk add --no-cache npm curl jq python3 py3-crcmod ca-certificates

USER tezos
ENV USER=tezos
WORKDIR /home/tezos

# ── Stage 3: prebuild ───────────────────────────────────────────
FROM monitoring AS prebuild

USER root
WORKDIR /tmp

ARG TARGETARCH

COPY --chown=tezos:tezos .gitconfig /home/tezos/

# Copy build scripts
COPY --chown=tezos:tezos install-rust.sh /tmp/
COPY --chown=tezos:tezos scripts/install_opam_static.sh /tmp/
COPY --chown=tezos:tezos scripts/install_sccache_static.sh /tmp/

# Copy kisscache scripts (exist in context; OPAMFETCH is unset below)
COPY --chown=tezos:tezos scripts/kiss-fetch.sh scripts/kiss-logs.sh /tmp/

# hadolint ignore=DL3018,DL3019
RUN apk update \
 && apk add --no-cache \
    autoconf \
    automake \
    bash \
    build-base \
    ca-certificates \
    cmake \
    coreutils \
    eudev-dev \
    git \
    gmp-dev \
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
    shfmt \
    upx \
    protobuf \
    protobuf-dev \
    sqlite-static \
    sqlite-dev

# Install Rust (from S3-hosted Alpine packages)
RUN ./install-rust.sh \
    && rm -rf /tmp/install-rust.sh

ARG OPAM_VERSION
ENV OPAM_VERSION=$OPAM_VERSION
# Install opam
RUN ./install_opam_static.sh \
    && rm -f /tmp/install_opam_static.sh

RUN ./install_sccache_static.sh \
    && rm -f /tmp/install_sccache_static.sh

USER tezos
WORKDIR /home/tezos

# Copy opam repo creation script and locked files
COPY --chown=tezos:tezos scripts/create_opam_repo.sh scripts/version.sh \
     octez-deps.opam.locked release-tools-deps.opam.locked \
     dream-httpaf.opam.locked dream.opam.locked \
     cohttp.opam.locked cohttp-lwt.opam.locked cohttp-lwt-unix.opam.locked ./

# Create custom opam repository (unset OPAMFETCH for non-cluster builds)
RUN unset OPAMFETCH KISSCACHE \
 && ./create_opam_repo.sh \
 && rm create_opam_repo.sh \
 && rm octez-deps.opam.locked \
 && rm release-tools-deps.opam.locked \
 && rm dream-httpaf.opam.locked \
 && rm dream.opam.locked \
 && rm cohttp.opam.locked \
 && rm cohttp-lwt.opam.locked \
 && rm cohttp-lwt-unix.opam.locked \
 && rm version.sh

# Fix ambient-context: repo moved from ELLIOTTCABLE to ocaml-tracing.
# The old checksums no longer match, so we fix the URL and remove the
# entire checksum block. Without this fix, opam fails with "Bad checksum".
RUN find opam-repository/packages -path '*/ambient-context*/opam' \
      -exec sed -i \
        -e 's|ELLIOTTCABLE/ocaml-ambient-context|ocaml-tracing/ambient-context|g' \
        -e '/checksum/d' \
        -e '/"md5=/d' \
        -e '/"sha256=/d' \
        -e '/"sha512=/d' \
      {} +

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
 && opam clean \
 && opam option depext=false

ENTRYPOINT [ "opam", "exec", "--" ]
CMD [ "/bin/sh" ]

# ── Stage 4: build ──────────────────────────────────────────────
FROM prebuild AS build

USER tezos
WORKDIR /home/tezos

ENV BLST_PORTABLE=yes

# Install ALL opam packages from custom repo
# hadolint ignore=SC2046,DL4006
RUN opam install --yes \
        --assume-depexts \
        $(opam list --all --short | grep -v ocaml-option-)

# Pin Tezt to its development version
RUN opam pin --yes tezt https://gitlab.com/nomadic-labs/tezt.git#52549ad611cf24062c8221162ec360c446a34481

# Clean opam caches
RUN opam clean

# ── Stage 5: test ───────────────────────────────────────────────
FROM build AS test

USER root
WORKDIR /tmp

# hadolint ignore=DL3018,SC2046
RUN apk --no-cache add \
        python3-dev \
        poetry \
        shellcheck

COPY --chown=tezos:tezos scripts/install-nvm.sh /tmp/install-nvm.sh

USER tezos
WORKDIR /home/tezos

RUN /tmp/install-nvm.sh \
 && rm -rf /tmp/*

# Python setup
ENV PATH="/home/tezos/.local/bin:${PATH}"

COPY --chown=tezos:tezos ./poetry.lock ./pyproject.toml ./

RUN poetry config virtualenvs.in-project true \
 && poetry install \
 && rm -rf /tmp/* /home/tezos/.cache/pip /home/tezos/.cache/pypoetry
