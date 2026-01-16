# Transaction Queue

The transaction queue manages incoming transactions before they are included in
blocks.

## Validation Stages

Transactions undergo two validation stages before inclusion:

### Prevalidation (Stateless)

When a transaction arrives, the node performs stateless checks:

- Valid RLP encoding
- Valid signature
- Gas limit within acceptable bounds
- Basic well-formedness

Transactions that fail prevalidation are rejected immediately with an error
returned to the submitter.

### State Validation

Before a transaction is included in a block, it is validated against the
current chain state:

- Correct nonce (matches sender's account nonce)
- Sufficient balance to cover gas costs
- Gas price meets current network minimum

Transactions that pass prevalidation but fail state validation are **dropped**.
In the context of [instant confirmation](instant_confirmation.md), this
triggers a `Dropped_transaction` notification to observers.

<!-- TODO: Document queue structure, ordering, eviction policies -->
