ARG BASE_IMAGE
ARG BASE_IMAGE_VERSION
ARG BASE_IMAGE_VERSION_NON_MIN
ARG BUILD_IMAGE
ARG BUILD_IMAGE_VERSION

# BB: not clear why both [CI.build] and [build.Dockerfile] are used


# ACTIONS TO BE CONSIDERED

# MINIMISE DEPS
# 1. rm [BASE_IMAGE_VERSION_NON_MIN] so that we don't depend on [CI.buid]
# 2. try [alpine] instead of [CI.runtime]?

# SPEED-UP JOB
# 1. [gcp_very_high_cpu]
# 2. use docker cache (MR already here?)


# [BUILD_IMAGE:BUILD_IMAGE_VERSION] = builder = [build.Dockerfile]
# binaries from [builder] copied in [intermediate]
# Pull in built binaries
# COPY --chown=tezos:nogroup --from=builder /home/tezos/tezos/bin /home/tezos/bin
# # Add parameters for active protocols
# COPY --chown=tezos:nogroup --from=builder /home/tezos/tezos/parameters /home/tezos/scripts/
# # Add EVM kernel artifacts
# RUN mkdir -p /home/tezos/scripts/evm_kernel
# COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/evm_installer.wasm* /home/tezos/evm_kernel/_evm_installer_preimages* /home/tezos/scripts/evm_kernel/
# COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/evm_benchmark_kernel.wasm* /home/tezos/scripts/evm_kernel/
# COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/benchmarking.yaml* /home/tezos/scripts/evm_kernel/
# COPY --chown=tezos:nogroup --from=builder /home/tezos/evm_kernel/benchmarking_sequencer.yaml* /home/tezos/scripts/evm_kernel/


# [CI.build] = [BASE_IMAGE_VERSION_NON_MIN] = stripper
# in [stripper] binaries from [intermediate]=[build.Dockerfile] are stripped (via `strip`)
# [stripper] used in bare minimal but not debug
# COPY --chown=tezos:nogroup --from=stripper /home/tezos/bin /usr/local/bin
# COPY --chown=tezos:nogroup --from=stripper /home/tezos/bin /usr/local/bin

# binaries from [intermediate] copied in [debug]
# COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin /usr/local/bin
# COPY --chown=tezos:nogroup --from=intermediate /home/tezos/scripts/ /usr/local/share/tezos/
# ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
# in [bare, minimal] binaries are copied from [stripper], not [intermediate]
# COPY --chown=tezos:nogroup --from=stripper /home/tezos/bin /usr/local/bin
# but scripts are copied from [intermediate]
# COPY --chown=tezos:nogroup --from=intermediate /home/tezos/scripts/ /usr/local/share/tezos
# [bare] vs [minimal]: entrypoint only in [minimal]
# COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin/entrypoint.* /usr/local/bin/
# ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]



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
# hadolint ignore=DL3018
RUN apk --no-cache add vim
USER tezos

ENV EDITOR=/usr/bin/vi
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin /usr/local/bin
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/scripts/ /usr/local/share/tezos/
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]


# TODO try [BASE_IMAGE_VERSION] not sure why [NON_MIN] would be necessary. If it works, then [CI.build] not necessary.
# https://gitlab.com/tezos/tezos/-/commit/6d586be487e309f8dfcbe012b5778d060c8784ab
# at the time, CI images were different - at least named differently
# e.g. image_test="$build_deps_image_name/runtime-prebuild-dependencies:$build_deps_image_version"
# ALSO why not [intermediate] instead?
# hadolint ignore=DL3006
FROM ${BASE_IMAGE}/${BASE_IMAGE_VERSION} as stripper
COPY --chown=tezos:nogroup --from=intermediate /home/tezos/bin /home/tezos/bin
RUN rm /home/tezos/bin/*.sh && chmod +rw /home/tezos/bin/* && strip /home/tezos/bin/*
# hadolint ignore=DL3003,DL4006,SC2046
RUN cd /home/tezos/bin && for b in $(ls octez*); do ln -s "$b" $(echo "$b" | sed 's/^octez/tezos/'); done

# TODO how about using a fresh Alpine image?
# hadolint ignore=DL3006
FROM  ${BASE_IMAGE}/${BASE_IMAGE_VERSION} as bare
ARG BUILD_IMAGE
ARG BUILD_IMAGE_VERSION
ARG COMMIT_SHORT_SHA

# TODO labels need updates: 3.14, doc url, contact too... vendor...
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
# NB: why not copy them directly from the sourcetree instead of from the [intermediate] image?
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
