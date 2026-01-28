# The Evm_context Worker

The `Evm_context` module is the central worker of the EVM node. It owns the
node's state and processes requests sequentially.

## State Management

`Evm_context` manages state using a transaction-based mutability model. This
section explains how state is managed and why direct mutation is safe within
transactions.

### The Transaction Module

All state modifications in `Evm_context` must happen within `State.Transaction.run`.
This function provides atomicity guarantees:

1. **Duplication**: Before executing any operations, the session state is
   duplicated
2. **Mutation**: Operations modify the duplicated session in place
3. **Application**: On success, changes are applied to the original session
4. **Rollback**: On failure, the original session remains unchanged

Every request handler wraps its state-modifying logic in `Transaction.run`:

```ocaml
| Apply_evm_events {finalized_level; events} ->
    protect @@ fun () ->
    let ctxt = Worker.state self in
    State.Transaction.run ctxt @@ fun ctxt conn ->
    State.apply_evm_events ?finalized_level conn ctxt events

| Finalized_levels {l1_level; start_l2_level; end_l2_level} ->
    protect @@ fun () ->
    let ctxt = Worker.state self in
    State.Transaction.run ctxt @@ fun ctxt conn ->
    ctxt.session.finalized_number <- end_l2_level ;
    State.store_finalized_levels ctxt conn ~l1_level ~start_l2_level ~end_l2_level
```

Direct mutation within a transaction is safe because:

1. **Isolation**: Each transaction operates on a duplicated session
2. **Atomicity**: Either all changes apply (on success) or none do (on failure)
3. **Single writer**: The worker processes requests sequentially

**Important:** `Transaction.run` does not support reentrance. Never call
`Transaction.run` from within a continuation passed to `Transaction.run`.

### State Mutation Pattern

Functions that modify the session state **must** follow a consistent pattern:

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

This model eliminates the error-prone pattern of threading state through
function parameters and return values, where forgetting to propagate a change
leads to subtle bugs.
