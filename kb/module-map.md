---
title: "Proto Alpha Module Map"
last-updated: 2026-04-01
status: draft
---

# Proto Alpha Module Map

Quick reference for all 307 modules in `src/proto_alpha/lib_protocol/`, grouped by function. Modules are listed in approximate linking order within each group. See `TEZOS_PROTOCOL` for the exact linking order.

## Infrastructure & Utilities

| Module | Purpose |
|--------|---------|
| `Misc` | General utilities |
| `Non_empty_string` | Non-empty string type |
| `Path_encoding` | Key path encoding for storage |
| `Storage_description` | Storage tree metadata for RPC introspection |
| `State_hash`, `Nonce_hash`, `Script_expr_hash` | Specialized Blake2B hash types |
| `Origination_nonce`, `Contract_hash` | Contract-related hashes |
| `Blinded_public_key_hash` | Blinded keys for commitments |
| `Block_payload_hash` | Block payload hashing |
| `Bounded_history_repr` | Fixed-size history ring buffer |
| `Context_binary_proof` | Binary tree proof type |
| `Ratio_repr` | Rational number representation |
| `Percentage` | Percentage type with bounds |
| `Saturation_repr` | Overflow-safe saturating arithmetic |
| `Fixed_point_repr` | Fixed-point decimal arithmetic |
| `Sampler`, `Swrr_sampler` | Weighted random sampling (for delegate selection) |
| `Indexable` | Indexable type for compact references |
| `Carbonated_map`, `Carbonated_map_costs*` | Gas-metered map operations |

## Core Type Representations (*_repr.ml)

| Module | Purpose |
|--------|---------|
| `Tez_repr` | Native token (int64 mutez) |
| `Slot_repr` | Consensus slot index |
| `Cycle_repr` | Cycle number |
| `Period_repr` | Time period duration |
| `Time_repr` | Timestamps |
| `Round_repr` | Consensus round with timing arithmetic |
| `Raw_level_repr` | Raw block level (int32) |
| `Level_repr` | Level with cycle context (cycle, position, era) |
| `Fitness_repr` | Chain fitness for selection |
| `Block_payload_repr` | Block payload data |
| `Block_header_repr` | Block header with PoW, votes, signatures |
| `Seed_repr` | Random seed for delegate selection |
| `Voting_period_repr` | Governance voting period |
| `Contract_repr` | Contract addresses (implicit + originated) |
| `Contract_kind_repr` | Implicit vs originated distinction |
| `Entrypoint_repr` | Smart contract entrypoints |
| `Manager_counter_repr` | Manager operation counters |
| `Bond_id_repr` | Bond identifiers for frozen deposits |
| `Vote_repr` | Governance vote (Yay/Nay/Pass) |
| `Votes_EMA_repr` | Exponential moving average for votes |
| `Per_block_votes_repr` | Baker per-block feature votes |
| `Destination_repr` | Operation destination types |
| `Operation_repr` | All operation types and encodings |
| `Manager_repr` | Manager key storage |
| `Commitment_repr` | Commitment data |
| `Parameters_repr` | Protocol parameters |

## Staking & Delegation Representations

| Module | Purpose |
|--------|---------|
| `Deposits_repr` | Frozen deposit amounts |
| `Attesting_power_repr` | Attestation power of a delegate |
| `Unstaked_frozen_deposits_repr` | Unstaking deposit tracking |
| `Staking_pseudotoken_repr` | CLST pseudo-token amounts |
| `Stake_repr` | Frozen + weighted delegated stake |
| `Full_staking_balance_repr` | Complete staking balance |
| `Unstaked_frozen_staker_repr` | Unstaked staker identity |
| `Frozen_staker_repr` | Frozen deposit staker identity |
| `Staking_parameters_repr` | Staking ratio limits |
| `Clst_delegates_parameters_repr` | CLST delegate configuration |
| `Issuance_bonus_repr` | Issuance bonus fixed-point type |
| `Constants_parametric_repr` | Tunable protocol constants |
| `Constants_parametric_previous_repr` | Previous protocol's constants (for migration) |
| `Constants_repr` | All protocol constants |
| `Receipt_repr` | Balance update receipts |
| `Migration_repr` | Protocol migration data |
| `Misbehaviour_repr` | Delegate misbehavior types |
| `Denunciations_repr` | Denunciation evidence |

## Script / Michelson Representations

| Module | Purpose |
|--------|---------|
| `Michelson_v1_primitives` | Michelson AST node types (200+ variants) |
| `Script_repr` | Script type (code + storage as Micheline) |
| `Script_native_repr` | Native compiled script |
| `Script_repr_costs*` | Script encoding/decoding costs |
| `Script_int` | Arbitrary-precision Michelson integers |
| `Ticket_amount` | Ticket token amounts |
| `Ticket_hash_repr` | Ticket content hashing |
| `Sapling_repr` | Sapling privacy primitives |
| `Lazy_storage_kind` | Big map / sapling state kinds |

## Gas Cost Models

