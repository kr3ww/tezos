FROM alpine:3.20

# hadolint ignore=DL3018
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
RUN npm --verbose install -g "@datadog/datadog-ci@2.44.0" \
 # We need eth since e2e tests. This requires git as well.
 && npm --verbose install -g eth-cli@2.0.2 \
 # We need solc to compile solidity smart-contracts
 && npm --verbose install -g solc@0.8.26
