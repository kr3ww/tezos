# Instant Confirmation

Instant confirmation (also referred to as "sub-block latency" in the codebase)
is a feature that allows users to receive transaction receipts _before_ a block
is fully assembled. Instead of waiting for the sequencer to finalize a block,
transactions are executed individually and receipts are streamed back
immediately.

**Terminology:** This feature is referred to as "sub-block latency" and "preconfirmation" in parts of the codebase and configuration. These terms are synonymous with "instant confirmation." This document uses "instant confirmation" throughout, though code examples and configuration keys retain their original naming.

**How it works (simplified):**
1. User submits a transaction to the sequencer
2. Sequencer validates the transaction against current state and broadcasts an `Included_transaction` notification
3. Observers execute the transaction immediately and return the receipt—without waiting for block finalization

## Motivation

<!-- TODO: Explain why sub-block latency matters -->
<!-- - UX improvement for DApps -->
<!-- - Faster feedback loop for users -->
<!-- - Comparison with standard block production latency -->

## Architecture Overview

Standard block production in Etherlink follows a batch model: transactions
accumulate, the sequencer assembles them into a blueprint, and the blueprint is
applied atomically. Users must wait for the entire block to be produced before
receiving their transaction receipt.

Instant confirmation introduces a two-phase execution model:

1. **Individual execution phase**: Transactions are executed one at a time as
   they arrive, and receipts are returned immediately.
2. **Block assembly phase**: When the block period ends, all previously executed
   transactions are assembled into a finalized block.

**Block timing:** The sequencer loop polls every 500ms to check whether to assemble a block. A block is produced when either (1) at least one transaction has been confirmed, or (2) the maximum block period has elapsed (6 seconds in production). Empty blocks are produced if no transactions arrive within the maximum period.

### Standard Block Production

```mermaid
flowchart TB
    subgraph Sequencer
        direction TB
        TX([Transactions]) -->|"(1) receive"| PW[Prevalidator]
        PW -->|"(2) validate & queue"| TXQ[Transaction Queue]
        SL[Sequencer Loop] -->|"(3) trigger"| BP[Block Producer]
        BP -->|"(4) pop"| TXQ
        BP -->|"(5) produce"| Blueprint([Blueprint])
        Blueprint -->|"(6) apply"| CTX[Context]
        CTX -->|"(7) broadcast"| Broadcast[Broadcast]
    end
```

Observers receive the blueprint and apply it to produce the same finalized
block. With this model, users must wait until step 7 completes before receiving
their transaction receipts.

### Instant Confirmation

```mermaid
flowchart TB
    subgraph Sequencer
        direction TB
        TX([Transactions]) -->|"(1) receive"| PW[Prevalidator]
        PW -->|"(2) prevalidate & queue"| TXQ[Transaction Queue]
        TXQ -->|"(3) forward transaction"| BP[Block Producer]
        BP -->|"(4) validate against state"| BP
        BP -->|"(5) stream inclusion"| Broadcast[Broadcast]
        SL[Sequencer Loop] -->|"(6) trigger"| BP
        BP -->|"(7) produce"| Blueprint([Blueprint])
        Blueprint -->|"(8) apply"| CTX[Context]
        CTX -->|"(9) broadcast"| Broadcast
    end
```

The key difference is steps 3-5: as transactions arrive, they are forwarded to
the block producer for confirmation. The block producer validates each
transaction against the current state, then immediately streams inclusion
notifications (preceded by `Next_block_info` for the first valid transaction).
Only later does the sequencer loop trigger blueprint production (step 6).

