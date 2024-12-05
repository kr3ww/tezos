ARG IMAGE=us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/build
# based image used by the CI, can be found in the CI of tezos/tezos

ARG TAG=amd64--0bea1a40cac6118725d6892e2f04ce44686740bd
# Tag of the image to uses. Any can work but it's safer to uses a recent one.
# see https://hackmd.io/hoFduXpxQlioN3-cMNqiPQ#How-can-I-retrieve-the-Docker-image-use-to-build-Octez-static-binaries
# For example in the log of https://gitlab.com/tezos/tezos/-/jobs/8162303669 look for the following line
# Using Kubernetes executor with image us-central1-docker.pkg.dev/nl-gitlab-runner/protected-registry/tezos/tezos/ci/build:amd64--0bea1a40cac6118725d6892e2f04ce44686740bd ...

FROM ${IMAGE}:${TAG}
RUN pwd
WORKDIR /build
RUN git clone --branch te_prototype_v1 --single-branch https://gitlab.com/tezos/tezos.git
WORKDIR /build/tezos
ENV EXECUTABLE_FILES=script-inputs/octez-evm-node-executable
ENV ARCH=x86_64

RUN sudo apk add clang wasm-pack ninja python3
RUN git clone --recursive https://github.com/WebAssembly/wabt
WORKDIR /build/tezos/wabt
RUN git submodule update --init
RUN make
RUN sudo make install

WORKDIR /build/tezos
RUN eval $(opam env) && make

RUN curl https://sh.rustup.rs --silent --show-error --fail | \
    sh -s -- --default-toolchain 1.76.0 -y

ENV PATH=/home/tezos/.cargo/bin:$PATH

RUN rustup install 1.73.0-x86_64-unknown-linux-musl
RUN rustup target add wasm32-unknown-unknown --toolchain 1.76.0-x86_64-unknown-linux-musl
RUN rustup target add wasm32-unknown-unknown --toolchain 1.73.0-x86_64-unknown-linux-musl

RUN make -f etherlink.mk build
RUN make -f etherlink.mk octez-dsn-node
