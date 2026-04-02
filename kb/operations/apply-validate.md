---
title: "Validate & Apply Pipeline"
last-updated: 2026-04-01
status: draft
---

# Validate & Apply Pipeline

The protocol processes blocks through a two-phase pipeline: **validation** (stateless legality checks) followed by **application** (stateful context updates).

## Pipeline Overview

```
Shell calls:                     Protocol implements:
─────────────────────────────────────────────────────
begin_application(header)     →  Initialize validation + application state
  │
  ├── validate_operation(op)  →  Check operation is legal (no context writes)
  │     (for each operation)
  │
  ├── apply_operation(op)     →  Execute operation, update context
  │     (for each operation)
  │
  └── finalize_block()        →  End-of-block processing, return new context
```

### Entry Point: main.ml

`main.ml` implements `Updater.PROTOCOL` with these key functions:

```ocaml
val begin_application :
  ... -> block_header -> application_state tzresult Lwt.t

val begin_partial_application :
  ... -> block_header -> validation_state tzresult Lwt.t

val begin_construction :
  ... -> validation_state tzresult Lwt.t

val validate_operation :
  ?check_signature:bool -> validation_state -> ... -> operation ->
  validation_state tzresult Lwt.t

val apply_operation :
  application_state -> ... -> operation ->
  (application_state * operation_receipt) tzresult Lwt.t

val finalize_block :
  application_state -> ... ->
  (validation_result * block_metadata) tzresult Lwt.t
```

Three modes of operation:
- **Full application** (`begin_application`): Validate + apply a received block
- **Partial application** (`begin_partial_application`): Quick validation only (for chain selection)
- **Construction** (`begin_construction`): Baker building a new block

## Validation Phase

**Key file**: `validate.ml` (~4300 lines)

Validation checks that operations are **legal** without modifying the context. It maintains a `validation_state` that tracks:

```ocaml
type validation_state = {
  info : info;           (* block-level info: level, round, fitness *)
  operation_state : operation_state;  (* per-pass accumulator *)
}
```

### What Validation Checks

**Consensus operations**:
- Correct level and round for the current block
- Slot assigned to the claimed delegate
- No duplicate attestations (tracked in `Consensus_conflict_map`)
- Valid signature

**Manager operations**:
- Source exists and has a revealed public key
- Counter matches expected next counter
- Gas limit within bounds
- Fee sufficient
- Valid signature

**Anonymous operations**:
- Double-baking evidence is valid (two different headers, same level+round)
- Nonce revelations reference the correct cycle

### Conflict Detection

Validation tracks seen operations to detect conflicts:

```ocaml
type consensus_state = {
  preattestations_seen : Operation_hash.t Consensus_conflict_map.t;
  attestations_seen : Operation_hash.t Consensus_conflict_map.t;
  attestations_aggregate_seen : Operation_hash.t option;
  preattestations_aggregate_seen : Operation_hash.t option;
}
```

Key indexed by `(Slot.t * Raw_level.t * Round.t)` — two consensus operations with the same key conflict.

## Application Phase

**Key file**: `apply.ml` (~3600 lines)

Application **executes** validated operations and updates the context.

### Manager Operation Application

For manager operations, application follows this pattern:

1. **Take fees**: Deduct fee from source balance → pay to baker
2. **Execute**: Run the operation (transfer, originate, delegate, etc.)
3. **Deduct gas**: Charge actual gas consumed
4. **Deduct storage**: Charge for new storage bytes allocated
5. **Produce receipt**: Return `operation_metadata` with balance updates and results

If execution fails (e.g., script raises an error), fees are still taken but effects are reverted. This is the **fee-guarantee** model.

### End-of-Block Processing (`finalize_block`)

After all operations are applied:

1. **Distribute rewards**: Baker rewards, attestation rewards
2. **Apply slashing**: Process any pending denunciations
3. **Update consensus state**: Prepare attestation/preattestation tracking for next block
4. **Cycle boundary processing** (if applicable):
   - Snapshot stake distribution
   - Compute random seed
   - Distribute cycle rewards
   - Process unstaking requests
   - Update adaptive issuance parameters
5. **Return**: Updated context + block metadata

## Apply Results

**Key files**: `apply_operation_result.ml`, `apply_internal_results.ml`, `apply_results.ml`

Every applied operation produces a typed result:

```ocaml
type 'kind operation_metadata = {
  contents : 'kind contents_result_list;
}
```

Results include:
- Balance updates (who gained/lost how much tez, and why)
- Gas consumed
- Storage size changes
- Originated contracts
- Internal operations triggered by scripts

## Mempool Validation

**Key file**: `mempool_validation.ml`

The mempool uses a relaxed validation mode:
- Accepts operations for multiple levels/rounds (not just the current block)
- Tracks conflicts to avoid propagating conflicting operations
- Does not require strict ordering

## See Also

- [Operation Types](operation-types.md) — What operations exist
- [Architecture](../architecture.md) — Where apply/validate sit in the layer stack
- [Gas System](../economic/gas.md) — How gas is consumed during application