Transactions pass through two validation stages—prevalidation (stateless) and state validation—before confirmation. See [Transaction Queue](tx_queue.md#validation-stages) for details. Transactions that fail state validation are dropped, triggering a `Dropped_transaction` notification.

This approach enables observers to execute transactions incrementally: as each `Included_transaction` notification arrives, the observer calls `single_tx_execution` and returns the receipt immediately—without waiting for the block to finalize.

When the blueprint arrives, observers call `assemble_block` to finalize the block. Since transactions were already executed individually, this step only computes the final block header (state root, receipts root, etc.) without re-executing any transactions.

### Component Interactions

The feature involves coordination between the sequencer, observer, and kernel:

```mermaid
flowchart TB
    subgraph Sequencer ["Sequencer Node"]
        PW[Prevalidator]
        TXQ[Transaction Queue]
        SL[Sequencer Loop]
        BP[Block Producer]
        BC[Broadcast]
    end

    subgraph Observer ["Observer Node"]
        BF[Blueprints Follower]
        CB[Callbacks]
        CTX[EVM Context]
    end

    subgraph Kernel ["Kernel"]
        STE[single_tx_execution]
        AB[assemble_block]
        BIP[(BlockInProgress)]
        ST[(State)]
    end

    PW -->|prevalidate & queue| TXQ
    TXQ -->|preconfirm transaction| BP
    SL -->|trigger| BP
    BP -->|stream inclusion| BC
    BP -->|broadcast blueprint| BC
    BC -->|Next_block_info| BF
    BC -->|Included_transaction| BF
    BC -->|Dropped_transaction| BF
    BC -->|Blueprint| BF
    BC -->|Block_hash| BF

    BF -->|dispatch| CB
    CB -->|on_next_block_info| CTX
    CB -->|on_inclusion| CTX
    CB -->|on_new_blueprint| CTX

    CTX -->|execute_single_transaction| STE
    CTX -->|assemble_block| AB

    STE <--> BIP
    STE --> ST
    AB --> BIP
    AB --> ST
```

### Kernel State Machine

The kernel maintains a `BlockInProgress` structure that accumulates transaction
results between `single_tx_execution` calls:

```mermaid
stateDiagram-v2
    [*] --> Empty: Node starts

    Empty --> Accumulating: single_tx_execution(TX₁)

    Accumulating --> Accumulating: single_tx_execution(TX₂, TX₃, ...)

    Accumulating --> Finalized: assemble_block()

    Finalized --> Empty: Block promoted

    note right of Accumulating
        BlockInProgress contains:
        - Accumulated receipts
        - Transaction objects
        - Cumulative gas used
        - Logs bloom filter
    end note

    note right of Finalized
        Block is:
        - Finalized (roots computed)
        - Promoted to chain
        - BlockInProgress cleared
    end note
```

### Node-Kernel Data Flow

The EVM node communicates with the kernel through durable storage paths:

```mermaid
sequenceDiagram
    participant Node
    participant Storage
    participant Kernel

    Note over Node,Kernel: First transaction

    Node->>Storage: Write tx₁, timestamp, block_number
    Node->>Kernel: single_tx_execution
    Kernel->>Storage: Read input
    Kernel->>Storage: Create BlockInProgress
    Kernel->>Storage: Store receipt₁
    Kernel->>Storage: Store BlockInProgress
    Kernel-->>Node: Return
    Node->>Storage: Read receipt₁

    Note over Node,Kernel: Subsequent transactions

    Node->>Storage: Write tx₂, timestamp, block_number
    Node->>Kernel: single_tx_execution
    Kernel->>Storage: Read input
    Kernel->>Storage: Read BlockInProgress
    Kernel->>Storage: Store receipt₂
    Kernel->>Storage: Update BlockInProgress
    Kernel-->>Node: Return
    Node->>Storage: Read receipt₂

    Note over Node,Kernel: Block assembly

    Node->>Storage: Write timestamp, block_number
    Node->>Kernel: assemble_block
    Kernel->>Storage: Read BlockInProgress
    Kernel->>Storage: Store finalized block
    Kernel->>Storage: Clear BlockInProgress
    Kernel-->>Node: Return
    Node->>Storage: Read finalized block
```

## Kernel Entrypoints

The kernel exposes two WASM entrypoints specifically for instant confirmation. The node communicates with the kernel by writing inputs to durable storage paths before invoking each entrypoint, then reading results afterward. See [Node-Kernel Data Flow](#node-kernel-data-flow) above for the complete interaction pattern.

### `single_tx_execution`

Executes a single transaction in isolation, within the context of a future
block.

**Input path**: `/evm/world_state/single_tx/input_tx`

The input is an RLP-encoded structure containing:
- The transaction (RLP-encoded Ethereum transaction)
- The block timestamp
- The block number

**Behavior**:
- Creates or retrieves a `BlockInProgress` structure
- Executes the transaction using REVM
- Stores the receipt in `/evm/world_state/current_receipts`
- Persists the updated `BlockInProgress` for subsequent calls

### `assemble_block`

Finalizes a block from all transactions previously executed via
`single_tx_execution`.

**Input path**: `/evm/world_state/assemble_block/input`

The input is an RLP-encoded structure containing:
- The block timestamp
- The block number

**Behavior**:
- Retrieves the accumulated `BlockInProgress`
- Finalizes the block (computes state root, receipts root, etc.)
- Promotes the block to the chain
- Clears the `BlockInProgress` state

## Message Stream Protocol

When instant confirmation is enabled, the sequencer broadcasts additional
message types to observers through the blueprint stream.

### Message Types

| Message | Description |
|---------|-------------|
| `Next_block_info` | Announces the timestamp and block number for the upcoming block. Sent after the first transaction is validated against state by the block producer, before its inclusion is broadcast. |
| `Included_transaction` | A transaction was confirmed and will be included in the block (includes the transaction hash) |
| `Dropped_transaction` | A transaction failed state validation after being queued (includes hash and reason). The transaction is discarded; users must resubmit if appropriate. |
| `Block_hash` | The hash of the finalized block, sent after the blueprint. Observers verify their locally assembled block matches this hash. |

Common reasons for dropped transactions include:
- **Invalid nonce**: The transaction nonce doesn't match the sender's current account nonce
- **Insufficient balance**: The sender cannot cover the gas costs
- **Gas price too low**: The transaction's max fee is below the current network gas price

When a transaction is dropped, it is discarded from the queue. Users must correct the issue and resubmit if appropriate.

The `Next_block_info` message is not sent proactively at the start of each block
period. Instead, it is triggered after the first transaction is successfully
validated against state by the block producer, establishing the block context
(timestamp and number) before that transaction's inclusion is streamed. This
avoids broadcasting block information for transactions that will be dropped
during validation.

### Message Sequence

The following diagram illustrates the typical message flow. Note that the block
period begins when the first transaction is successfully validated against state
by the block producer — the sequencer sends `Next_block_info` at that point,
then immediately follows with the inclusion notification for that transaction:

```mermaid
sequenceDiagram
    participant User
    participant Sequencer
    participant Observer

    User->>Sequencer: Submit TX₁
    Sequencer->>Sequencer: Prevalidate & queue TX₁
    Sequencer->>Sequencer: Validate TX₁ against state

    Note over Sequencer,Observer: Block N begins

    Sequencer->>Observer: Next_block_info(timestamp, block_number)
    Note right of Observer: Sets future_block_info<br/>Enables TX execution

    Sequencer->>Observer: Included_transaction(hash₁)
    Observer->>Observer: execute_single_transaction(TX₁)
    Observer-->>User: Receipt₁

    User->>Sequencer: Submit TX₂
    Sequencer->>Sequencer: Prevalidate & queue TX₂
    Sequencer->>Sequencer: TX₂ fails validation against state
    Sequencer->>Observer: Dropped_transaction(hash₂, reason)
    Observer-->>User: Error(reason)

    User->>Sequencer: Submit TX₃
    Sequencer->>Sequencer: Prevalidate & queue TX₃
    Sequencer->>Sequencer: Validate TX₃ against state
    Sequencer->>Observer: Included_transaction(hash₃)
    Observer->>Observer: execute_single_transaction(TX₃)
    Observer-->>User: Receipt₃

    Note over Sequencer,Observer: Block period ends

    Sequencer->>Observer: Blueprint
    Observer->>Observer: assemble_block()
    Sequencer->>Observer: Block_hash
    Observer->>Observer: Verify hash matches

    Note over Sequencer,Observer: Block N finalized
```

**Divergence recovery:** If the observer's locally computed block hash doesn't match the `Block_hash` received from the sequencer, the observer discards its incremental state, reverts to the last finalized block, and falls back to applying the blueprint using the standard block production logic. This ensures the observer eventually converges with the sequencer, even if instant confirmation execution diverged.

## Configuration

Instant confirmation is an experimental feature and must be explicitly enabled.

### EVM Node Configuration

In the node configuration file, set:

```yaml
experimental_features:
  preconfirmation_stream_enabled: true
```

### Requirements

- **Kernel storage version ≥ 42**: The kernel must support the sub-block latency
  entrypoints. Older kernels will ignore preconfirmation messages.
- **Native execution**: When instant confirmation is enabled on an observer node, native execution is forced (WASM interpretation is disabled). This is because the instant confirmation entrypoints (`single_tx_execution`, `assemble_block`) in the current production kernel contain bugs that have been patched in the native execution path. Since instant confirmation is not part of Etherlink's consensus semantics—observers use it only for early receipt delivery—this does not affect rollup correctness. This requirement will be lifted in Etherlink 6.2 when the feature is stabilized.

### CLI Flag for Replay

When replaying blocks with the `replay` command, you can simulate instant
confirmation behavior:

```
octez-evm-node replay [...] --simulate-instant-confirmation
```

By default, replay uses the **Blueprint strategy**: applying the blueprint as a whole, matching standard block production. With `--simulate-instant-confirmation`, replay uses the **Assemble strategy**: executing transactions individually via `single_tx_execution`, then calling `assemble_block` to finalize.

This flag is useful for engineers debugging divergence issues, as it reproduces the exact execution path used during instant confirmation. If a block replays correctly with the Blueprint strategy but fails with the Assemble strategy, the bug is in the instant confirmation code path.

## Sequencer Behavior

<!-- TODO: Detail how the sequencer preconfirms transactions -->
<!-- - preconfirm_transactions() in block_producer.ml -->
<!-- - Integration with tx_queue -->
<!-- - When transactions are accepted/refused/dropped -->

## Observer Behavior

<!-- TODO: Detail how observers handle the preconfirmation stream -->
<!-- - on_next_block_info callback -->
<!-- - on_inclusion callback -->
<!-- - Divergence handling and future_block_info locking -->

## Consistency Guarantees

<!-- TODO: Explain what happens when things go wrong -->
<!-- - What if observer diverges from sequencer? -->
<!-- - How is consistency verified at block assembly? -->
<!-- - The role of future_block_info as a lock -->

## RPC Integration

<!-- TODO: Document relevant RPC methods -->
<!-- - eth_sendRawTransactionSync -->
<!-- - Message watcher service with instant_confirmations query param -->

## Limitations

<!-- TODO: Document current limitations -->
<!-- - Experimental status -->
<!-- - Performance considerations -->
<!-- - When instant confirmation is not suitable -->