| Module | Purpose |
|--------|---------|
| `Gas_limit_repr` | Gas accounting, limits, fixed-point arithmetic |
| `Gas_monad` | Monadic gas consumption tracking |
| `Michelson_v1_gas_costs*` | Michelson instruction costs |
| `Storage_costs*` | Context read/write costs |
| `Global_constants_costs*` | Global constant expansion costs |
| `Sapling_storage_costs*` | Sapling operation costs |
| `Cache_repr_costs*` | Cache operation costs |
| `Skip_list_costs*` | Skip list operation costs |
| `Sc_rollup_costs*` | Smart rollup operation costs |
| `Dal_costs*` | DAL operation costs |
| `Ticket_costs*` | Ticket operation costs |
| `Operation_costs` | Operation validation costs |
| `Adaptive_issuance_costs` | Issuance computation costs |

## Storage Infrastructure

| Module | Purpose |
|--------|---------|
| `Raw_context_intf` | Raw context interface |
| `Raw_context` | Context wrapper (~2500 lines) |
| `Storage_sigs` | Storage module type signatures |
| `Storage_functors` | Generic storage accessors (functors) |
| `Storage` | Instantiated storage tree (~2650 lines) |

## Domain Storage Modules (*_storage.ml)

| Module | Purpose |
|--------|---------|
| `Constants_storage` | Protocol constants access |
| `Level_storage` | Level computations |
| `Cycle_storage` | Cycle management |
| `Nonce_storage` | Random nonce management |
| `Seed_storage` | Seed computation |
| `Contract_manager_storage` | Contract manager keys |
| `Contract_storage` | Contract balance and data |
| `Contract_delegate_storage` | Contract-delegate relationships |
| `Sapling_storage` | Sapling state |
| `Commitment_storage` | Activation commitments |
| `Voting_period_storage` | Voting period state |
| `Selected_distribution_storage` | Stake distribution snapshots |
| `Delegate_activation_storage` | Delegate activation tracking |
| `Stake_context` | Stake computation context |
| `Stake_storage` | Staking operations |
| `Clst_storage` | CLST wrapped staking |
| `Unstaked_frozen_deposits_storage` | Unstaking mechanics |
| `Pending_denunciations_storage` | Pending slashing evidence |
| `Unstake_requests_storage` | Unstake request queue |
| `Staking_pseudotokens_storage` | Pseudo-token accounting |
| `Token` | Balance management across all token kinds |
| `Fees_storage` | Fee distribution |
| `Adaptive_issuance_storage` | Issuance coefficient computation |
| `Delegate_staking_parameters` | Staking parameter management |
| `Delegate_storage` | Delegate registration and state |
| `Delegate_sampler` | Weighted delegate sampling |
| `Delegate_rewards` | Reward computation |
| `Delegate_consensus_key` | Consensus key management |
| `Vote_storage` | Governance vote tallying |
| `Ticket_storage` | Ticket balance tracking |
| `Liquidity_baking_storage`, `*_cpmm`, `*_lqt` | Built-in DEX |
| `Dal_storage`, `Dal_attestations_storage`, `Dal_slot_storage` | DAL state |
| `Sc_rollup_*_storage` (7 modules) | Smart rollup state |
| `Bootstrap_storage` | Genesis bootstrap accounts |
| `Init_storage` | Context initialization and migration |

## Alpha_context & Script System

| Module | Purpose |
|--------|---------|
| `Alpha_context` | **THE abstraction barrier** (~6000 line .mli) |
| `Script_typed_ir` | Typed Michelson intermediate representation |
| `Script_ir_translator` | Michelson type-checking (~6200 lines) |
| `Script_ir_unparser` | Typed IR back to Micheline |
| `Script_interpreter` | Michelson VM execution (~2000 lines) |
| `Script_big_map` | Big map operations |
| `Script_cache` | Script caching |
| `Script_comparable`, `Script_set`, `Script_map`, `Script_list` | Michelson collections |
| `Script_string`, `Script_bytes`, `Script_timestamp` | Michelson scalar types |
| `Script_tc_errors`, `Script_tc_context` | Type-checking context and errors |
| `Ticket_scanner`, `Ticket_accounting`, `Ticket_transfer` | Ticket lifecycle |

## Validation & Application (Top Layer)

| Module | Purpose |
|--------|---------|
| `Apply_operation_result`, `Apply_internal_results`, `Apply_results` | Result types |
| `Baking` | Block production helpers |
| `Validate_errors` | Validation error types |
| `Amendment` | Governance amendment logic (~10000 lines) |
| `Validate` | Operation validation (~4300 lines) |
| `Mempool_validation` | Mempool-specific validation |
| `Apply` | Operation application (~3600 lines) |
| `Dal_apply` | DAL operation application |
| `Zk_rollup_apply` | ZK rollup application |
| `Sc_rollup_operations`, `Sc_rollup_management_protocol` | Rollup operations |
| `Main` | Protocol entry point, implements `Updater.PROTOCOL` |

## See Also

- [Architecture](architecture.md) — How these layers relate
- [Storage System](storage/storage-system.md) — How storage functors work
