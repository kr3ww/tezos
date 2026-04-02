---
title: "Smart Rollups"
last-updated: 2026-04-01
status: draft
---

# Smart Rollups

Smart Rollups (SC Rollups) are Tezos's Layer 2 scaling solution. They execute computation off-chain while using the Layer 1 chain for data availability and dispute resolution via fraud proofs.

## Overview

A smart rollup is:
- **Originated** on Layer 1 with a chosen PVM (virtual machine) kind
- **Receives messages** via an on-chain inbox
- **Produces state commitments** that are posted on-chain
- **Disputed** via refutation games if commitments disagree

The key insight: execution is optimistic — all computation happens off-chain, and the protocol only verifies if there's a dispute.

## Key Types

### Address

```ocaml
(* sc_rollup_repr.ml *)
module Address = Smart_rollup.Address  (* sr1... prefixed *)
```

Rollup addresses are `sr1`-prefixed Base58 hashes, similar to `KT1` for contracts.

### PVM (Proof-generating Virtual Machine)

**Key file**: `sc_rollup_PVM_sig.ml`

```ocaml
module type S = sig
  val name : string
  type state
  val initial_state : state
  val install_boot_sector : state -> string -> state Lwt.t
  val eval : state -> state Lwt.t          (* one computation step *)
  val verify_proof : proof -> ... -> bool  (* verify a single step *)
end
```

Available PVM kinds:
- **WASM 2.0.0** (`sc_rollup_wasm.ml`) — WebAssembly VM, general-purpose
- **RISC-V** (`sc_rollup_riscv.ml`) — RISC-V instruction set
- **Arith** (`sc_rollup_arith.ml`) — Simple arithmetic VM (testing only)

### Inbox

**Key file**: `sc_rollup_inbox_repr.ml`

The inbox is a Merkle-ized queue of messages sent to the rollup:

```ocaml
type message =
  | Internal of internal_message  (* protocol-generated *)
  | External of string            (* user-submitted *)
```

Messages include:
- **External**: Arbitrary bytes sent by users via `Sc_rollup_add_messages`
- **Internal**: Protocol events (transfers to rollup, start/end of level markers)

The inbox uses **merkelized payload hashes** for efficient proof generation.

### Commitments

**Key file**: `sc_rollup_commitment_repr.ml`

A commitment claims the rollup's state at a given inbox level:

```ocaml
type t = {
  compressed_state : State_hash.t;   (* hash of rollup state *)
  inbox_level : Raw_level.t;         (* which inbox level *)
  predecessor : Hash.t;              (* previous commitment *)
  number_of_ticks : int64;           (* computation steps since predecessor *)
}
```

Operators stake tez on commitments. If no one disputes within the challenge period, the commitment is **cemented** (finalized).

### Refutation Games

**Key file**: `sc_rollup_game_repr.ml`

When two operators disagree on a commitment, they play a **refutation game**:

1. **Dissection**: Both parties binary-search the computation to find the first tick where they disagree
2. **Proof**: The challenger produces a proof for that single tick
3. **Resolution**: The protocol verifies the proof and slashes the loser

```ocaml
type dissection_chunk = {
  state_hash : State_hash.t option;
  tick : Sc_rollup_tick_repr.t;
}
```

The game is interactive — players take turns narrowing the disagreement.

### Outbox

**Key file**: `sc_rollup_outbox_message_repr.ml`

Rollups can produce **outbox messages** — operations to execute on Layer 1:
- Transfer tez from rollup to L1 accounts
- Execute smart contract calls
- Requires proof that the outbox message was produced by the rollup

## Protocol Operations

| Operation | Description |
|-----------|-------------|
| `Sc_rollup_originate` | Deploy a new rollup with chosen PVM kind |
| `Sc_rollup_add_messages` | Send messages to a rollup's inbox |
| `Sc_rollup_publish` | Publish a commitment |
| `Sc_rollup_cement` | Cement an undisputed commitment |
| `Sc_rollup_refute` | Make a move in a refutation game |
| `Sc_rollup_timeout` | Claim timeout against inactive game player |
| `Sc_rollup_execute_outbox_message` | Execute a proven outbox message on L1 |
| `Sc_rollup_recover_bond` | Recover staked bond after commitment is cemented |

## Storage

Rollup state is managed across several storage modules:

- `sc_rollup_storage.ml` — Core rollup data (PVM kind, parameters)
- `sc_rollup_commitment_storage.ml` — Commitment management
- `sc_rollup_stake_storage.ml` — Staker bonds
- `sc_rollup_inbox_storage.ml` — Inbox state
- `sc_rollup_outbox_storage.ml` — Outbox messages
- `sc_rollup_refutation_storage.ml` — Active refutation games
- `sc_rollup_whitelist_storage.ml` — Optional operator whitelist

## Cost Model

**Key files**: `sc_rollup_costs.ml`, `sc_rollup_costs_generated.ml`

Rollup operations have specific gas costs for:
- Commitment publishing and verification
- Inbox message serialization
- Refutation game moves
- Proof verification

## See Also

- [Operation Types](../operations/operation-types.md) — Rollup manager operations
- [DAL](dal.md) — Data availability for rollup inputs
- [Glossary](../glossary.md) — Terms like "PVM", "commitment", "refutation game"
