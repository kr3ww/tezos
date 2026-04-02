---
title: "Proto Alpha Knowledge Base — Index"
last-updated: 2026-04-01
status: draft
---

# Proto Alpha Knowledge Base

Comprehensive reference for AI agents working on `src/proto_alpha/lib_protocol/` — the development version of the Tezos economic protocol. This is a large OCaml codebase (~134K LOC, 307 modules) compiled against Protocol Environment V17.

## Foundational

- [Architecture](architecture.md) — Abstraction tower, module layering, how everything fits together
- [Protocol Environment](environment.md) — Environment V17: what's available, what's forbidden, how protocols are sandboxed
- [Glossary](glossary.md) — Domain terms: cycles, rounds, tez, delegates, attestations, etc.
- [Development Workflow](development-workflow.md) — Build, test, format, lint, contribute
- [Module Map](module-map.md) — Quick reference of all module categories with file counts and purposes

## Consensus

- [Tenderbake Consensus](consensus/tenderbake.md) — Rounds, levels, fitness, attestations, block validation, finality

## Economic Model

- [Staking & Delegation](economic/staking.md) — Frozen deposits, delegation, CLST, staking parameters
- [Adaptive Issuance](economic/adaptive-issuance.md) — Dynamic reward coefficients, issuance formulas, transition mechanics
- [Gas System](economic/gas.md) — Gas metering, cost models, saturation arithmetic, gas monad

## Operations

- [Operation Types](operations/operation-types.md) — All operation kinds, phantom types, encoding, manager operations
- [Validate & Apply Pipeline](operations/apply-validate.md) — Block validation, operation application, state transitions

## Smart Contracts

- [Michelson & Script System](michelson/script-system.md) — Micheline AST, typed IR, interpreter, type-checking

## Storage

- [Storage System](storage/storage-system.md) — Storage functors, raw context, context tree, storage description

## Layer 2

- [Smart Rollups](layer2/smart-rollups.md) — SC rollups, PVM (WASM/RISC-V), refutation games, commitments
- [Data Availability Layer](layer2/dal.md) — DAL slots, KZG commitments, shard attestations, bitsets
