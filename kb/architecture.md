---
title: "Proto Alpha Architecture"
last-updated: 2026-04-01
status: draft
---

# Proto Alpha Architecture

## Overview

The protocol (`src/proto_alpha/lib_protocol/`) is a self-contained OCaml program that implements the Tezos economic protocol. It is compiled against [Protocol Environment V17](environment.md) and produces a deterministic state machine: given a context (ledger state) and a block of operations, it produces a new context.

The protocol hash is computed from the contents of `lib_protocol/` only. Files outside this directory (tests, client libraries, plugins) are NOT part of the protocol hash.

## The Abstraction Tower

The protocol is organized as a **layered abstraction tower**. Modules are listed in strict linking order in `TEZOS_PROTOCOL` (307 modules). Dependencies flow upward only — lower modules cannot reference higher ones.

```
Layer 5: ENTRY POINT
  Main ─── implements Updater.PROTOCOL

Layer 4: VALIDATION & APPLICATION
  Validate ─── stateless validation (checks legality)
  Apply ─── stateful application (updates context)
  Amendment ─── governance voting logic
  Baking ─── block production helpers
  Dal_apply, Zk_rollup_apply ─── domain-specific application

Layer 3: ALPHA_CONTEXT (the big abstraction barrier)
  Alpha_context ─── type-safe wrapper over Raw_context
  Exposes all sub-modules (Slot, Level, Cycle, Tez, etc.)
  Above this: code uses Alpha_context.t, never Raw_context.t

Layer 2: STORAGE MODULES (*_storage.ml)
  Contract_storage, Delegate_storage, Vote_storage, ...
  Token ─── balance management across all token kinds
  Staking, Clst_storage ─── staking mechanics
  These enforce domain invariants on context mutations

Layer 1: STORAGE INFRASTRUCTURE
  Raw_context ─── wraps Environment Context.t
  Storage_functors ─── generic typed accessors (functors)
  Storage ─── instantiated storage accessors (auto-composed)
  Storage_description ─── metadata for RPC introspection

Layer 0: TYPE REPRESENTATIONS (*_repr.ml)
  Tez_repr, Round_repr, Level_repr, Contract_repr, ...
  Pure types with encodings, comparisons, no storage access
  Michelson_v1_primitives ─── Michelson AST node types
```

## The Big Abstraction Barrier: Alpha_context

`Alpha_context` (`alpha_context.mli` — ~6000 lines) is the central interface. It separates:

Y- **Below** (Layers 0-2): Low-level storage access, raw key-value operations, invariant enforcement
- **Above** (Layers 3-5): High-level protocol logic that works with typed, validated data

**Key rule**: Code above `Alpha_context` never touches `Raw_context.t` directly. All access goes through the typed interface exposed in `alpha_context.mli`.

`Alpha_context.t` is an **immutable snapshot** of ledger state. Operations create new snapshots; the original is never mutated.

### Lifecycle

1. **Creation**: `prepare` (from existing context) or `prepare_first_block` (genesis/migration)
2. **Modification**: Through typed operations in the Alpha_context signature
3. **Finalization**: `finalize` produces the updated context for the shell

## Module Naming Conventions

| Pattern | Purpose | Example |
|---------|---------|---------|
| `*_repr.ml` | Pure types + encodings, no storage | `tez_repr.ml`, `round_repr.ml` |
| `*_storage.ml` | Storage access with invariants | `delegate_storage.ml` |
| `*_costs.ml` | Gas cost functions | `michelson_v1_gas_costs.ml` |
| `*_costs_generated.ml` | Auto-generated cost models from benchmarks | `script_repr_costs_generated.ml` |
| `*_services.ml` | RPC endpoint definitions | (in lib_plugin, not lib_protocol) |

## Key Entry Points for Reading Code

Start from these files to understand the protocol:

1. **`main.ml`** — Protocol entry point, implements `Updater.PROTOCOL`. Start here to see the top-level API.
2. **`apply.ml`** — How operations modify state. Follow `apply_operation` to see each operation type handled.
3. **`validate.ml`** — How operations are checked for legality before application.
4. **`alpha_context.mli`** — The type-safe interface. Skim this to see what data the protocol manages.
5. **`storage.ml`** / **`raw_context.ml`** — How data is stored in the context tree.

## Directories Outside lib_protocol

| Directory | Purpose | In protocol hash? |
|-----------|---------|-------------------|
| `lib_protocol/` | Core economic protocol | **Yes** |
| `lib_protocol/test/` | Protocol unit/integration tests | No |
| `lib_client/` | Client-side protocol bindings | No |
| `lib_client_commands/` | CLI command definitions | No |
| `lib_plugin/` | Mempool filtering, shell RPCs | No |
| `lib_delegate/` | Baker/consensus daemon logic | No |
| `lib_agnostic_baker/` | Protocol-agnostic baker | No |
| `lib_parameters/` | Protocol constant definitions | No |
| `lib_benchmark/` | Snoop benchmarks for gas | No |
| `lib_dal/` | DAL node utilities | No |
| `lib_sc_rollup/` | Rollup node utilities | No |
| `parameters/` | Generated JSON parameter files | No |
| `bin_baker/` | Baker binary entry point | No |
| `bin_accuser/` | Accuser binary entry point | No |

## See Also

- [Module Map](module-map.md) — Complete categorized list of all modules
- [Storage System](storage/storage-system.md) — How the functor-based storage works
- [Protocol Environment](environment.md) — What APIs are available to protocol code
