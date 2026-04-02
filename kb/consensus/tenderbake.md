---
title: "Tenderbake Consensus"
last-updated: 2026-04-01
status: draft
---

# Tenderbake Consensus

Tenderbake is a deterministic BFT consensus algorithm (variant of Tendermint adapted for Tezos). It produces blocks through a round-based process with two-phase commit for finality.

## Core Concepts

### Levels and Rounds

A **level** is a block height. At each level, the protocol attempts to produce exactly one block through successive **rounds** (0, 1, 2, ...).

- Round 0 is attempted first and is fastest
- If round 0 fails (baker offline, insufficient attestations), round 1 is tried, etc.
- Higher rounds have longer minimum durations

**Round duration** follows an arithmetic sequence:

```
duration(round) = first_round_duration + round * delay_increment_per_round
```

Configured via `Round_repr.Durations.t`:
```ocaml
type t = {
  first_round_duration : Period_repr.t;
  delay_increment_per_round : Period_repr.t;
}
```

**Key files**: `round_repr.ml` (round arithmetic), `level_repr.ml` (level with cycle context)

### Cycles and Eras

Blocks are grouped into **cycles** (e.g., 24,576 blocks on mainnet). Cycles are used for:
- Snapshotting baking rights
- Distributing rewards
- Staking operations (freeze/unfreeze periods)

The protocol supports **cycle eras** — the number of blocks per cycle can change between protocol upgrades. `Level_repr.t` tracks this:

```ocaml
type t = {
  level : Raw_level_repr.t;       (* absolute block height *)
  level_position : int32;          (* position since start of current era *)
  cycle : Cycle_repr.t;            (* current cycle number *)
  cycle_position : int32;          (* position within cycle *)
  expected_commitment : bool;      (* should this block contain a seed nonce *)
}
```

### Fitness (Chain Selection)

**Fitness** determines which chain fork to prefer. It's encoded as a lexicographically-comparable byte string:

```ocaml
type t = {
  level : Raw_level_repr.t;
  locked_round : Round_repr.t option;
  predecessor_round : Round_repr.t;
  round : Round_repr.t;
}
```

**Selection rules** (in priority order):
1. Higher level wins
2. Locked block wins over unlocked (has `locked_round = Some _`)
3. Lower predecessor round wins (means predecessor was produced faster)
4. Lower round wins

**Non-obvious encoding trick**: `predecessor_round` is encoded as its negation (`max_int32 - round`) so that lower predecessor rounds sort higher in lexicographic comparison.

**Key file**: `fitness_repr.ml`

### Two-Phase Commit (Preattestations + Attestations)

Block production follows a two-phase protocol:

1. **Baker proposes** a block at a given round
2. **Delegates preattest** — if 2/3+ attesting power preattests, the block becomes **locked** at that round
3. **Baker finalizes** the block including preattestations
4. **Delegates attest** — confirms the block for inclusion in the chain

**Locked round** is critical: once a block is locked at round R, no other block at the same level can be accepted. This prevents equivocation and ensures finality.

### Block Header

```ocaml
(* block_header_repr.ml *)
type contents = {
  payload_hash : Block_payload_hash.t;
  payload_round : Round.t;
  seed_nonce_hash : Nonce_hash.t option;
  proof_of_work_nonce : bytes;    (* 8 bytes *)
  per_block_votes : Per_block_votes_repr.per_block_votes;
}
```

- `payload_hash`: Hash of operations in the block
- `payload_round`: Round at which the payload was created (may differ from block round if reused)
- `seed_nonce_hash`: Required every `nonce_revelation_threshold` blocks
- `proof_of_work_nonce`: Small PoW stamp (spam prevention, not security)
- `per_block_votes`: Baker's votes on per-block features (e.g., liquidity baking)

### Consensus Keys

Delegates use **consensus keys** for signing blocks and attestations, separate from their main account key:

```ocaml
(* delegate_consensus_key.ml *)
type pk = {
  delegate : Signature.Public_key_hash.t;
  consensus_pk : Signature.Public_key.t;
  consensus_pkh : Signature.Public_key_hash.t;
  companion_pk : Bls.Public_key.t option;    (* optional BLS key *)
  companion_pkh : Bls.Public_key_hash.t option;
}
```

**Restrictions**:
- tz4 (BLS) and tz5 (ML-DSA-44) keys **cannot** be consensus keys
- Companion key is optional and must be BLS
- Consensus keys can be updated (takes effect after a delay)

## Validation Passes

Operations are processed in 4 validation passes:

| Pass | Operations | Notes |
|------|-----------|-------|
| 0 | Consensus (attestations, preattestations) | Must match expected level/round |
| 1 | Votes (proposals, ballots) | Governance operations |
| 2 | Anonymous (seed nonce revelations, double-baking evidence) | No signature required |
| 3 | Manager (transfers, originations, delegations, etc.) | Signed, gas-metered |

**Key files**: `validate.ml` (validation logic), `apply.ml` (state application)

## Delegate Selection

Baking and attesting rights are assigned per-level using a **weighted random sampling** algorithm:

1. At the start of each cycle, a snapshot of delegate stakes is taken
2. Using the random seed (derived from nonce revelations), delegates are sampled proportionally to their stake
3. Each level gets an ordered list of bakers (one per round) and a set of attestation slots

**Key files**: `delegate_sampler.ml`, `swrr_sampler.ml` (Sorted Weighted Round-Robin)

## See Also

- [Architecture](../architecture.md) — Where consensus fits in the layer stack
- [Staking](../economic/staking.md) — How stake determines consensus rights
- [Operation Types](../operations/operation-types.md) — Consensus operation details
- [Glossary](../glossary.md) — Terms like "round", "level", "cycle"
