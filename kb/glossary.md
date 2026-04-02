---
title: "Proto Alpha Glossary"
last-updated: 2026-04-01
status: draft
---

# Proto Alpha Glossary

Domain-specific terms used throughout `src/proto_alpha/lib_protocol/`.

## Core Concepts

**Context** (`Alpha_context.t`): Immutable snapshot of the entire ledger state at a given block height. Wraps the Merkle tree key-value store provided by the environment.

**Shell**: The node software outside the protocol — networking, storage, RPC server. The protocol communicates with the shell through the `Updater.PROTOCOL` interface.

**Protocol**: The economic rules (consensus, fees, gas, smart contracts). Deterministic: same input always produces same output regardless of node implementation.

**Raw_context**: The low-level context wrapper (`raw_context.ml`). Only used below the Alpha_context abstraction barrier.

## Consensus

**Tenderbake**: Tezos consensus algorithm (deterministic variant of Tendermint BFT). Produces blocks in **rounds** with increasing time durations.

**Round** (`Round_repr.t`): An attempt to produce a block at a given level. Round 0 is the fastest; higher rounds have longer minimum durations. Duration follows arithmetic sequence: `d(r) = first_round_duration + r * delay_increment`.

**Level** (`Level_repr.t`): Block height in the chain. Contains both the raw level number and cycle-relative position.

**Cycle** (`Cycle_repr.t`): A fixed number of blocks (e.g., 24,576 on mainnet). Used for snapshotting rights, distributing rewards, and staking operations.

**Slot** (`Slot_repr.t`): A consensus slot assigned to a delegate for a given level. Delegates can have multiple slots proportional to their stake.

**Attestation**: A vote by a delegate confirming they saw a block at a given level and round. Required for block finality. (Formerly called "endorsement".)

**Preattestation**: A preliminary vote in Tenderbake's two-phase commit. A block with 2/3+ preattestations becomes "locked."

**Fitness** (`Fitness_repr.t`): A lexicographically-comparable value `{level, locked_round, predecessor_round, round}` used for chain selection. Higher fitness = preferred chain.

**Locked round**: When a block receives 2/3+ preattestations, that round becomes "locked" — no other block at that level can be accepted. Key to Tenderbake finality.

## Economic

**Tez** (`Tez_repr.t`): The native token, stored as `int64` in **mutez** (micro-tez, 10^-6 tez). 1 tez = 1,000,000 mutez.

**Delegate**: An account (implicit contract) that participates in consensus — baking blocks and attesting. Must be registered and have sufficient stake.

**Baker**: A delegate that is actively producing blocks. In code, "baker" and "delegate" are often used interchangeably.

**Staking**: Locking tez as frozen deposits to participate in consensus. Higher stake = more slots = more rights.

**Delegation**: An account entrusting its balance to a delegate for consensus participation, without transferring ownership.

**CLST (Custom Ledger Staking Token)**: Wrapped staking mechanism where stakers receive pseudo-tokens representing their share of a delegate's frozen deposits.

**Adaptive Issuance**: Dynamic reward mechanism where the yearly issuance rate adjusts based on the total stake ratio (staked/total supply). Formula: `f = (1/1600) * (1/x)^2`.

**Frozen deposits**: Tez locked by a delegate as collateral for consensus participation. Can be slashed for misbehavior.

**Slashing**: Penalty applied to a delegate's frozen deposits for misbehavior (double baking, double attesting).

## Operations

**Manager operation**: An operation signed by an implicit account (transfer, origination, delegation, reveal, etc.). Can be batched in a single operation group.

**Consensus operation**: Attestation or preattestation. Handled separately from manager operations.

**Validation pass**: Operations are grouped into passes processed in order: consensus (0), votes (1), anonymous (2), manager (3).

**Gas** (`Gas_limit_repr.t`): Computational resource limit for operations. Measured in abstract "gas units" with 1000x internal scaling for fractional costs.

## Smart Contracts

**Michelson**: Stack-based smart contract language native to Tezos. Strongly typed, designed for formal verification.

**Micheline**: The generic tree representation of Michelson expressions. Type `Michelson_v1_primitives.prim Micheline.canonical`.

**Origination**: Deploying a new smart contract to the chain. Creates a `KT1`-prefixed address.

**Big map**: Lazily-deserialized map stored in the context. Only accessed entries are loaded, enabling maps with millions of entries.

**Ticket**: A native token type created and managed by smart contracts. Has a ticketer address, content type, and amount.

## Layer 2

**Smart Rollup (SC Rollup)**: Layer 2 scaling solution. Executes computation off-chain with on-chain fraud proofs. Supports WASM and RISC-V PVMs.

**PVM (Proof-generating Virtual Machine)**: The execution engine for a smart rollup. Currently: WASM 2.0.0 or RISC-V.

**Refutation game**: Dispute resolution for smart rollups. Two parties bisect a computation to find the first disagreement, then produce a proof for that single step.

**DAL (Data Availability Layer)**: System for publishing large data blobs off-chain while proving their availability on-chain via KZG commitments and shard attestations.

**Commitment**: A cryptographic claim about a rollup's state at a given inbox level. Can be disputed via refutation games.

## Storage

**Storage functors**: Generic OCaml functors (`storage_functors.ml`) that build typed storage accessors from path names, key types, and value encodings.

**Context tree**: The Merkle tree structure backing all protocol state. Keys are string paths; values are bytes.

## Governance

**Amendment**: Protocol upgrade through on-chain voting. Goes through: Proposal → Exploration → Cooldown → Promotion → Adoption.

**Per-block votes**: Baker votes included in block headers for feature activation (e.g., liquidity baking toggle).

**Voting period**: A fixed-length period (cycles) during which delegates vote on protocol amendments.

## See Also

- [Architecture](architecture.md) — How these concepts relate in the codebase
- [Tenderbake](consensus/tenderbake.md) — Detailed consensus mechanics
- [Staking](economic/staking.md) — Staking and delegation details
