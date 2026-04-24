# tzel.Dockerfile — fat image for the shadownet tzel scenario.
#
# Invoke via `TEZT_CLOUD=tzel`; lib_cloud then picks this file up via
# `lib_cloud/dockerfiles/<alias>.Dockerfile`.
#
# Prerequisite: the tzel binaries and Cairo executables must be staged
# under `<tezos-root>/pre-built/tzel/`. Run the sibling script in
# tzel-infra:
#
#     cd ~/git/tzel-infra && ./scripts/build-tzel-for-cloud.sh
#
# That script drops a symlink at `<tezos-root>/pre-built/tzel` pointing
# into `tzel-infra/services/wallet/pre-built/`. `docker build` follows
# the symlink through the COPY directives below.
#
# Octez binaries (`octez-node`, `octez-client`,
# `octez-smart-rollup-node`, `octez-dal-node`) must also be present at
# the tezos-root — same contract as `dal.Dockerfile`.
#
# SSH preamble is lifted verbatim from `dal.Dockerfile` so the image
# integrates with lib_cloud's SSH-over-30000 agent model.

FROM debian:sid AS raw

# ignore "Pin versions in apt get install" hadolint warning
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y \
    # netbase is needed to handle transport services
    netbase \
    # python3 is not strictly needed but could be used to run an html server for example
    python3 \
    # openssh-server is needed for sshd
    openssh-server \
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
# Copy DAL trusted setup from local macine to the remote machine
ARG DAL_TRUSTED_SETUP_PATH
COPY $DAL_TRUSTED_SETUP_PATH /usr/local/share/dal-trusted-setup

FROM raw AS full

# ── Octez binaries ────────────────────────────────────────────────────
# Same contract as dal.Dockerfile: the caller stages these at the tezos
# project root before `docker build`.
COPY ./octez-node              /usr/local/bin/octez-node
COPY ./octez-client            /usr/local/bin/octez-client
COPY ./octez-baker             /usr/local/bin/octez-baker
COPY ./octez-smart-rollup-node /usr/local/bin/octez-smart-rollup-node
COPY ./octez-dal-node          /usr/local/bin/octez-dal-node

# ── tzel binaries ─────────────────────────────────────────────────────
# Staged in by `tzel-infra/scripts/build-tzel-for-cloud.sh` via the
# `<tezos-root>/pre-built/tzel` symlink. Five binaries + one directory
# of Cairo artefacts.
COPY pre-built/tzel/tzel-wallet-daemon   /usr/local/bin/tzel-wallet-daemon
COPY pre-built/tzel/tzel-proving-service /usr/local/bin/tzel-proving-service
COPY pre-built/tzel/tzel-operator        /usr/local/bin/tzel-operator
COPY pre-built/tzel/tzel-wallet          /usr/local/bin/tzel-wallet
COPY pre-built/tzel/reprove              /usr/local/bin/reprove
COPY pre-built/tzel/executables/         /usr/local/share/tzel-executables/
COPY pre-built/tzel/tez_bridge_ticketer.tz /usr/local/share/tzel-executables/tez_bridge_ticketer.tz

# We run the ssh server but not as a daemon on the port 30000
EXPOSE 30000
CMD ["-D", "-p", "30000", "-e"]
ENTRYPOINT ["/usr/sbin/sshd"]
