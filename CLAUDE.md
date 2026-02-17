# CLAUDE.md

Quick reference for Claude Code working on the Octez (Tezos) codebase.

## Project Overview

Octez is the official implementation of the Tezos blockchain. It includes the node, client, baker, accuser, and other daemons. The codebase is primarily OCaml with some Rust components.

## Essential Commands

### Build
```bash
make                    # Build all executables (dev profile)
make release            # Build release executables
make octez              # Build Octez-only executables
make octez-layer1       # Build Layer 1 executables only
make octez-node         # Build specific executable
```

### Test
```bash
make test               # Run all tests
make test-unit          # Run unit tests (fastest)
make test-tezt          # Run Tezt integration tests
make test-tezt-i        # Run Tezt with info logs
dune exec tezt/tests/main.exe -- <tag>  # Run specific Tezt tests
```

### Format & Lint
```bash
make fmt                # Format all code (OCaml, Python, Shell)
make fmt-ocaml          # Format OCaml only
make check-linting      # Check all linting
make check-ocaml-linting  # Run semgrep OCaml linting
dune build @fmt --auto-promote  # Auto-fix OCaml formatting
```

## Key Rules

1. **Formatting**: Every commit must be properly formatted. Run `make fmt` before committing.

2. **License Header**: All OCaml files must start with:
```ocaml
(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: [year(s)] [Holder <email>]                        *)
(*                                                                           *)
(*****************************************************************************)
```

3. **Commit Format**: `<Component>: <message in imperative mood>`
   Example: `Shell: fix bug in RPC handler`

4. **Error Handling**: Use `result` or `tzresult`, avoid exceptions for control flow.

5. **Interface Files**: Provide `.mli` files for public modules with `(** ... *)` documentation.

6. **No `Obj.magic`**, no mutable globals, no incomplete pattern matches.

7. **Avoid**: `List.hd`, `Option.get` — use pattern matching or `_opt` variants.

## Repository Structure

```
src/                    # Main source code
  bin_*/                # Binaries (node, client, baker, etc.)
  lib_*/                # Libraries
  proto_*/              # Protocol implementations
tezt/                   # Tezt integration tests
  tests/                # Test implementations
docs/                   # Documentation (Sphinx/RST)
etherlink/              # Etherlink (EVM) components
opam/                   # OCaml package definitions
scripts/                # Build and CI scripts
```

## Testing Frameworks

- **Tezt**: Primary framework for integration/system tests (`tezt/tests/`)
- **Alcotezt**: Unit tests (Alcotest-compatible wrapper for Tezt)
- **QCheck**: Property-based testing
- **ppx_expect**: Inline expectation tests

## Logging Levels

- `Debug`: Developer tracing (verbose)
- `Info`: Additional non-critical info
- `Notice` (default): User-relevant progress
- `Warning`: Requires attention
- `Error`: Requires intervention
- `Fatal`: Unrecoverable (use sparingly, never in libraries)

## Quick References

- Full coding guidelines: `docs/developer/guidelines.rst`
- Contributing guide: `docs/developer/contributing.rst`
- Testing guide: `docs/developer/testing.rst`
- Detailed agent instructions: `AGENT.md`
