#!/bin/sh

if [ ! -f "/opt/data/rollup-node/store.sqlite" ]; then
  wget https://snapshots.tzinit.org/etherlink-mainnet/eth-mainnet.full -O /opt/data/rollup-node/snapshot.full
  octez-smart-rollup-node snapshot info /opt/data/rollup-node/snapshot.full
fi
