# Rust SDK bindings dependencies
#
# This image includes
# - rust dependencies
# - python dependencies
#
# This image is intended for
# - building Rust SDK bindings and testing bindings in the tezos/tezos CI

ARG IMAGE=invalid
#hadolint ignore=DL3006
FROM ${IMAGE}

# common packages
# hadolint ignore=DL3008
RUN apt-get update && \
    apt-get install --no-install-recommends -y \
    # Python requirements
    python3 python3-venv \
    pipx \
    # Kotlin requirements
    openjdk-17-jdk \
    # Swift dependencies
    libcurl4-openssl-dev \
    libedit-dev \
    libicu-dev \
    libncurses-dev \
    libpython3-dev \
    libsqlite3-dev \
    libxml2-dev \
    uuid-dev && \
    rm -rf /var/lib/apt/lists/*

# install toolchain
ARG RUST_VERSION=1.83.0
RUN rustup default 1.83.0
ENV PATH="/root/.cargo/bin:$PATH"

# setup python venv
# install pytest
RUN python3 -m venv .venv && \
    ./.venv/bin/pip install pytest

# install maturin
ARG MATURIN_VERSION=1.5.1
RUN pipx ensurepath && pipx install maturin==${MATURIN_VERSION}

ENV PATH="/root/.local/bin/:$PATH"

# install swift
ARG SWIFT_VERSION=6.0.3
ARG SWIFT_PLATFORM=debian12
ARG SWIFT_PACKAGE=swift-${SWIFT_VERSION}-RELEASE-${SWIFT_PLATFORM}
ARG SWIFT_URL=https://download.swift.org/swift-${SWIFT_VERSION}-release/${SWIFT_PLATFORM}/swift-${SWIFT_VERSION}-RELEASE/${SWIFT_PACKAGE}.tar.gz
ARG SHA256=6f78203e4b0037c8ecfae89096433eb0ef198d20ae4b2ebfadf3c04209d2cde2

RUN curl -fsSL $SWIFT_URL -o ${SWIFT_PACKAGE}.tar.gz && \
    echo "$SHA256 ${SWIFT_PACKAGE}.tar.gz" > checksum && \
    sha256sum --check checksum && \
    tar xzf ${SWIFT_PACKAGE}.tar.gz && \
    rm ${SWIFT_PACKAGE}.tar.gz checksum

ENV PATH="/root/${SWIFT_PACKAGE}/usr/bin:$PATH"
ENV LD_LIBRARY_PATH="/root/${SWIFT_PACKAGE}/usr/lib:$LD_LIBRARY_PATH"
