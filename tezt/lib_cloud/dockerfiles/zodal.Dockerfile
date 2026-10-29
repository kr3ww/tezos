# Post-quantum (ZODA) DAL tezt-cloud image. Sibling of dal.Dockerfile, trimmed
# for the sandbox MVP (see dal-pq-notes/cloud-dal-zodal-port.md, Stage 2a):
#   - no DAL trusted setup is copied: ZODA is post-quantum and uses no KZG SRS;
#   - only the binaries the MVP ZODAL scenario runs are shipped: octez-node, the
#     ZODA octez-dal-node, octez-client, and octez-baker (the agnostic baker, for
#     the daemon attestation path; the bake_for path does not use it). The
#     smart-rollup / EVM / teztale / floodgate binaries are deferred peripherals
#     (add them here when the corresponding scenario features are ported).
#
# When copying this image, feel free to change to debian:stable if you
# encounter any dependency issue
FROM debian:sid AS raw

# ignore "Pin versions in apt get install" hadolint warning
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y \
    # netbase is needed to handle transport services
    netbase \
    # python3 is not strictly needed but could be used to run an html server for example
    python3 \
    # openssh-server is needed for sshd; openssh-client provides scp, which the
    # tezt-cloud orchestrator uses to copy files into the container ([scp -O]
    # runs the remote scp binary, so sshd + sftp-server alone are not enough)
    openssh-server openssh-client \
    # Tezos dependencies
    libgmp-dev curl libev-dev libhidapi-dev \
    # Teztale dependencies
    libpq-dev \
    # Dependencies needed for tezt-cloud
    docker.io docker-cli screen file \
    # iproute2 installs traffic control tooling
    iproute2 \
    # Can be used to monitor process individually
    prometheus-process-exporter \
    # rotation for logs
    logrotate \
    # display file content
    less \
    # emacs can be useful for debugging
    emacs \
    # wget can be used to import snapshots
    wget \
    # Necessary certificates for mirages dependencies
    ca-certificates \
    # jq is useful for pretty-printing json
    jq \
    # nginx is used as reverse proxy to balance the load between DAL nodes
    nginx \
    # DL3015: Use --no-install-recommends
    --no-install-recommends && \
    # DL3009: Delete the apt-get lists after Installing
    rm -rf /var/lib/apt/lists/* && \
    # To create and make the /usr/bin/python binary points to /usr/bin/python3 binary
    update-alternatives --install /usr/bin/python python /usr/bin/python3 1 && \
    # This directory is necessary for running sshd
    mkdir -p /run/sshd && \
    # A server ssh also requires a key. We generate one for all the main schemes
    mkdir -p /root/.ssh && \
    ssh-keygen -A
# The public key giving access in ssh to the container
ARG SSH_PUBLIC_KEY
# The key is added to already existing keys
RUN echo $SSH_PUBLIC_KEY >> /root/.ssh/authorized_keys
# Copy zcash params from local machine to the remote one
ARG ZCASH_PARAMS_PATH
COPY $ZCASH_PARAMS_PATH /usr/local/share/zcash-params
# NB: no DAL trusted setup is copied — ZODA uses no KZG SRS.
# We run the ssh server but not as a daemon on the port 30000
CMD ["-D", "-p", "30000", "-e"]
ENTRYPOINT ["/usr/sbin/sshd"]

FROM raw AS full
# Path where binaries should be stored on the docker container
ARG BINARIES_DESTINATION_PATH
COPY ./octez-node $BINARIES_DESTINATION_PATH/octez-node
COPY ./octez-dal-node $BINARIES_DESTINATION_PATH/octez-dal-node
COPY ./octez-client $BINARIES_DESTINATION_PATH/octez-client
COPY ./octez-baker $BINARIES_DESTINATION_PATH/octez-baker
