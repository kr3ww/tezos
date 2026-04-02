---
title: "Protocol Environment V17"
last-updated: 2026-04-01
status: draft
---

# Protocol Environment V17

## What Is the Protocol Environment?

The protocol environment is a **sandboxed API** that protocol code compiles against. It provides a restricted subset of OCaml libraries — no file I/O, no system calls, no unsafe operations. This ensures protocol code is deterministic and portable.

**Location**: `src/lib_protocol_environment/`

- Signatures: `sigs/v17/*.mli` (70+ interface files)
- Implementation: `environment_V17.ml[i]`
- Compatibility layers: `structs/v17_*.ml`

## Environment Version

Proto Alpha uses **Environment V17** (declared in `TEZOS_PROTOCOL`):

```json
{ "expected_env_version": 17 }
```

Environments are **append-only** — V17 is a superset of V16. Old protocols compiled against V5 still work because their environment is preserved forever.

## What the Environment Provides

### Core Data Structures

| Module | Description |
|--------|-------------|
| `List`, `Array`, `Seq` | Standard containers (unsafe functions like `List.hd` removed) |
| `Map`, `Set` | Functorized collections |
| `String`, `Bytes` | Text and binary data |
| `Option`, `Result`, `Either` | Sum types for error handling |
| `Hashtbl` | Hash tables (restricted) |
| `Buffer` | Mutable string buffers |

### Cryptography

| Module | Description |
|--------|-------------|
| `Blake2B` | Hashing (with specialized hash types) |
| `Ed25519`, `Secp256k1`, `P256` | Signature schemes |
| `Bls` | BLS signatures (V1+) |
| `Mldsa44` | ML-DSA-44 post-quantum signatures (V16+) |
| `Signature` | Unified multi-scheme signature module |
| `Chain_id`, `Block_hash`, `Operation_hash`, `Protocol_hash`, `Context_hash` | Typed hashes |
| `Timelock` | Time-lock puzzles for fairness (V7+) |

### Error Handling & Concurrency

| Module | Description |
|--------|-------------|
| `Error_monad` | Extensible `error` type with traces |
| `Lwt` | Lightweight cooperative threads |
| `Result_syntax`, `Lwt_syntax`, `Lwt_result_syntax` | Monadic binding operators |

### Encoding & RPC

| Module | Description |
|--------|-------------|
| `Data_encoding` | Bidirectional binary/JSON codec |
| `Micheline` | Michelson source AST representation |
| `RPC_service`, `RPC_directory`, `RPC_path`, `RPC_context` | Type-safe REST API definitions |

### Context (Storage)

| Module | Description |
|--------|-------------|
| `Context` | Tree-structured key-value store |
| `Context.VIEW` | Immutable view interface |
| `Context.TREE` | Merkle tree operations (mem, find, add, remove, list, fold) |
| `Context.Cache` | Block-level caching mechanism |

### Math

| Module | Description |
|--------|-------------|
| `Z` | Arbitrary precision integers (Zarith) |
| `Q` | Arbitrary precision rationals (V14+) |
| `Bounded` | Bounded integer types with compile-time constraints (V5+) |

### Layer 2

| Module | Description |
|--------|-------------|
| `Dal` | Data Availability Layer (KZG commitments, shards) |
| `Smart_rollup` | Smart rollup primitives (Wasm 2.0.0 PVM, RISC-V) |
| `Skip_list` | Skip list data structure for rollup proofs |
| `PLONK` | Zero-knowledge proof verification (V7+) |

## What Is Explicitly Forbidden

Protocol code **cannot**:

- Perform file I/O or system calls
- Use polymorphic comparison (`<`, `>`, `=` on arbitrary types) — must use `Compare.*`
- Use floating-point arithmetic
- Access `Sys`, `Unix`, `Filename`, or any system module
- Use `Obj.magic` or other unsafe coercions
- Call `exit` or manipulate the runtime
- Use `Stdlib` directly (a restricted `Pervasives` is provided)

## How Protocols Are Compiled

The protocol compiler (`src/lib_protocol_compiler/compiler.ml`) performs:

1. Reads `TEZOS_PROTOCOL` manifest to get environment version and module list
2. Loads pre-embedded `.cmi` files for Environment V17 (restricts visible modules)
3. Compiles protocol modules in linking order with `-nostdlib -nopervasives`
4. Packs all modules into a single functor parameterized by the environment
5. Generates `register.ml` to register the protocol in the node's protocol table
6. Outputs native code (`.cmx`) or shared library (`.cmxs`) for dynamic loading

## Key Constraint: Module Ordering

The `modules` list in `TEZOS_PROTOCOL` defines **strict linking order**. A module can only depend on modules listed before it. This is enforced at compile time.

The ordering follows the abstraction tower: repr modules first, then storage infrastructure, then storage modules, then Alpha_context, then script system, then validation/application, then Main.

## Environment Upgrade Process

When a new protocol needs new APIs:

1. Copy `sigs/v16/` to `sigs/v17/`, add new signature files
2. Create `environment_V17.ml[i]` from V16, wire in new modules
3. Add compatibility wrappers in `structs/v17_*.ml` if external libraries changed
4. Update `TEZOS_PROTOCOL` to `"expected_env_version": 17`
5. New environment only available after a release cycle

## See Also

- [Architecture](architecture.md) — How protocol layers use the environment
- [Glossary](glossary.md) — Terms like "context", "shell", "protocol"
