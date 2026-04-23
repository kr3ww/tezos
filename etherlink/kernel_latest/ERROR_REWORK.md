# EVM kernel error rework

## Context

The kernel's error taxonomy in `evm-types` was built around a few loosely
typed strings. Most notably, `CustomPrecompileError::Revert(String)` was
the catch-all outcome for validation failures inside custom precompiles,
and the precompile provider paid for it by rewriting every such revert
with `Gas::new_spent(inputs.gas_limit)` — i.e. "charge all the gas". At
the same time, a handful of `InternalError` variants (fee conversion,
access-list propagation, etc.) lived in places they did not belong.

This document captures what has changed so far, why it matters, and what
is still open.

## Error types after rework

```
                     ┌───────────────────────────────┐
                     │         InternalError         │
                     │  (kernel-internal semantics)  │
                     │                               │
                     │  ├── Storage(StorageError)    │
                     │  │     ├── Runtime(#[from])   │
                     │  │     └── Path(#[from])      │
                     │  ├── Decode(DecodeError)      │
                     │  │     ├── Utf8(#[from])      │
                     │  │     ├── Rlp(#[from])       │
                     │  │     ├── Base58(String)     │
                     │  │     ├── Bytecode(String)   │
                     │  │     └── MalformedBlockHash │
                     │  ├── Arithmetic(...)          │
                     │  │     ├── BalanceOverflow    │
                     │  │     ├── BalanceUnderflow   │
                     │  │     ├── GlobalCounterOvfl  │
                     │  │     ├── AmountConversion   │
                     │  │     └── BaseFeePerGas      │
                     │  └── State(StateError)        │
                     │        ├── EmptyAuthList      │
                     │        ├── TxEnvBuild(String) │
                     │        ├── AccessListAlrSet   │
                     │        ├── InvalidRoutingLen  │
                     │        ├── BinWrite(String)   │
                     │        ├── IndexableStorage   │
                     │        ├── InvalDepositRecv   │
                     │        ├── DepositAlrRemoved  │
                     │        ├── DelegateOrCallcode │
                     │        ├── InvalTransferTgt   │
                     │        ├── StaticCallNotAllwd │
                     │        └── UnauthorizedCaller │
                     └───────────────┬───────────────┘
                                     │
                                     │ IntoWithRemainder::into_with_remainder(gas)
                                     │ (classifies + attaches remaining gas)
                                     ▼
                ┌──────────────────────────────────────────┐
                │          CustomPrecompileError           │
                │  (returned by custom-precompile funcs)   │
                │                                          │
                │  ├── RevertKeepGas(String, Gas)  ←─ caught by provider
                │  ├── OutOfGas(Gas)               ←─ caught by provider
                │  └── Abort(CustomPrecompileAbort) ─┐ propagated up
                └────────────────────────────────────┼─────┘
                                                     │
                                                     ▼
                          ┌───────────────────────────────┐
                          │    CustomPrecompileAbort      │
                          │  (real errors, not reverts)   │
                          │                               │
                          │  ├── Runtime(RuntimeError)    │
                          │  └── Crac(String)             │
                          └───────────────────────────────┘
```

Additional peripheral types:

- `FeeError` (in `kernel/src/fees.rs`): `FeesToGasOverflow` and
  `GasToFeesUnderflow`, moved out of `InternalError`. Wrapped by the
  kernel-level `Error` via `#[from]`.
- `PrecompileStateChanges` and friends: unchanged.

## What has been done

### 1. `InternalError` taxonomy tightened
- Removed `Error::Custom(String)` (formerly used everywhere).
- Moved `FeesToGasOverflow` / `GasToFeesUnderflow` out to the new
  `kernel::fees::FeeError`; fee-path functions (`gas_for_fees`,
  `tx_execution_gas_limit`, `simulation_add_gas_for_fees`,
  `Transaction::execution_gas_limit`) now return `FeeError`.
- Added `#[from]` conversions for `FromUtf8Error`, `rlp::DecoderError`,
  `RuntimeError`, `PathError` onto `InternalError` so `?` works end to
  end without manual `.map_err(|e| e.to_string())`.
