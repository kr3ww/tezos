# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with
code in this repository.

## Repository Overview

This is **Octez**, the main implementation of the Tezos blockchain. Tezos is a
distributed consensus platform with meta-consensus capability (on-chain
governance for protocol upgrades).

The master repository is at https://gitlab.com/tezos/tezos - issues and merge
requests should go there, not GitHub.

## Build Commands

```bash
# Build all executables (dev profile)
make

# Build release executables only
make release

# Build specific executable
make octez-node
make octez-client
make octez-evm-node

# Build with specific executables
make OCTEZ_EXECUTABLES='octez-node octez-client'

# Regenerate dune/opam files after modifying manifest
make -C manifest
```

## Testing

```bash
# Run all tests
make test

# Unit tests
make test-unit                    # All unit tests
make test-proto-unit              # Protocol unit tests only
make test-nonproto-unit           # Non-protocol unit tests only
make test-unit-alpha              # Alpha protocol tests only

# Tezt integration tests (OCaml test framework)
make test-tezt                    # Run all tezt tests
make test-tezt-i                  # Run with --info flag
dune exec tezt/tests/main.exe -- <filter>  # Run specific tests

# Single package test
make <package>.test               # e.g., make octez-libs.test
```

## Code Formatting

```bash
make fmt                          # Format all (OCaml + Python + Shell)
make fmt-ocaml                    # Format OCaml only (uses ocamlformat 0.27.0)
make check-linting                # Check formatting without modifying
```

## Architecture

### Source Structure

- **`src/`** - Main OCaml source code (~90 libraries, ~30 protocol versions)
  - `lib_*` - Core libraries (base, crypto, context, shell, etc.)
  - `proto_*` - Protocol implementations (000-024 + alpha)
  - `bin_*` - Executable entry points (node, client, baker, etc.)

- **`tezt/`** - Tezt test framework and integration tests
  - `tests/` - Main test suite
  - `lib_tezos/` - Tezos-specific test utilities

- **`etherlink/`** - Etherlink (EVM-compatible L2)
  - `bin_node/` - EVM node implementation
  - `kernel_latest/` - Rust-based EVM kernel (WASM)
  - `tezos_contracts/` - L1 smart contracts

### Key Concepts

**Protocol vs Shell**: The protocol (`src/proto_*/lib_protocol/`) is the
consensus state machine subject to on-chain governance. The shell is everything
else and can vary between node implementations.

**Protocol Alpha**: `src/proto_alpha/` is the development version of the
protocol. Production protocols are numbered (e.g., `proto_024_PtTALLiN`).

**Manifest System**: `dune` and `.opam` files are generated from
`manifest/main.ml`. Never edit them directly.

### Main Executables

- `octez-node` - Blockchain node
- `octez-client` - CLI wallet and contract interaction
- `octez-baker` / `octez-accuser` - Consensus participation
- `octez-smart-rollup-node` - Smart rollup node
- `octez-evm-node` - Etherlink EVM node
- `octez-dal-node` - Data availability layer node

## Etherlink/Kernel Development

```bash
# Build EVM kernel (Rust/WASM)
make -f etherlink.mk build

# Run kernel tests
make -f etherlink.mk test

# Build kernel dependencies
make -f etherlink.mk build-deps
```

The kernel is in `etherlink/kernel_latest/` and compiles to WASM for the smart
rollup.

## Version Requirements

- OCaml: 5.3.0
- Rust: 1.88.0
- opam: 2.x
- ocamlformat: 0.27.0

## Contributing

- Shell changes: branch from `master`, submit MR to `master`
- Protocol changes: branch from `master`, modify `proto_alpha`, follow
  governance process
- Always run `make -C manifest` after changing target declarations
