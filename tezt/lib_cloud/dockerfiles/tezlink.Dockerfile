FROM archlinux:latest AS base

# Base packages
RUN pacman -Syu --noconfirm archlinux-keyring && \
  pacman -Syu --noconfirm --needed \
  iana-etc openssh \
  gmp curl libev hidapi \
  postgresql postgresql-libs \
  docker screen file \
  iproute2 \
  emacs wget ca-certificates jq nginx which \
  libfaketime \
  sudo git tar && \
  pacman -Scc --noconfirm

# process-exporter (upstream tarball)
ARG PROCESS_EXPORTER_VERSION=0.8.6
RUN set -eux; \
  arch="$(uname -m)"; \
  case "$arch" in \
  x86_64)  PKGARCH=amd64 ;; \
  aarch64) PKGARCH=arm64 ;; \
  armv7l)  PKGARCH=armv7 ;; \
  armv6l)  PKGARCH=armv6 ;; \
  *) echo "Unsupported arch: $arch" >&2; exit 1 ;; \
  esac; \
  url="https://github.com/ncabatoff/process-exporter/releases/download/v${PROCESS_EXPORTER_VERSION}/process-exporter-${PROCESS_EXPORTER_VERSION}.linux-${PKGARCH}.tar.gz"; \
  wget -q "${url}" -O /tmp/process-exporter.tgz; \
  tar -xzf /tmp/process-exporter.tgz -C /tmp; \
  mv /tmp/process-exporter-*/process-exporter /usr/local/bin/process-exporter; \
  rm -rf /tmp/process-exporter*; \
  chmod +x /usr/local/bin/process-exporter

# sshd setup
RUN mkdir -p /run/sshd /root/.ssh && ssh-keygen -A

# SSH key (optional)
ARG SSH_PUBLIC_KEY
RUN [ -n "$SSH_PUBLIC_KEY" ] && printf '%s\n' "$SSH_PUBLIC_KEY" >> /root/.ssh/authorized_keys || true

# Copy parameters (paths provided at build-time)
ARG ZCASH_PARAMS_PATH
COPY $ZCASH_PARAMS_PATH /usr/local/share/zcash-params
ARG DAL_TRUSTED_SETUP_PATH
COPY $DAL_TRUSTED_SETUP_PATH /usr/local/share/dal-trusted-setup

# Allow per-user env and preload Arch's libfaketime
RUN sed -i 's/^\(#\s*\)\?PermitUserEnvironment .*/PermitUserEnvironment yes/' /etc/ssh/sshd_config && \
  echo 'LD_PRELOAD=/usr/lib/faketime/libfaketime.so.1' >> /root/.ssh/environment


RUN set -eux; \
    curl -fsSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh; \
    chmod +x /tmp/dotnet-install.sh; \
    /tmp/dotnet-install.sh --channel 9.0 --install-dir /usr/share/dotnet; \
    ln -s /usr/share/dotnet/dotnet /usr/bin/dotnet; \
    rm -f /tmp/dotnet-install.sh; \
    mkdir -p /run/sshd; \
    mkdir -p /root/.ssh; \
    ssh-keygen -A

# --- PostgreSQL "service" shim (so `service postgresql start` works) ---
RUN set -eux; \
  mkdir -p /run/postgresql && chown postgres:postgres /run/postgresql; \
  install -d -o postgres -g postgres /var/lib/postgres /var/lib/postgres/data; \
  cat > /usr/local/bin/service <<'EOF' && chmod +x /usr/local/bin/service && ln -sf /usr/local/bin/service /usr/sbin/service
#!/bin/sh
set -eu
cmd="${1:-}"
sub="${2:-}"
pgdata=/var/lib/postgres/data
pgrun=/run/postgresql
case "$cmd" in
  postgresql)
    case "$sub" in
      start)
        [ -s "$pgdata/PG_VERSION" ] || su - postgres -c "initdb -D \"$pgdata\" --locale=C --encoding=UTF8"
        su - postgres -c "pg_ctl -D \"$pgdata\" -o \"-k $pgrun\" -l \"$pgdata/logfile\" start"
        ;;
      stop)
        su - postgres -c "pg_ctl -D \"$pgdata\" stop -m fast"
        ;;
      status)
        su - postgres -c "pg_ctl -D \"$pgdata\" status" || exit 3
        ;;
      *)
        echo "usage: service postgresql {start|stop|status}" >&2; exit 2;;
    esac
    ;;
  *)
    echo "service: unsupported unit on this image" >&2; exit 127;;
esac
EOF

# Run sshd in the foreground on port 30000
CMD ["-D", "-p", "30000", "-e"]
ENTRYPOINT ["/usr/bin/sshd"]

# -------- second stage: binaries --------
FROM base AS full
ARG BINARIES_DESTINATION_PATH
COPY ./smart-rollup-installer ${BINARIES_DESTINATION_PATH}/smart-rollup-installer
COPY ./evm_kernel.wasm        ${BINARIES_DESTINATION_PATH}/evm_kernel.wasm
COPY ./octez-evm-node         ${BINARIES_DESTINATION_PATH}/octez-evm-node
