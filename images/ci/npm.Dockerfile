FROM alpine:3.20


# DL3018 warning: Pin versions in apk add. Instead of `apk add <package>` use `apk add <package>=<version>`
# hadolint ignore=DL3018
RUN apk add --no-cache git npm

# Set NPM registry
# NPM_REGISTRY_DOMAIN and NPM_REGISTRY are set in the GitLab CI/CD
ARG NPM_REGISTRY_DOMAIN
ARG NPM_REGISTRY

RUN --mount=type=secret,id=npm_token \
    if [ -n "$NPM_REGISTRY" ] ; then \
      npm set registry "$NPM_REGISTRY" && \
      npm set //"${NPM_REGISTRY_DOMAIN}":_authToken="$(cat /run/secrets/npm_token)"; \
    fi

# Make npm verbose
# TODO make alias work
#RUN alias npm="npm --verbose" #"npm --ddd"
# DL3059 info: Multiple consecutive `RUN` instructions. Consider consolidation.
# hadolint ignore=DL3059
RUN npm --dd install -g solc@0.8.26
# hadolint ignore=DL3059
RUN npm --dd install -g eth-cli@2.0.2
# hadolint ignore=DL3059
RUN npm --dd install -g "@datadog/datadog-ci@2.48.0"