- Replaced String-typed payloads with either dedicated variants
  (`ArithmeticError::AmountConversion`, `BaseFeePerGas`,
  `StateError::AccessListAlreadySet`, guard variants, etc.) or typed
  inner errors when feasible.

### 2. `CustomPrecompileError` reshaped
- Split revert-vs-abort semantics. `Abort(CustomPrecompileAbort)` wraps
  real aborts (`RuntimeError`, `CracAbort` message) that the provider
  propagates; `RevertKeepGas` and `OutOfGas` are the caught variants.
- Deleted `Revert(String)`. Every revert now carries the remaining
  `Gas` at the revert point.

### 3. `IntoWithRemainder` trait
```rust
pub trait IntoWithRemainder {
    fn into_with_remainder(self, gas: Gas) -> CustomPrecompileError;
}
```
Implemented for `RuntimeError`, `StorageError`, `DecodeError`,
`ArithmeticError`, `StateError`, `InternalError`. All sub-`InternalError`
paths classify `RuntimeError` specially: `PathNotFound` → `RevertKeepGas`,
everything else → `Abort(Runtime(_))`.

### 4. Helpers return `InternalError` (not `CustomPrecompileError`)
- `DatabasePrecompileStateChanges` trait methods
  (`global_counter`, `ticket_balance`, `sequencer`, `ticketer`,
  `deposit_in_queue`, `governance_sequencer_upgrade_exists`) now return
  `Result<_, InternalError>`.
- `LayeredState::{get_and_increment_global_counter, ticket_balance_add,
  ticket_balance_remove, remove_deposit}` return `InternalError`.
- `Journal::{get_and_increment_global_counter, ticket_balance_add,
  ticket_balance_remove, remove_deposit_from_queue,
  find_deposit_in_queue}` return `InternalError`.

### 5. Top-level precompiles attach gas at the boundary
Each top-level precompile (`global_counter_precompile`,
`send_outbox_message_precompile`, `table_precompile`,
`change_sequencer_key_precompile`, `verify_tezos_signature_precompile`,
`runtime_gateway_precompile`) constructs its `Gas` object and then
converts any `InternalError` from helpers via
`.map_err(|e| e.into_with_remainder(gas))?`. `RevertKeepGas` is now
produced with the actual remaining gas, not a fully-spent sentinel.

### 6. `guard()` refactor
- Returns `Result<(), InternalError>`. Individual access-control
  failures map to dedicated `StateError` variants:
  `DelegateOrCallcodeNotAllowed`, `InvalidTransferTargetAddress`,
  `StaticCallNotAllowed`, `UnauthorizedCaller`.
- Callers build `Gas::new(inputs.gas_limit)` first and then
  `.map_err(|e| e.into_with_remainder(gas))?`. Since guards run before
  any gas is recorded, the revert now correctly returns the full unused
  gas to the caller instead of marking the whole budget as spent.

### 7. Gas accounting fixes

Before the rework, any `CustomPrecompileError::Revert(reason)` was
converted by the provider to:

```rust
revert(reason, Gas::new_spent(inputs.gas_limit))
```

That turned every validation failure — including ones that happened
before any cost was recorded — into "all gas consumed", which does not
match EVM semantics for a reverted call. `RevertKeepGas` with the
current `Gas` object fixes this: the caller now receives back the gas
that was genuinely unused at revert time.

## Next steps

### Less string in errors

`String` is still used in:
- `StateError::{TxEnvBuild, BinWrite, IndexableStorage}` — each has a
  typed source (`TxEnvBuildError`, `BinError`,
  `IndexableStorageError`) that is not `Clone` / not Display- or
  not reachable through the current dependency graph.
- `CustomPrecompileAbort::Crac(String)` — the revert data is currently
  a formatted message.
- `DecodeError::{Base58, Bytecode}` — base58 hashes come from several
  crypto libs with incompatible error types; bytecode decode goes via
  `revm_bytecode::BytecodeDecodeError`, not in the workspace deps of
  `evm-types`.
- `SendOutboxRevertReason` and the many ad-hoc formatted reverts in
  the precompiles themselves.

The path forward is to either:
1. Add the missing workspace deps (e.g. `revm-bytecode`,
   `revm-context`) and use `#[from]` conversions, or
