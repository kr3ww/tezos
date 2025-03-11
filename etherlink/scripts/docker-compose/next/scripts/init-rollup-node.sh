#!/bin/sh

if [ ! -f "/opt/data/rollup-node/store.sqlite" ]; then
  octez-smart-rollup-node --endpoint http://octez-node:8732 \
    snapshot import /opt/data/rollup-node/snapshot.full \
    --data-dir /opt/data/rollup-node --no-check
  rm -f /opt/data/rollup-node/snapshot.full
fi

if [ ! -f "/opt/data/rollup-node/config.json" ]; then
  ln -s /opt/etc/rollup-node.json /opt/data/rollup-node/config.json
fi
