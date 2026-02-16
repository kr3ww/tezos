# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

This is the **Octez** repository — the main OCaml implementation of the **Tezos** blockchain. It contains the node, client, baker, accuser, and other tools. The primary language is OCaml (5.3.0), with some Rust components (smart rollup kernels, Etherlink kernels) and Python (docs).

Development happens on GitLab at https://gitlab.com/tezos/tezos. Merge requests target `master`.

## Build System

The project uses **dune** (with opam for dependency management). The `Makefile` wraps dune commands. Build profiles: `dev` (default), `release`, `static`.

### Key Build Commands

```bash
make                           # Build all executables (dev profile)
make release                   # Build released executables (release profile)
make octez-node                # Build a single executable
make OCTEZ_EXECUTABLES='octez-node octez-client'  # Build specific executables (single dune call, more efficient)
make build-deps                # Install build dependencies via scripts/install_build_deps.sh
make build-dev-deps            # Install dev dependencies
```

### Testing

```bash
make test-unit                 # All unit tests (proto + nonproto + other)
make test-proto-unit           # Protocol unit tests only
make test-nonproto-unit        # Non-protocol unit tests only
make test-unit-alpha           # Unit tests for proto_alpha only
make test-tezt                 # Run Tezt integration tests
make test-tezt-i               # Tezt with --info verbosity
make test                      # All tests (unit + tezt)

# Run a specific dune unit test:
dune build @src/lib_base/runtest

# Run a specific Tezt test (system/integration tests):
dune exec tezt/tests/main.exe -- --file <test_file.ml>
dune exec tezt/tests/main.exe -- --title "exact test name"
dune exec tezt/tests/main.exe -- --test "regex pattern"
```

### Linting and Formatting

```bash
make check-linting             # Check scripts, ocamlformat, rust-toolchain, and dune @fmt
make fmt                       # Auto-format all (OCaml + Python + shell)
make fmt-ocaml                 # Auto-format OCaml only (dune @fmt --auto-promote)
make check-ocaml-linting       # Run semgrep on OCaml sources
```

OCaml formatting uses **ocamlformat 0.27.0** (config in `.ocamlformat`, margin=80).

### Manifest System

**dune and .opam files are auto-generated** — do not edit them directly. Instead, edit files in `manifest/` (particularly `manifest/main.ml` and `product_*.ml` files), then regenerate:

```bash
make -C manifest               # Regenerate all dune and .opam files
```

## Architecture

### Source Layout (`src/`)

- **`bin_*`** — Executables: `bin_node` (octez-node), `bin_client` (octez-client), `bin_dal_node`, `bin_smart_rollup_node`, etc.
- **`lib_*`** — Libraries: `lib_base` (fundamental types), `lib_crypto`, `lib_p2p`, `lib_store`, `lib_shell` (node shell logic), `lib_protocol_environment` (protocol sandbox), `lib_protocol_updater`, etc.
- **`proto_*`** — Protocol implementations. Each protocol version is a separate directory:
  - `proto_alpha` — Development protocol (where new features are developed)
  - `proto_NNN_PtXxxxx` — Frozen protocol snapshots (e.g., `proto_024_PtTALLiN`)
  - Each protocol has `lib_protocol/` (core state machine, fully deterministic), `lib_client/`, `lib_delegate/`, `bin_baker/`, `bin_accuser/`, etc.
- **`kernel_sdk/`** — Rust SDK for smart rollup kernels

### Shell vs Protocol Distinction

This is the most important architectural concept:
- **Shell** (`lib_*`, `bin_*`): The node infrastructure — networking, storage, RPC server, chain validation orchestration. Can be modified freely via merge requests.
- **Protocol** (`proto_*/lib_protocol/`): The consensus state machine — deterministic, sandboxed via `lib_protocol_environment`. Changes require on-chain governance voting. New features go into `proto_alpha`, which gets snapshotted for proposals via `scripts/snapshot_alpha.sh`.

### Other Top-Level Directories

- **`tezt/`** — Tezt integration/system test framework and test suite (`tezt/tests/`). Uses the `tezt-tezos` library (`tezt/lib_tezos/`) for Octez-specific test helpers.
- **`etherlink/`** — Etherlink (EVM-compatible L2): EVM node, Rust kernels, Solidity contracts
- **`manifest/`** — Build manifest that generates dune/opam files
- **`ci/`**, **`.gitlab/ci/`** — CI pipeline definitions (GitLab CI)
- **`docs/`** — Developer and user documentation (Sphinx/RST)
- **`brassaia/`**, **`irmin/`** — Vendored storage backends (Irmin variants)
- **`data-encoding/`** — Vendored binary/JSON serialization library
- **`resto/`** — Vendored RPC framework library
- **`scripts/`** — Development and CI utility scripts

### Protocol Environment

Protocols run inside a restricted sandbox (`lib_protocol_environment`) that limits which OCaml modules are available. This ensures protocol determinism. The environment version is defined in each protocol's `TEZOS_PROTOCOL` file.