2. Introduce small dedicated enums per error family (e.g.
   `Base58DecodeError` mirroring the few variants we actually see), or
3. Accept String but justify it case-by-case and make sure there is a
   `#[error("…: {0}")]` format that does not drop context.

### Fish for invalid `RevertKeepGas`

Several call sites that were mechanically converted from
`Revert(String)` still pass `Gas::new(u64::MAX)` (tests) or a `Gas`
snapshot taken before the recording that actually failed. Every
`RevertKeepGas(_, gas)` should be audited to make sure `gas` reflects
the state at the moment of failure, not the top of the function. In
particular:
- `runtime_gateway.rs::build_http_request` — the early header-cost
  check uses `*gas` before the cost is recorded; OK.
- `runtime_gateway.rs::classify_and_charge_crac_response` — the 2xx
  branch returns `*gas` after `record_cost`, which is correct, but the
  4xx branch reads it post-charge as well; verify that the user-visible
  remaining gas is what we want to expose.
- `table.rs::queue_deposit` — the `inbox_level`/`inbox_msg_id` reverts
  occur before any per-call recording, but after `TICKET_TABLE_BASE_COST`
  was recorded; acceptable.
- Tests passing `Gas::new(u64::MAX)` to `inject_tezos_headers` are
  trivially fine; those are synthetic.

### Error granularity

- Many reverts are string-formatted in place (`"invalid input encoding"`,
  `"invalid signature encoding"`, `"invalid public key encoding"`, …).
  They could become `StateError` (or a sibling `PrecompileError`)
  variants so tests can match without `msg.contains(...)`.
- `StateError` is becoming a grab-bag. Consider splitting
  precompile-specific variants out into a `PrecompileError`
  sub-enum or moving guard variants to a dedicated `GuardError`.
- `CustomPrecompileAbort::Crac(String)` could hold the CRAC status code
  and body as typed fields so the kernel can react differently to
  different Michelson failure shapes.

### Better conversions inside precompiles

- The precompile bodies still hand-roll `match { Ok … Err(e) =>
  return Err(CustomPrecompileError::RevertKeepGas(format!(…), gas)) }`
  for `abi_decode`, `nom_read_exact`, and similar calls. A small
  adapter trait (e.g. `impl IntoWithRemainder for AbiDecodeError`) or
  a `?`-friendly wrapper would let us delete most of the
  `let Ok(…) = … else { return Err(…) }` ladders.
- `SendOutboxRevertReason` already implements `IntoWithRemainder` and
  sits on top of `InternalError` (via `DatabaseAccess`). The same
  pattern should work for `runtime_gateway.rs` — a
  `RuntimeGatewayRevertReason` carrying `InternalError`, decode errors
  and RuntimeGateway-specific cases, with one
  `into_with_remainder(gas)` call at the top-level precompile to finish
  the job.
- `tezosx_resolve_source_alias` is still returning
  `CustomPrecompileError` directly. It could instead return
  `InternalError` (or a dedicated `AliasResolutionError`) and have the
  one call site attach the remaining gas.

## Files touched

- `evm-types/src/error.rs`
- `evm-types/src/custom_precompile_error.rs`
- `evm-types/src/database.rs`
- `evm-types/src/fa_deposit_with_proxy.rs`
- `evm-types/src/lib.rs`
- `tezosx-journal/src/layered_state.rs`
- `tezosx-journal/src/evm_journal.rs`
- `revm/src/database.rs`
- `revm/src/journal.rs`
- `revm/src/lib.rs`
- `revm/src/helpers/legacy.rs`
- `revm/src/helpers/storage.rs`
- `revm/src/tezosx.rs`
- `revm/src/precompiles/provider.rs`
- `revm/src/precompiles/guard.rs`
- `revm/src/precompiles/global_counter.rs`
- `revm/src/precompiles/table.rs`
- `revm/src/precompiles/send_outbox_message.rs`
- `revm/src/precompiles/change_sequencer_key.rs`
- `revm/src/precompiles/runtime_gateway.rs`
- `revm/src/precompiles/verify_tezos_signature.rs`
- `kernel/src/fees.rs`
- `kernel/src/error.rs`
- `kernel/src/transaction.rs`
- `kernel/src/simulation.rs`
