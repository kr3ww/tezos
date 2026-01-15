# Etherlink CLAUDE.md

This file provides guidance to Claude Code when working with the Etherlink
codebase.

## Overview

Etherlink is an EVM-compatible Layer 2 rollup built on Tezos Smart Rollups. It
consists of:

- **Kernel**: A Rust/WASM program that runs inside the Tezos Smart Rollup,
  implementing the EVM execution environment
- **EVM Node**: An OCaml application (`octez-evm-node`) that provides JSON-RPC
  endpoints and manages kernel execution
- **L1 Contracts**: Ligo smart contracts deployed on Tezos L1 for the bridge

## Build Commands

```bash
# Build everything (kernel + evaluation tools + preimages)
make -f etherlink.mk build

# Build kernel only
make -C etherlink/kernel_latest build

# Build debug kernel (with symbols)
make -C etherlink/kernel_latest build-debug

# Build EVM node (OCaml)
make octez-evm-node

# Build evaluation/benchmark tools
make -C etherlink/kernel_latest build-evm-evaluation
make -C etherlink/kernel_latest build-revm-evaluation

# Install Rust toolchain and dependencies
make -f etherlink.mk build-deps
make -f etherlink.mk build-dev-deps
```

## Testing

```bash
# Run kernel unit tests (Rust)
make -f etherlink.mk test
# or
make -C etherlink/kernel_latest test

# Run with increased stack size (required for some tests)
RUST_MIN_STACK=100000000 cargo test --manifest-path etherlink/kernel_latest/Cargo.toml

# Run Tezt integration tests
dune exec tezt/tests/main.exe -- evm      # All EVM tests
dune exec tezt/tests/main.exe -- sequencer # Sequencer tests

# Run linting and format checks
make -f etherlink.mk check
make -C etherlink/kernel_latest check
```

## Code Formatting

```bash
# Format Rust code
cargo fmt --manifest-path etherlink/kernel_latest/Cargo.toml

# Check formatting without modifying
cargo fmt --manifest-path etherlink/kernel_latest/Cargo.toml --check

# Clippy linting
cargo clippy --manifest-path etherlink/kernel_latest/Cargo.toml
```

## Directory Structure

### Kernel Versions

Multiple kernel versions exist, named after releases:

| Directory | Version | Storage Version | Notes |
|-----------|---------|-----------------|-------|
| `kernel_latest/` | Development | Latest | Active development |
| `kernel_farfadet_dev/` | Farfadet Dev | 45 | Etherlink 6 development |
| `kernel_farfadet/` | Farfadet | 44 | Etherlink 6 release |
| `kernel_farfadet_r1/` | Farfadet R1 | 44 | Etherlink 6 revision 1 |
| `kernel_ebisu/` | Ebisu | 38 | Etherlink 5 |
| `kernel_dionysus/` | Dionysus | - | Earlier version |
| `kernel_calypso/` | Calypso | - | Earlier version |
| `kernel_bifrost/` | Bifrost | - | Earlier version |

The `kernels-<hash>/` directories contain pre-built kernel binaries for CI
caching.

### Executables (`bin_*/`)

- **`bin_node/`** - Main EVM node (`octez-evm-node`)
  - Provides JSON-RPC API (Ethereum-compatible)
  - Modes: sequencer, observer, sandbox
  - Key subdirectory: `lib_dev/` contains core node logic

- **`bin_dsn_node/`** - Distributed Sequencer Node (Rust)
  - Decentralized sequencer implementation
  - Build: `cargo build --manifest-path etherlink/bin_dsn_node/Cargo.toml`

- **`bin_floodgate/`** - TPS stress testing tool
  - Generates transaction load for benchmarking

- **`bin_benchmark_producer/`** - Block generation benchmark
  - Tezt scenario for performance testing

- **`bin_outbox_monitor/`** - L1 outbox message monitor
  - Tracks withdrawal claims on L1

- **`bin_courier/`** - Message relay utility

### Libraries (`lib_*/`)

- **`lib_wasm_runtime/`** - FFI bridge between OCaml node and Rust WASM
  - Compiles kernel to native code for direct execution
  - `build.rs` generates OCaml bindings

- **`lib_wasm_runtime_callbacks/`** - Callback infrastructure for FFI

### Kernel Source (`kernel_latest/`)

```
kernel_latest/
├── kernel/          # Main EVM kernel implementation
├── ethereum/        # Ethereum type abstractions
├── revm/            # REVM wrapper (Rust EVM)
├── tezos/           # Tezos Smart Rollup integration
├── tezos_execution/ # Tezos X experimental features
├── runtime/         # Smart Rollup runtime bindings
├── storage/         # Persistent storage layer
├── indexable_storage/ # Optimized indexed storage
├── logging/         # Kernel logging
├── tracing/         # Performance tracing
├── evm_evaluation/  # EVM benchmark tool
└── revm_evaluation/ # REVM benchmark tool
```

