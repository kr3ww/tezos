# Etherlink EVM Kernel

An EVM (Ethereum Virtual Machine) implementation running as a Tezos smart rollup. Enables Ethereum-compatible smart contracts on Tezos Layer 2.

## Build & Test

| Command | Purpose |
|---------|---------|
| `make build` | Build all crates for wasm32 (release) |
| `make build-debug` | Build with debug symbols |
| `make test` | Run tests (uses large stack, single thread) |
| `make check` | Run clippy + fmt check |

**Toolchain:** Rust 1.88.0, target `wasm32-unknown-unknown`

## Architecture

```
┌─────────────────────────────────────────┐
│  kernel/          Main entry point      │
│  ├─ stage_zero()  Storage migration     │
│  ├─ stage_one()   Inbox processing      │
│  └─ stage_two()   Block production      │
├─────────────────────────────────────────┤
│  revm/            EVM execution engine  │
├─────────────────────────────────────────┤
│  ethereum/        Block & TX types      │
├─────────────────────────────────────────┤
│  storage/         Persistent state      │
│  indexable_storage/                     │
├─────────────────────────────────────────┤
│  Tezos Smart Rollup SDK                 │
└─────────────────────────────────────────┘
```

**Entry point:** `kernel/src/lib.rs:347` → `kernel_loop()`

## Chain Abstraction

The kernel supports multiple execution engines via `ChainConfigTrait` (`kernel/src/chains.rs`). Current implementations: Etherlink (EVM) and Tezlink (Michelson).

### What a Chain Owns

A chain owns **isolated state** under its storage root path (`/evm/world_state` or `/tezlink`):

| Data Category | Description |
|---------------|-------------|
| **World state** | Account balances, contract storage, nonces |
| **Block history** | Finalized blocks with headers, hashes, receipts, transaction objects |
| **Block-in-progress** | Mid-execution snapshot: pending tx queue, accumulated receipts, gas counters |
| **Blueprints** | Pending transaction batches from sequencer, with generation tracking for invalidation |
| **Delayed inbox** | Transactions awaiting timeout-based forced inclusion |

### Implicit Invariants

These invariants are **not enforced by types** but must hold for correct operation:

| Invariant | What it means |
|-----------|---------------|
| **Chain continuity** | Blueprint's `parent_hash` must match current block's hash; violations cause blueprint rejection |
| **Monotonic progression** | Block numbers increment by 1; timestamps never decrease |
| **Ordered execution** | Transactions execute FIFO; receipt order matches execution order; Merkle roots reflect this order |
| **Reboot atomicity** | `BlockInProgress` persists after each transaction; no tx executes twice or loses results on reboot |
| **Storage isolation** | No cross-chain reads/writes; each chain sees only its subtree |
| **Delayed tx guarantees** | Delayed transactions eventually execute (via timeout) even if sequencer ignores them |

### Block Production Lifecycle

```
Blueprint acquired (stage_one) → BlockInProgress created → Transactions executed one-by-one
    ↓                                                              ↓
If ticks exhausted: persist state, reboot, resume    ←────────────┘
    ↓
All txs done → Compute Merkle roots → Finalize block → Delete BlockInProgress & blueprint
```

The chain's `compute_bip()` method drives this loop. It must:
1. Execute transactions updating world state
2. Accumulate receipts and gas in consistent order
3. Persist `BlockInProgress` after each tx (reboot safety)
4. Return `RebootNeeded` when tick budget exhausted
5. Compute final block with correct Merkle roots when complete

### RuntimeId (`tezosx-interfaces/src/lib.rs`)

Tags transactions for cross-chain routing: `Tezos = 0`, `Ethereum = 1`. Used in deposits and bridge operations to direct execution to the correct chain.

## Key Crates

| Crate | Purpose |
|-------|---------|
| `kernel` | Main orchestration, block production, inbox handling |
| `revm` | REVM integration with Etherlink precompiles |
| `ethereum` | Ethereum types (blocks, transactions, receipts) |
| `storage` | Versioned storage (current: V45+) |
| `runtime` | Host abstraction, `MockKernelHost` for tests |
| `logging` | `log!(host, Level, ...)` macro |
| `tracing` | `#[trace_kernel]` attribute for OTel |

## Code Conventions

### Error Handling
- Use `thiserror` enums: `TransferError`, `StorageError`, `Error`
- All public functions return `Result<T, Error>` or `Result<T, anyhow::Error>`

```rust
#[derive(Error, Debug)]
pub enum TransferError {
    #[error("Transaction error: invalid nonce")]
    InvalidNonce { expected: U256, actual: U256 },
}
```

### Logging
Use the custom `log!` macro (not `println!` or std logging):

```rust
use tezos_evm_logging::{log, Level::*};
log!(host, Info, "Processing block {}", block_number);
log!(host, Debug, "Detailed: {:?}", data);
log!(host, Error, "Failed: {:?}", err);
```

### Tracing
For instrumented functions, use the attribute macro:

```rust
#[trace_kernel]
pub fn stage_zero<Host: Runtime>(host: &mut Host) -> Result<MigrationStatus, Error>
```

## Transaction Types

```rust
pub enum TransactionContent {
    Ethereum(EthereumTransactionCommon),  // Standard EVM TX
    Deposit(Deposit),                      // XTZ from L1
    EthereumDelayed(...),                  // Delayed execution
    FaDeposit(FaDeposit),                  // FA token deposit
    TezosDelayed(Operation),               // Tezos operation
}
```

## Feature Flags

| Flag | Purpose |
|------|---------|
| `testing` | Test utilities, proptest, debug features |
| `debug` | Debug-level logging |
| `benchmark` | Benchmark instrumentation |
| `tracing` | OpenTelemetry tracing |

## WASM Constraints

- **No std lib** - Uses `dlmalloc` allocator
- **No floating point** - Use integer math or string representations
- **Storage via host API** - Key-value paths like `/evm/world_state/...`
- **Tick limits** - Kernel may reboot via `host.mark_for_reboot()`

## Testing

Tests use `MockKernelHost` for host interaction:

```rust
#[cfg(test)]
mod tests {
    use runtime::MockKernelHost;

    #[test]
    fn test_something() {
        let mut host = MockKernelHost::default();
        // ...
    }
}
```

Run specific tests:
```bash
make test TESTNAME=test_xtz_withdrawal
```

## Storage Versioning

Storage uses versioned migrations (V11 → V45+). When adding new storage:
1. Add path constants to `kernel/src/storage.rs`
2. Update version if schema changes
3. Add migration logic in `kernel/src/migration.rs`

## Adding Precompiles

Precompiles live in `revm/src/precompiles/`. To add a new one:
1. Create module in `revm/src/precompiles/`
2. Implement the precompile function
3. Register in `revm/src/precompiles/mod.rs`
