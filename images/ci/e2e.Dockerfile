FROM alpine:3.20

# Use alpine /bin/ash and set shell options
# See https://docs.docker.com/build/building/best-practices/#using-pipes
SHELL ["/bin/ash", "-euo", "pipefail", "-c"]

#########
# runtime
#########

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
    # Used by 'scripts/install_dal_trusted_setup.sh' below
    curl \
    sudo \
    sqlite-libs \
    # Used by teztale
    openssl-libs-static \
    sqlite-dev \
    postgresql-dev


##########
# prebuild
##########

# RUN apk update \
# # Do not use apk --no-cache here because opam needs the cache.
# # See https://github.com/ocaml/opam/issues/5186
#  && apk add --no-cache \
#     autoconf \
#     automake \
#     bash \
#     build-base \
#     ca-certificates \
#     cargo \
#     cmake \
#     coreutils \
#     eudev-dev \
#     git \
#     gmp-dev \
#     jq \
#     libev-dev \
#     libffi-dev \
#     libtool \
#     linux-headers \
#     m4 \
#     ncurses-dev \
#     openssh-client \
#     openssl-dev \
#     patch \
#     perl \
#     postgresql14-dev \
#     rsync \
#     tar \
#     unzip \
#     wget \
#     xz \
#     zlib-dev \
#     zlib-static \
#     libusb-dev \
#     hidapi-dev \
#     sccache \
#     shfmt \
#     upx \
#     protobuf \
#     protobuf-dev \
#     sqlite-static \
#     sqlite-dev \
#  # Opam from Edge is Opam 2.2
#  && apk add --no-cache \
#     opam --repository=https://dl-cdn.alpinelinux.org/alpine/edge/community

# RUN git clone https://gitlab.com/tezos/tezos.git





##########
# e2e test
##########

# hadolint ignore=DL3018
#sqlite-libs --repository=https://dl-cdn.alpinelinux.org/alpine/v3.21/main \
RUN apk del sqlite-dev sqlite-libs
RUN apk update \
 && apk add --no-cache curl \
 ## Add npm from 3.21 main repository instead of 3.20 to get a newer version of nodejs.
 ## Should solve related hanging problems  cf. https://github.com/npm/cli/issues/4028
 ## Notes: npm is in community, node in main. npm version is currently identical in 3.20 and 3.21
 && apk add --no-cache npm --repository=https://dl-cdn.alpinelinux.org/alpine/v3.21/main \
 && apk add --no-cache git file make jq websocat gcc clang lld ca-certificates build-base musl-dev libusb-dev linux-headers procps-ng
# https://stackoverflow.com/questions/10439862/npm-install-sqlite3-error
# hadolint ignore=DL3016
# RUN npm --verbose install sqlite3 --build-from-source
# We need datadog-ci to send JUnit files to Datadog in tezt
# jobs. Cf. [scripts/ci/tezt.sh].
# Version number should be kept in sync with the one of the
# datadog/ci image used for the [datadog_ci] image
# (cf. ci/bin/common.ml)
# hadolint ignore=DL3016
RUN npm --verbose install -g "@datadog/datadog-ci@2.48.0"
 # We need eth since e2e tests. This requires git as well.
RUN npm --verbose install -g eth-cli@2.0.2
 # We need solc to compile solidity smart-contracts
RUN npm --verbose install -g solc@0.8.26
