# SPDX-FileCopyrightText: 2023 Baking Bad <hello@bakingbad.dev>
# SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
#
# SPDX-License-Identifier: MIT

ARG OCTEZ_TAG
FROM tezos/tezos:${OCTEZ_TAG} AS octez

FROM ubuntu:22.04 AS builder
RUN apt-get -qq update
RUN apt-get install -y -q \
    build-essential \
    curl \
    wget \
    make \
    libc-dev \
    git \
    clang
RUN curl https://sh.rustup.rs -sSf | sh -s -- -y
ENV PATH="/root/.cargo/bin:${PATH}"
RUN rustup target add wasm32-unknown-unknown
WORKDIR /build
COPY config/dev.yaml ./config/dev.yaml
COPY Makefile ./
RUN make install CARGO_BIN_PATH=/root/.cargo/bin
ARG TEZOS_REPO
ARG TEZOS_REPO_BRANCH
ARG CACHEBUST=1
RUN git clone -b ${TEZOS_REPO_BRANCH} --single-branch ${TEZOS_REPO}
RUN cd tezos && git log -1
ARG PACKAGE
ARG CI_COMMIT_SHA

# RUN make build-operator PACKAGE=${PACKAGE} CI_COMMIT_SHA=${CI_COMMIT_SHA}

FROM rust:1.76.0 as dsn_node
ARG OCTEZ_DSN_NODE_DIR
COPY ${OCTEZ_DSN_NODE_DIR}/* .
COPY ${OCTEZ_DSN_NODE_DIR} /bin_dsn_node
WORKDIR /bin_dsn_node
RUN cargo build --release

FROM alpine:3.15 AS etherlink
RUN apk --no-cache add binutils gcc gmp libgmpxx hidapi libc-dev libev libffi sqlite sqlite-dev sudo
COPY --from=octez /usr/local/bin/octez-node /usr/bin/octez-node
COPY --from=octez /usr/local/bin/octez-smart-rollup-node /usr/bin/octez-smart-rollup-node
COPY --from=octez /usr/local/bin/octez-client /usr/bin/octez-client
COPY --from=octez /usr/local/bin/octez-evm-node /usr/bin/octez-evm-node
COPY --from=dsn_node /bin_dsn_node/target/release/dsn-node /usr/bin/octez-dsn-node
COPY --from=octez /usr/share/zcash-params/ /usr/share/zcash-params/
ARG PACKAGE
ARG BIN_DIR
COPY ./${BIN_DIR}/wasm_2_0_0/ /root/wasm_2_0_0/
COPY ./${BIN_DIR}/${PACKAGE}_installer.wasm /root/kernel.wasm
COPY ./build/etherlink/entrypoint.sh .
COPY ./build/etherlink/generate_setup_file.sh .
RUN chmod +x entrypoint.sh && ln ./entrypoint.sh /usr/bin/operator
RUN chmod +x generate_setup_file.sh && ln ./generate_setup_file.sh /usr/bin/generate_setup_file
ENTRYPOINT [ "./entrypoint.sh" ]
