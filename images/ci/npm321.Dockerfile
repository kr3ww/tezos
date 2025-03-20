FROM alpine:3.20


# DL3018 warning: Pin versions in apk add. Instead of `apk add <package>` use `apk add <package>=<version>`
# hadolint ignore=DL3018
RUN apk add --no-cache git
# hadolint ignore=DL3018,DL3059
RUN apk add --no-cache npm --repository=https://dl-cdn.alpinelinux.org/alpine/v3.21/main

# Make npm verbose
# TODO make alias work
#RUN alias npm="npm --verbose" #"npm --ddd"
# DL3059 info: Multiple consecutive `RUN` instructions. Consider consolidation.
# hadolint ignore=DL3059
RUN npm --ddd install -g solc@0.8.26
# hadolint ignore=DL3059
RUN npm --ddd install -g eth-cli@2.0.2
# hadolint ignore=DL3059
RUN npm --ddd install -g "@datadog/datadog-ci@2.48.0"
