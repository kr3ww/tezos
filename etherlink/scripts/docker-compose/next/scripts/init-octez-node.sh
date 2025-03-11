#!/bin/sh

HISTORY=rolling

if [ ! -f "/opt/data/octez-node/identity.json" ]; then
  wget https://snapshots.tzinit.org/mainnet/$HISTORY -O /tmp/snapshot.$HISTORY
  octez-node snapshot info /tmp/snapshot.$HISTORY
  octez-node snapshot import /tmp/snapshot.$HISTORY \
    --data-dir /opt/data/octez-node --no-check
  rm -rf /tmp/snapshot.$HISTORY
  octez-node identity generate --data-dir /opt/data/octez-node
fi
