#!/bin/sh
set -eu
for _i in $(seq 1 40); do
  if systemctl is-system-running --wait --quiet; then break; fi
  sleep 0.5
done
export OCTEZ_EDITOR="ed"
/opt/octez-setup --backend systemd node --instance ci --network ghostnet --rpc-addr 127.0.0.1:8732 --net-addr 0.0.0.0:9732 --data-dir /srv/octez/ci --init-from genesis --history-mode rolling --enable --start
systemctl is-active --quiet octez-node@ci
/opt/octez-setup list
echo "OK"
