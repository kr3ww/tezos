ARG OCTEZ_TAG
FROM tezos/tezos-bare:${OCTEZ_TAG} AS tezos_with_curl
USER root
# hadolint ignore=DL3018
RUN apk add --no-cache curl
USER tezos
