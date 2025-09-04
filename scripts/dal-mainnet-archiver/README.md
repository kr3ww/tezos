# Tezos DAL Archiver


This directory contains a shell script, and Docker file using the script as an
entrypoint, to run a **Tezos L1 node** and multiple **DAL archiver nodes**
either locally or inside a container. The script supports:

- Multiple DAL slots (default is 0-31), distributed over N nodes;
- Both **bare-metal** and **Docker** deployment;
- L1 Snapshot download & import (via URL or local file)
- L1 or external RPC setup
- Restart-on-crash supervision
- Port range mapping per DAL slot
- Flexible working directory layout


## Options and Profiles

Run the container or script with `--help` to view all available configuration flags:

```bash
./scripts/dal-mainnet-archiver/dal-node-archiver.sh --help
docker run --rm dal-archiver:latest --help
```

- Ports are auto-mapped per slot (p2p: 12000+i, RPC: 13000+i, metrics: 14000+i).
- Default working directory inside Docker: `/root/tezos-dal-archives`.

## Shell Script Basic Usage

```bash
# Start 8 DAL nodes + L1 node (slots 0..31), background supervisor

./scripts/dal-mainnet-archiver/dal-node-archiver.sh start --import-l1-snapshot=true

# Foreground mode (useful for Docker)

./scripts/dal-mainnet-archiver/dal-node-archiver.sh run --import-l1-snapshot="/some/path"

# Monitor what's running

./scripts/dal-mainnet-archiver/dal-node-archiver.sh status

# Stop or kill all archiver processes

./scripts/dal-mainnet-archiver/dal-node-archiver.sh stop
./scripts/dal-mainnet-archiver/dal-node-archiver.sh kill

# Show help

./scripts/dal-mainnet-archiver/dal-node-archiver.sh --help
./scripts/dal-mainnet-archiver/dal-node-archiver.sh run --help
```

## Docker Setup


```bash
# Build the image

docker build \
  -t dal-archiver:latest \
  -f scripts/dal-mainnet-archiver/dal-node-archiver.dockerfile \
  .

# Run an instance (full setup)

mkdir -p "$PWD/tezos-dal-archives"
wget https://snapshots.tzinit.org/mainnet/rolling -o $PWD/tezos-dal-archives/snapshot_mainnet_rolling --show-progress
docker run -d --name dal-archiver \
  -v "$PWD/tezos-dal-archives:/root/tezos-dal-archives" \
  -p 8732:8732 \
  -p 12000-12031:12000-12031 \
  -p 13000-13031:13000-13031 \
  -p 14000-14031:14000-14031 \
  dal-archiver:latest \
  run --import-l1-snapshot="/root/tezos-dal-archives/snapshot_mainnet_rolling"

# Run (DAL-only, external L1)

mkdir -p "$PWD/tezos-dal-archives"
docker run -d --name dal-archiver \
  -v "$PWD/tezos-dal-archives:/root/tezos-dal-archives" \
  -p 12000-12031:12000-12031 \
  -p 13000-13031:13000-13031 \
  -p 14000-14031:14000-14031 \
  dal-archiver:latest \
  run --start-l1-node=false \
      --slot-indices-ranges 0:7 \
      --external-l1-rpc-url=http://<L1_RPC_HOST>:<L1_RPC_PORT>

# Monitor logs

docker logs -f dal-archiver

# Stop and clean up

docker stop dal-archiver
docker rm dal-archiver
```

## Requirements

- `octez-node` and `octez-dal-node` must be available in PATH or next to the script.
- For Docker: based on tezos/tezos:latest, includes curl, procps, ca-certificates, bash.
