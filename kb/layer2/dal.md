---
title: "Data Availability Layer (DAL)"
last-updated: 2026-04-01
status: draft
---

# Data Availability Layer (DAL)

The DAL enables publishing large data blobs off-chain while proving their availability on-chain. It uses KZG polynomial commitments and erasure coding to allow validators to verify data availability by checking only a fraction of the data.

## How It Works

1. **Publisher** computes a KZG commitment for a data slot and posts the commitment on-chain
2. **DAL nodes** distribute the data as erasure-coded shards to validators
3. **Validators** (delegates) attest that they received and verified their assigned shards
4. **Protocol** records attestations; a slot is "available" if enough attestations are collected

## Key Types

### Slot Parameters

```ocaml
(* dal_slot_repr.ml *)
module Parameters = struct
  type t = {
    redundancy_factor : int;  (* erasure coding redundancy *)
    page_size : int;          (* size of each page in bytes *)
    slot_size : int;          (* total slot size in bytes *)
    number_of_shards : int;   (* shards per slot *)
  }
end
```

### Slot Header

```ocaml
type Header.t = {
  id : {
    published_level : Raw_level.t;  (* block where commitment was posted *)
    index : Dal_slot_index_repr.t;  (* slot number 0..number_of_slots-1 *)
  };
  commitment : Dal.commitment;       (* KZG commitment to slot data *)
}
```

Each block can contain up to `number_of_slots` DAL slot commitments.

### Commitments and Proofs

- `Dal.commitment` — Opaque KZG polynomial commitment (from external cryptographic library)
- `Dal.commitment_proof` — Proof that a commitment is well-formed
- `Dal.shard_proof` — Proof that a specific shard matches the commitment

The actual cryptography (KZG, erasure coding) is in the external `Dal` module provided by the protocol environment.

### Attestations

**Key file**: `dal_attestation_repr.ml`

```ocaml
type t = Bitset.t  (* compact bit representation *)
```

Attestations are represented as **bitsets** — one bit per slot index:
- Bit set = "I attest this slot is available"
- Bit unset = "I did not verify this slot" or "slot unavailable"

Operations:
```ocaml
val is_attested : t -> Dal_slot_index_repr.t -> bool
val number_of_attested_slots : t -> int
```

### DAL Attestations in Blocks

Attestations are included in consensus attestation operations (not separate operations). Each attestation operation can carry a `dal_content`:

```ocaml
type dal_content = {
  attestations : Dal_attestations_repr.t;  (* bitset of attested slots *)
}
```

## Protocol Operations

| Operation | Description |
|-----------|-------------|
| `Dal_publish_commitment` | Publish a slot commitment on-chain |
| (via attestation) | Attest slot availability through consensus operations |
| `Dal_entrapment_evidence` | Report a delegate who attested unavailable data |

## Slot Lifecycle

1. **Published**: Commitment posted in a block at `published_level`
2. **Attested**: Delegates verify shards and include attestations in subsequent blocks
3. **Confirmed / Unconfirmed**: After the attestation lag period, a slot is either confirmed (enough attestations) or unconfirmed

The attestation lag is a protocol constant (`dal_attestation_lag`). Slots are confirmed when the number of attesting slots exceeds the threshold.

## Integration with Smart Rollups

DAL is primarily designed as a data input channel for smart rollups:
- Rollup kernels can import confirmed DAL pages
- This enables much higher data throughput than L1 inbox messages
- Only the commitment goes on-chain; actual data is distributed via DAL nodes

**Key file**: `sc_rollup_dal_parameters_repr.ml` — DAL parameters accessible to rollups

## Storage

- `dal_slot_storage.ml` — Slot commitment management
- `dal_attestations_storage.ml` — Attestation tracking and aggregation
- `dal_storage.ml` — Core DAL state

## Evidence / Entrapment

The `Dal_entrapment_evidence` operation allows reporting delegates who falsely attested unavailable data. This is a protocol-level accountability mechanism.

**Key file**: `dal_already_denounced_storage.ml` — Tracks previous entrapment denunciations

## Cost Model

**Key files**: `dal_costs.ml`, `dal_costs_generated.ml`

Gas costs for DAL operations include:
- Publishing commitments
- Verifying commitment proofs
- Processing attestations
- Recording attestation results

## See Also

- [Smart Rollups](smart-rollups.md) — Primary consumer of DAL data
- [Tenderbake](../consensus/tenderbake.md) — How DAL attestations are included in consensus
- [Operation Types](../operations/operation-types.md) — DAL operation definitions
