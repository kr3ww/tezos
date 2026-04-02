---
title: "Proto Alpha Development Workflow"
last-updated: 2026-04-01
status: draft
---

# Proto Alpha Development Workflow

## Building

### Full Build

```bash
make                    # Build all executables (dev profile)
make octez              # Build Octez-only (excludes Etherlink, Teztale)
make octez-layer1       # Build Layer 1 only
```

### Building Just the Protocol

```bash
dune build src/proto_alpha/    # Compile proto_alpha and all sub-libraries
```

### Regenerating Auto-Generated Files

Many `dune` and `.opam` files are auto-generated from `manifest/main.ml`. If you change package dependencies or add modules:

```bash
make -C manifest        # Regenerate dune/opam/CI files
make -C manifest check  # Verify generated files are up to date
```

**Never edit auto-generated files directly.** They contain the header: `"This file was automatically generated, do not edit."`

## Adding a New Module to the Protocol

1. Create your `foo.ml` and `foo.mli` files in `src/proto_alpha/lib_protocol/`
2. Add `"Foo"` to the `modules` list in `TEZOS_PROTOCOL` at the correct position (respecting dependency order — your module can only depend on modules listed before it)
3. Run `make -C manifest` to regenerate the dune file
4. Build to verify: `dune build src/proto_alpha/`

## Testing

### Test Organization

```
src/proto_alpha/lib_protocol/test/
├── helpers/        # 53 files — test utilities, mock contexts
├── unit/           # 41 files — isolated component tests
├── integration/    # 80 files — full Alpha_context tests
│   ├── consensus/
│   ├── gas/
│   ├── michelson/
│   ├── operations/
│   ├── validate/
│   └── wasm_kernel/
├── pbt/            # 19 files — property-based tests (QCheck)
├── regression/     # 2 files — regression tests
└── migration/      # 1 file — protocol upgrade tests
```

### Running Tests

```bash
# All protocol tests
dune runtest src/proto_alpha/lib_protocol/

# Specific test file (e.g., unit test for DAL attestations)
dune exec src/proto_alpha/lib_protocol/test/unit/main.exe -- \
  --file test_dal_attestations_repr.ml

# Integration tests (e.g., staking scenarios)
dune exec src/proto_alpha/lib_protocol/test/integration/main.exe -- \
  --file test_scenario_stake.ml

# PBT tests
dune exec src/proto_alpha/lib_protocol/test/pbt/main.exe -- \
  --file test_refutation_game.ml

# Alpha-specific unit tests shortcut
make test-unit-alpha

# All unit tests
make test-unit
```

### Test Helpers

The `test/helpers/` directory provides reusable utilities:

- **`context.ml`** — Create test contexts with configurable parameters
- **`block.ml`** — Bake blocks in tests, apply operations
- **`account.ml`** / **`account_helpers.ml`** — Generate test accounts
- **`consensus_helpers.ml`** — Create attestations, preattestations
- **`contract_helpers.ml`** — Deploy and call contracts
- **`dal_helpers.ml`** — DAL-specific test helpers
- **`adaptive_issuance_helpers.ml`** — Staking/issuance test helpers

### Writing a Test

Test files should include a header:

```ocaml
(** Testing
    -------
    Component:    Protocol (Alpha)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/unit/main.exe -- \
                  --file test_my_feature.ml
    Subject:      Tests for my_feature
*)
```

## Formatting & Linting

```bash
# Format all code (MUST pass before commit)
make fmt

# Format OCaml only
dune build @fmt --auto-promote

# Check all linting
make check-linting

# OCaml semgrep linting
./scripts/semgrep/lint-all-ocaml-sources.sh
```

### Key Semgrep Rules

The CI enforces these patterns (will fail your MR if violated):

- **No `List.length` comparisons** — use `Compare.List_lengths` or `List.compare_lengths`
- **No `List.fold_left f () xs`** — use `List.iter`
- **No `List.concat (List.map ...)`** — use `List.concat_map`
- **No manual monadic folds** — use `List.fold_left_s`, `_e`, `_es`
- **No `List.compare_length_with xs 0`** — use `List.is_empty`

## Protocol-Specific Conventions

### License Header

All new `.ml` and `.mli` files must start with:

```ocaml
(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Your Name <email>                            *)
(*                                                                           *)
(*****************************************************************************)
```

### Error Declaration

Register custom errors with:

```ocaml
type error += My_error of {field : typ}

let () =
  register_error_kind
    `Permanent
    ~id:"proto.alpha.my_error"
    ~title:"My Error"
    ~description:"Description of when this error occurs"
    ~pp:(fun ppf {field} -> Format.fprintf ppf "...")
    Data_encoding.(obj1 (req "field" typ_encoding))
    (function My_error {field} -> Some field | _ -> None)
    (fun field -> My_error {field})
```

### Frozen Protocol Warning

**Never modify `src/proto_0*/lib_protocol/`** — these are frozen protocol snapshots. Their hash is computed from directory contents. Only `proto_alpha/lib_protocol/` is modifiable.

## See Also

- [Architecture](architecture.md) — Understanding what you're building on
- [Module Map](module-map.md) — Where to put new code
