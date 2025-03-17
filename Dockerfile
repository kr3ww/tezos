ARG BASE_IMAGE
ARG BASE_IMAGE_VERSION
ARG BASE_IMAGE_VERSION_NON_MIN
ARG BUILD_IMAGE
ARG BUILD_IMAGE_VERSION

FROM ${BUILD_IMAGE}:${BUILD_IMAGE_VERSION} as builder


# hadolint ignore=DL3006
FROM ${BASE_IMAGE}/${BASE_IMAGE_VERSION} as intermediate
# Pull in built binaries
COPY --chown=tezos:nogroup --from=builder /home/tezos/tezos/bin /home/tezos/bin
# Add parameters for active protocols
COPY --chown=tezos:nogroup --from=builder /home/tezos/tezos/parameters /home/tezos/scripts/
# Add EVM kernel artifacts
RUN mkdir -p /home/tezos/scripts/evm_kernel
COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/evm_installer.wasm* /home/tezos/evm_kernel/_evm_installer_preimages* /home/tezos/scripts/evm_kernel/
COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/evm_benchmark_kernel.wasm* /home/tezos/scripts/evm_kernel/
COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/benchmarking.yaml* /home/tezos/scripts/evm_kernel/
COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/benchmarking_sequencer.yaml* /home/tezos/scripts/evm_kernel/

# Add entrypoint scripts
COPY --chown=tezos:nogroup scripts/docker/entrypoint.* /home/tezos/bin/
# Add scripts
COPY --chown=tezos:nogroup scripts/alphanet_version src/bin_client/bash-completion.sh script-inputs/active_protocol_versions /home/tezos/scripts/

# hadolint ignore=DL3006
FROM ${BASE_IMAGE}/${BASE_IMAGE_VERSION} as debug
ARG BUILD_IMAGE
ARG BUILD_IMAGE_VERSION
ARG COMMIT_SHORT_SHA

# Open Container Initiative
# https://github.com/opencontainers/image-spec/blob/main/annotations.md
LABEL org.opencontainers.image.authors="contact@nomadic-labs.com" \
      org.opencontainers.image.base.name="alpine:3.14" \
      org.opencontainers.image.description="Tezos node" \
      org.opencontainers.image.documentation="https://tezos.gitlab.io/" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.source="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.title="tezos-debug" \
      org.opencontainers.image.url="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.vendor="Nomadic Labs"

USER root
# remove development dependencies
# - npm,
# - datadog-ci
# - npm
# Here are the packages installed when installing npm from 3.20
# (1/12) Installing ca-certificates (20241121-r1)
# (2/12) Installing libgcc (13.2.1_git20240309-r1)
# (3/12) Installing libstdc++ (13.2.1_git20240309-r1)
# (4/12) Installing ada-libs (2.7.8-r0)
# (5/12) Installing brotli-libs (1.1.0-r2)
# (6/12) Installing c-ares (1.33.1-r0)
# (7/12) Installing icu-data-en (74.2-r0)
# TODO check if any of these are in a recent CI.runtime or Octez Docker image
# apk del npm should uninstall everything that is possible
# Executing icu-data-en-74.2-r0.post-install
# *
# * If you need ICU with non-English locales and legacy charset support, install
# * package icu-data-full.
# *
# (8/12) Installing icu-libs (74.2-r0)
# (9/12) Installing nghttp2-libs (1.62.1-r0)
# (10/12) Installing libuv (1.48.0-r0)
# (11/12) Installing nodejs-current (21.7.3-r0)
# (12/12) Installing npm (10.9.1-r0)
# from CI.runtime
# sudo apk del npm
# (1/8) Purging npm (10.9.1-r0)
# (2/8) Purging nodejs-current (21.7.3-r0)
# (3/8) Purging ca-certificates (20241121-r1)
# Executing ca-certificates-20241121-r1.post-deinstall
# (4/8) Purging ada-libs (2.7.8-r0)
# (5/8) Purging brotli-libs (1.1.0-r2)
# (6/8) Purging c-ares (1.33.1-r0)
# (7/8) Purging libuv (1.48.0-r0)
# (8/8) Purging nghttp2-libs (1.62.1-r0)
# 4 packages not uninstalled
# - libgcc
# - libstdc++
# - icu-data-en
# - icu-libs
#
# Executing busybox-1.36.1-r29.trigger

# hadolint ignore=DL3018
RUN apk --no-cache add vim
USER tezos

ENV EDITOR=/usr/bin/vi
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin /usr/local/bin
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/scripts/ /usr/local/share/tezos/
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]


# hadolint ignore=DL3006
FROM ${BASE_IMAGE}/${BASE_IMAGE_VERSION_NON_MIN} as stripper
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin /home/tezos/bin
RUN rm /home/tezos/bin/*.sh && chmod +rw /home/tezos/bin/* && strip /home/tezos/bin/*
# hadolint ignore=DL3003,DL4006,SC2046
RUN cd /home/tezos/bin && for b in $(ls octez*); do ln -s "$b" $(echo "$b" | sed 's/^octez/tezos/'); done


# hadolint ignore=DL3006
FROM  ${BASE_IMAGE}/${BASE_IMAGE_VERSION} as bare
ARG BUILD_IMAGE
ARG BUILD_IMAGE_VERSION
ARG COMMIT_SHORT_SHA

# Open Container Initiative
# https://github.com/opencontainers/image-spec/blob/main/annotations.md
LABEL org.opencontainers.image.authors="contact@nomadic-labs.com" \
      org.opencontainers.image.base.name="alpine:3.14" \
      org.opencontainers.image.description="Tezos node" \
      org.opencontainers.image.documentation="https://tezos.gitlab.io/" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.source="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.title="tezos-bare" \
      org.opencontainers.image.url="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.vendor="Nomadic Labs"

COPY --chown=tezos:nogroup --from=stripper /home/tezos/bin /usr/local/bin
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/scripts/ /usr/local/share/tezos


# hadolint ignore=DL3006
FROM  ${BASE_IMAGE}/${BASE_IMAGE_VERSION} as minimal
ARG BUILD_IMAGE
ARG BUILD_IMAGE_VERSION
ARG COMMIT_SHORT_SHA

# Open Container Initiative
# https://github.com/opencontainers/image-spec/blob/main/annotations.md
LABEL org.opencontainers.image.authors="contact@nomadic-labs.com" \
      org.opencontainers.image.base.name="alpine:3.14" \
      org.opencontainers.image.description="Tezos node" \
      org.opencontainers.image.documentation="https://tezos.gitlab.io/" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.source="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.title="tezos" \
      org.opencontainers.image.url="https://gitlab.com/tezos/tezos" \
      org.opencontainers.image.vendor="Nomadic Labs"

COPY --chown=tezos:nogroup --from=stripper /home/tezos/bin /usr/local/bin
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin/entrypoint.* /usr/local/bin/
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/scripts/ /usr/local/share/tezos
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
