# MIR — Michelson Interpreter in Rust

## Running Tests

```bash
# Unit tests (from contrib/mir/)
cd contrib/mir
cargo test --lib

# Unit tests from the workspace (from etherlink/kernel_latest/)
cd etherlink/kernel_latest
cargo test -p mir --lib

# Specific test
cargo test --lib sapling_validator::tests::test_hash_transaction_sighash -- --nocapture
```

Note: `mir` is not a member of the `kernel_latest` workspace for dev-dependencies, so `cargo test -p mir` from the workspace may fail. Run from `contrib/mir/` instead.

## Stack Order

MIR stack slices are **bottom-to-top**: the rightmost element is the top of the stack.

```rust
// For SAPLING_VERIFY_UPDATE which consumes (sapling_state, sapling_transaction):
// Pattern: [.., SaplingState, SaplingTransaction]
//                               ^^^ top of stack (popped first)
```

## Adding New Instructions

1. Read the exact L1 type in `src/proto_alpha/lib_protocol/script_ir_translator.ml` before implementing
2. New instructions must follow `ExperimentalFeatures` + `FeatureFlags` + `BlockCtx` pattern
3. Types like `sapling_state(n)` and `sapling_transaction(n)` carry a memo_size parameter

## Sapling Verify Update

Return type: `option(pair(bytes, pair(int, sapling_state)))` — the `bytes` is `bound_data`, not just `pair(int, sapling_state)`.

The validator returns `Result<VerifyUpdateResult, VerifyError>` (not `Option`) for better error diagnostics. The interpreter converts `Err` to `None` (pushing `Option(None)` on the stack) and logs the error via `ctx.debug_log()`.

## Debug Logging from MIR

MIR is a library crate — it cannot directly use kernel logging. Instead:

```rust
// In context trait (context.rs):
fn debug_log(&self, _msg: &str) {} // default no-op

// In interpreter:
ctx.debug_log(&format!("SAPLING_VERIFY_UPDATE failed: {}", e));
```

The kernel implementation (`mir_ctx.rs`) routes `debug_log` through `tezos_evm_logging::debug_str!`.

**`eprintln!` does NOT work in WASM** — output is silently dropped.
