---
title: "Operation Types"
last-updated: 2026-04-01
status: draft
---

# Operation Types

All blockchain operations in the protocol are defined in `operation_repr.ml` using a phantom-typed system that enables compile-time safety for operation routing.

## Operation Structure

```ocaml
type 'kind operation = {
  shell : Operation.shell_header;        (* branch hash *)
  protocol_data : 'kind protocol_data;
}

type 'kind protocol_data = {
  contents : 'kind contents_list;
  signature : Signature.t option;
}

type 'kind contents_list =
  | Single : 'kind contents -> 'kind contents_list
  | Cons :
      'kind Kind.manager contents * 'rest Kind.manager contents_list
      -> ('kind * 'rest) Kind.manager contents_list
```

**Key design**: `contents_list` is a type-level list — `Single` for one operation, `Cons` for batched manager operations. Only manager operations can be batched.

## Phantom Types (Kind Module)

The `Kind` module defines phantom types for compile-time operation routing:

```ocaml
module Kind = struct
  type preattestation = ..
  type attestation = ..
  type dal_attestation = ..
  type manager = ..
  (* etc. *)
end
```

These types carry no runtime data — they exist purely to make the type system track which kind of operation is being processed, preventing handler mismatches.

## Operation Categories

### Pass 0: Consensus Operations

| Kind | Description | Key Fields |
|------|-------------|------------|
| `Preattestation` | First phase of Tenderbake commit | slot, level, round, block_payload_hash |
| `Attestation` | Second phase confirmation | slot, level, round, block_payload_hash + dal_content |
| `Attestation_aggregate` | Compressed multiple attestations | level, round, block_payload_hash, attestation_bits |
| `Preattestation_aggregate` | Compressed multiple preattestations | level, round, block_payload_hash, preattestation_bits |

**Consensus content**:
```ocaml
type consensus_content = {
  slot : Slot.t;
  level : Raw_level.t;
  round : Round.t;
  block_payload_hash : Block_payload_hash.t;
}
```

Aggregate variants omit the `slot` field and instead use a bitfield to represent which slots participated.

### Pass 1: Voting Operations

| Kind | Description |
|------|-------------|
| `Proposals` | Propose protocol amendments |
| `Ballot` | Vote on a proposal (Yay/Nay/Pass) |

### Pass 2: Anonymous Operations

| Kind | Description |
|------|-------------|
| `Seed_nonce_revelation` | Reveal a previously committed nonce |
| `Double_preattestation_evidence` | Prove double preattesting |
| `Double_attestation_evidence` | Prove double attesting |
| `Double_baking_evidence` | Prove double baking |
| `Activate_account` | Activate a genesis commitment |
| `Dal_entrapment_evidence` | Prove DAL misbehavior |

### Pass 3: Manager Operations

All manager operations share a common wrapper:

```ocaml
type 'kind manager_operation_content =
  | Reveal : Signature.Public_key.t -> Kind.reveal manager_operation_content
  | Transaction : { amount; destination; entrypoint; parameters } -> Kind.transaction ...
  | Origination : { delegate; script; credit } -> Kind.origination ...
  | Delegation : public_key_hash option -> Kind.delegation ...
  | Set_deposits_limit : Tez.t option -> ...
  | Increase_paid_storage : { amount_in_bytes; destination } -> ...
  | Update_consensus_key : { pk; kind } -> ...
  | Drain_delegate : { delegate; destination } -> ...
  | Sc_rollup_* : ... -> ...    (* smart rollup operations *)
  | Dal_publish_commitment : ... -> ...
  | Zk_rollup_* : ... -> ...   (* ZK rollup operations *)
```

Manager operations include:
```ocaml
type 'kind manager_operation = {
  source : Signature.Public_key_hash.t;
  fee : Tez.t;
  counter : Manager_counter.t;
  operation : 'kind manager_operation_content;
  gas_limit : Gas.Arith.integral;
  storage_limit : Z.t;
}
```

**Key fields**:
- `source`: The account paying fees and signing
- `fee`: Paid to the baker (deducted first, before execution)
- `counter`: Replay protection (must be exactly source's current counter + 1)
- `gas_limit`: Maximum gas this operation can consume
- `storage_limit`: Maximum additional storage bytes

## Manager Key Management

**Key file**: `manager_repr.ml`

Manager keys have versioned storage for migration compatibility:

```ocaml
type manager_key_storage_type =
  | Hash              (* only key hash stored, key not yet revealed *)
  | Public_key_before_S  (* pre-migration tz4 keys *)
  | Public_key_after_S   (* post-migration revealed keys *)
```

A **Reveal** operation is required before a manager account can sign other operations (it publishes the public key on-chain).

## Operation Encoding

Operations use `Data_encoding` with union types for each variant. The encoding is deterministic and backward-compatible — critical because operation hashes depend on the encoding.

## See Also

- [Validate & Apply](apply-validate.md) — How operations are processed
- [Tenderbake](../consensus/tenderbake.md) — Consensus operation semantics
- [Glossary](../glossary.md) — Terms like "manager operation", "validation pass"
