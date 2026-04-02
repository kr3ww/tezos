---
title: "Storage System"
last-updated: 2026-04-01
status: draft
---

# Storage System

The protocol stores all ledger state in a **Merkle tree** (key-value store) provided by the protocol environment. The storage system uses OCaml **functors** to build typed, safe accessors over this tree.

## Architecture

```
Environment provides:
  Context.t — tree-structured key-value store (string keys → bytes values)

Protocol wraps:
  Raw_context.t — Context.t + protocol metadata (level, gas counter, etc.)
    │
    ▼ Storage_functors (generic typed accessors)
  Storage module — instantiated storage tree
    │
    ▼ *_storage.ml modules (domain invariants)
  Alpha_context.t — type-safe public interface
```

## Raw Context

**Key file**: `raw_context.ml` (~2500 lines)

`Raw_context.t` wraps the environment's `Context.t` with protocol-specific state:

- Current level, cycle, timestamp
- Gas counter (remaining gas for current operation)
- Back-patching information (for lazy context updates)
- Constants cache

Key operations:
```ocaml
(* Read a value from the context tree *)
val find : t -> string list -> bytes option Lwt.t

(* Write a value to the context tree *)
val add : t -> string list -> bytes -> t Lwt.t

(* Delete a key *)
val remove : t -> string list -> t Lwt.t

(* Check key existence *)
val mem : t -> string list -> bool Lwt.t
```

All mutations return a **new** context (functional/immutable updates).

## Storage Functors

**Key file**: `storage_functors.ml`

Functors build typed storage accessors from:
- **Context** (`C : Raw_context.T`) — where to read/write
- **Name** (`N : NAME`) — key path prefix
- **Value** (`V : VALUE`) — encoding for stored values
- **Index** (`I : INDEX`) — key type for indexed collections

### Core Functors

| Functor | Purpose | Example Use |
|---------|---------|-------------|
| `Make_subcontext(R)(C)(N)` | Create namespaced sub-tree | `storage/contracts/` prefix |
| `Make_single_data_storage(R)(C)(N)(V)` | Single value at a fixed path | Current cycle, block round |
| `Make_data_set_storage(C)(I)` | Set of keys (presence = membership) | Active delegates set |
| `Make_indexed_data_storage(C)(I)(V)` | Map from index to value | Contract balances |
| `Make_carbonated_data_set_storage(C)(I)` | Gas-metered set | Ticket balances |
| `Pair(I1)(I2)` | Composite index from two indices | (contract, entrypoint) |

### Registered vs Ghost

Two registration modes:
- **Registered** (`Registered`): Shows in storage description (visible via RPCs)
- **Ghost** (`Ghost`): Hidden from introspection (internal bookkeeping)

### Operations

Each functor provides standard operations:

```ocaml
(* Read operations *)
val mem : context -> key -> bool Lwt.t
val find : context -> key -> value option tzresult Lwt.t
val get : context -> key -> value tzresult Lwt.t  (* fails if missing *)

(* Write operations *)
val add : context -> key -> value -> context Lwt.t  (* silent overwrite *)
val init : context -> key -> value -> context tzresult Lwt.t  (* fails if exists *)
val update : context -> key -> value -> context tzresult Lwt.t  (* fails if missing *)

(* Delete operations *)
val remove : context -> key -> context Lwt.t  (* silent *)
val remove_existing : context -> key -> context tzresult Lwt.t  (* fails if missing *)

(* Enumeration *)
val fold : context -> order -> init:'a -> f:(key -> value -> 'a -> 'a Lwt.t) -> 'a Lwt.t
val list : context -> (key * value) list Lwt.t
```

### Carbonated Variants

"Carbonated" functors charge gas for storage operations:

```ocaml
val find : context -> key -> (context * value option) tzresult Lwt.t
(*         ^^^^^^^^ context returned with gas deducted *)
```

This ensures all storage access is metered — critical for preventing DoS.

## Storage Module

**Key file**: `storage.ml` (~2650 lines)

This is the **instantiated storage tree** — a massive composition of functors defining the entire on-chain data schema. Example structure:

```ocaml
module Contract = struct
  module Balance = Make_indexed_data_storage(Contract_index)(Tez_repr)
  module Counter = Make_indexed_data_storage(Contract_index)(Counter_repr)
  module Manager = Make_indexed_data_storage(Contract_index)(Manager_key)
  module Code = Make_indexed_data_storage(Contract_index)(Script_repr)
  module Storage = Make_indexed_data_storage(Contract_index)(Script_repr)
  ...
end

module Delegate = struct
  module Registered = Make_data_set_storage(Delegate_index)
  ...
end
```

The actual paths in the Merkle tree look like:
```
/contracts/<contract_hash>/balance → bytes (Tez encoding)
/contracts/<contract_hash>/code → bytes (Script encoding)
/delegates/<delegate_hash>/registered → empty bytes (set membership)
```

## Storage Description

**Key file**: `storage_description.ml`

Builds a metadata tree describing the storage schema. Used to:
- Auto-generate RPC paths for storage introspection
- Document the storage layout
- Navigate the tree programmatically

Types:
```ocaml
type 'key description =
  | Empty
  | Value of { encoding; ... }
  | NamedDir of (string * sub_description) list
  | IndexedDir of { arg : 'key RPC_arg.t; ... }
```

## Domain Storage Modules (*_storage.ml)

These modules build on `Storage` to enforce domain invariants. They never expose raw context operations — instead providing business-logic-aware functions.

Example from `contract_storage.ml`:
```ocaml
(* Creates a contract, initializing all required storage keys atomically *)
val raw_originate :
  context -> contract_hash -> script:Script.t -> delegate:public_key_hash option ->
  context tzresult Lwt.t
```

Key domain storage modules:
- `contract_storage.ml` — Contract lifecycle (originate, get balance, update storage)
- `delegate_storage.ml` — Delegate registration, activation, deactivation
- `vote_storage.ml` — Governance vote tallying
- `ticket_storage.ml` — Ticket balance tracking
- `stake_storage.ml` — Staking mechanics
- `dal_*_storage.ml` — DAL state management
- `sc_rollup_*_storage.ml` — Smart rollup state

## Context Size Tracking

The protocol tracks storage size changes for fee calculation:
- Every `add` records bytes written
- Every `remove` records bytes freed
- Net storage change is charged to the operation's `storage_limit`

## See Also

- [Architecture](../architecture.md) — Where storage fits in the abstraction tower
- [Environment](../environment.md) — The Context.t provided by the environment
- [Gas System](../economic/gas.md) — How storage operations consume gas
