##
## Tezos DAL Archiver - Dockerfile
## See README.md for build/run instructions and usage examples.
##

# dal-node-archiver.dockerfile (Alpine base)
ARG BASE_IMAGE=tezos/tezos:latest
FROM ${BASE_IMAGE}

# Make sure we can install packages
USER root

# Alpine-only: install bash + small runtime deps
RUN apk add --no-cache bash curl procps ca-certificates && update-ca-certificates

# Copy your script and make it executable
# (If BuildKit is disabled, see the note below.)
COPY --chmod=0755 scripts/dal-mainnet-archiver/dal-node-archiver.sh /usr/local/bin/dal-node-archiver.sh

# Optional: expose the default data dir as a volume
VOLUME ["/root/tezos-dal-archives"]

# Run the script directly
ENTRYPOINT ["/usr/local/bin/dal-node-archiver.sh"]
CMD ["run"]