### L1 Smart Contracts (`tezos_contracts/`)

Bridge contracts written in Ligo (MLigo):

- `evm_bridge.mligo` - Main deposit bridge
- `delayed_transaction_bridge.mligo` - Time-locked transactions
- `fa_bridge/` - FA token bridge (ERC-20 equivalent)
- `fast_withdrawal_mockup.mligo` - Fast withdrawal logic
- `service_provider.mligo` - Sequencer service provider
- `governance/` - Governance contracts

Compile with: `ligo compile contract <file>.mligo -o <file>.tz`

### Configuration (`config/`)

YAML configuration files for different networks:

- `dev.yaml` - Local development (includes test accounts)
- `ghostnet.yaml` - Ghostnet testnet
- `sequencer.yaml` - Sequencer-specific config
- `dailynet.yaml` - Daily test network

### Scripts (`scripts/`)

- `benchmark_*.sh` - Performance benchmarking
- `build-wasm.sh` - WASM build helper
- `update_preimages.sh` - Update kernel preimages
- `docker-compose/` - Docker configurations
- `contracts/` - Solidity test contracts

### Testing (`tezt/`)

Integration tests using the Tezt framework:

- `tests/evm_rollup.ml` - Core rollup functionality
- `tests/evm_sequencer.ml` - Sequencer behavior
- `tests/eth_call.ml` - eth_call RPC tests
- `tests/preconfirmation.ml` - Sub-block latency tests
- `benchmarks/` - Performance scenarios

## Key Concepts

### Architecture

```
┌─────────────────────────────────────────────────────────┐
│                    EVM Node (OCaml)                     │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────────┐  │
│  │  JSON-RPC   │  │  Sequencer  │  │  Block Producer │  │
│  └─────────────┘  └─────────────┘  └─────────────────┘  │
│                         │                               │
│              ┌──────────▼──────────┐                    │
│              │   WASM Runtime/FFI  │                    │
│              └──────────┬──────────┘                    │
└─────────────────────────┼───────────────────────────────┘
                          │
┌─────────────────────────▼───────────────────────────────┐
│                    Kernel (Rust/WASM)                   │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────────┐  │
│  │    REVM     │  │   Storage   │  │   Precompiles   │  │
│  └─────────────┘  └─────────────┘  └─────────────────┘  │
└─────────────────────────────────────────────────────────┘
```

### Kernel vs Node

- **Kernel** (Rust): Runs in the Smart Rollup VM, executes EVM transactions,
  manages state. Deterministic and provable.
- **Node** (OCaml): External interface, provides RPC, manages kernel execution,
  handles networking.

### Native Execution

The node can execute kernel logic in two modes:

1. **WASM Interpretation**: Kernel runs in WASM VM (slower, matches rollup)
2. **Native Execution**: Kernel compiled to native code via FFI (faster)

Native execution is used for production performance while WASM ensures
correctness proofs.

### Storage Versions

Each kernel version has a storage version number. Migrations happen
automatically when the kernel detects an older storage version. Breaking
storage changes require a new kernel release.

### Sequencer Modes

- **Sequencer**: Produces blocks, orders transactions (centralized)
- **Observer**: Follows sequencer, validates blocks
- **Sandbox**: Local testing without L1 connection

### L1-L2 Bridge

- **Deposits**: Users send to L1 bridge contract → kernel processes inbox
  message → credits account on L2
- **Withdrawals**: Users call L2 precompile → kernel writes outbox message →
  users claim on L1 after challenge period

## Development Workflow

### Adding a New Feature to the Kernel

1. Implement in `kernel_latest/kernel/` or relevant crate
2. Add tests in the same crate
3. Run `make -C etherlink/kernel_latest test`
4. Run `make -C etherlink/kernel_latest check` for linting

### Testing with the Node

1. Build kernel: `make -f etherlink.mk build`
2. Build node: `make octez-evm-node`
3. Run sandbox: `./octez-evm-node run sandbox --kernel etherlink/kernel_latest/target/wasm32-unknown-unknown/release/evm_kernel.wasm`

### Running Integration Tests

```bash
# Run specific test file
dune exec tezt/tests/main.exe -- --file evm_rollup.ml

# Run tests matching pattern
dune exec tezt/tests/main.exe -- -t "sequencer"

# Run with verbose output
dune exec tezt/tests/main.exe -- evm --info
```

## Changelog Files

- `CHANGES_NODE.md` - EVM node changes
- `CHANGES_KERNEL.md` - Kernel changes (mainnet)
- `CHANGES_KERNEL_PREMAINNET.md` - Pre-mainnet kernel changes
- `CHANGES_DSN_NODE.md` - Distributed sequencer changes
- `CHANGES_ROLLUP_NODE.rst` - Rollup node changes

## Version Requirements

- Rust: 1.88.0
- WASM target: `wasm32-unknown-unknown`
- Cargo components: `rustfmt`, `clippy`
