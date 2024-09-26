# Grafazos dependencies

FROM debian:sid

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

WORKDIR /root

# common packages
# hadolint ignore=DL3008
RUN apt-get update && \
    apt-get install --no-install-recommends -y \
    ca-certificates curl file \
    build-essential \
    git \
    autoconf automake autotools-dev libtool xutils-dev clang cmake \
    sccache \
    musl-tools && \
    rm -rf /var/lib/apt/lists/*

ENV PATH=/root/go/bin:$PATH

# Install go-jsonnet
# hadolint ignore=DL3008
RUN apt-get update && \
    apt-get install --no-install-recommends -y golang-go && \
    go install -a github.com/jsonnet-bundler/jsonnet-bundler/cmd/jb@latest && \
    go install github.com/google/go-jsonnet/cmd/jsonnetfmt@latest && \
    go install github.com/google/go-jsonnet/cmd/jsonnet@latest && \
    rm -rf /var/lib/apt/lists/*
