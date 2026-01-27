# The Evm_context Worker

The `Evm_context` module is the central worker of the EVM node. It owns the
node's state and processes requests sequentially.

## State Management

`Evm_context` manages state using a transaction-based mutability model. This
section explains how state is managed and why direct mutation is safe within
transactions.

### The Transaction Module

All state modifications in `Evm_context` happen within `State.Transaction.run`.
This function provides atomicity guarantees:

1. **Duplication**: Before executing any operations, the session state is
   duplicated
2. **Mutation**: Operations modify the duplicated session in place
3. **Application**: On success, changes are applied to the original session
4. **Rollback**: On failure, the original session remains unchanged

```ocaml
let run ctxt k =
  let ctxt' = {ctxt with session = dup ctxt.session} in
  (* k operates on ctxt', mutating ctxt'.session *)
  match k ctxt' with
  | Ok result ->
      apply ctxt.session ctxt'.session ;  (* commit changes *)
      Ok result
  | Error _ as err ->
      err  (* original session unchanged *)
```

### Session Fields

The `session_state` record contains mutable fields that represent the current
state:

- `evm_state`: The EVM execution state
- `finalized_number`: The latest finalized L2 block number
- `next_blueprint_number`: The next blueprint to be applied
- `current_block_hash`: Hash of the current block
- `pending_upgrade`: Pending kernel upgrade, if any
- `pending_sequencer_upgrade`: Pending sequencer upgrade, if any
- `context`: The Irmin context for persistence

### State Mutation Pattern

Functions that modify state follow a consistent pattern:

1. **Read from session**: Access current state via `ctxt.session.<field>`
2. **Compute new state**: Perform the necessary computation
3. **Write to session**: Assign the result back to `ctxt.session.<field>`
4. **Return unit**: No state in return value

Example:

```ocaml
let on_new_delayed_transaction ctxt ~delayed_transaction =
  let* evm_state =
    Evm_state.execute
      ~pool:ctxt.execution_pool
      ctxt.session.evm_state  (* read *)
      (`Inbox [...])
  in
  ctxt.session.evm_state <- evm_state ;  (* write *)
  return_unit  (* no state in return *)
```

### Why Direct Mutation is Safe

Direct mutation within a transaction is safe because:

1. **Isolation**: Each transaction operates on a duplicated session
2. **Atomicity**: Either all changes apply (on success) or none do (on failure)
3. **Single writer**: The worker processes requests sequentially

This model eliminates the error-prone pattern of threading state through
function parameters and return values, where forgetting to propagate a change
leads to subtle bugs.

### Related Concepts

- **Irmin context**: The persistent storage layer, committed via
  `State.commit`
- **SQLite store**: Stores blocks, transactions, and metadata
- **Head watcher**: Notifies subscribers when the head changes
