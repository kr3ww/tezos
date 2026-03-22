# Etherlink Kernel (kernel_latest)

## Endianness: Tezos Hashes Are Big-Endian

All Tezos hash types (`ChainId`, `BlockHash`, `ContractKt1Hash`, etc.) use **big-endian** byte order internally.

When converting an integer (U256, u32) to a Tezos `ChainId`:
```rust
// CORRECT
ChainId::try_from_bytes(&value.to_be_bytes())

// WRONG — produces reversed bytes, different base58check
ChainId::try_from_bytes(&value.to_le_bytes())
```

The OCaml side reads chain_ids with `L2_types.Chain_id.decode_be`. The Rust side must match.

**Past incident:** `try_chain_id_from_u256` in `kernel/src/configuration.rs` used `to_le_bytes()`, causing Sapling `final_check` to fail silently — the anti-replay string contained the wrong chain_id. Unit tests passed because they used hardcoded data; only E2E tests caught it.

## Debug Logging in WASM

`eprintln!` output is **silently dropped** in WASM. Use `tezos_evm_logging::debug_str!`:

```rust
// From kernel crates (tezos_execution, kernel):
let msg = format!("[Debug] my message\n");
tezos_evm_logging::debug_str!(&msg);

// From library crates (contrib/mir) that don't depend on tezos_evm_logging:
// Add a `debug_log(&self, msg: &str)` method to the context trait.
// The kernel implementation routes through debug_str!.
```

Output appears in EVM node logs as `[octez_evm_node_wasm_runtime::write_debug]`.

The `log!(host, Level, "msg")` macro also works but requires a `host` reference.

## Build Pipeline

After modifying Rust code in `contrib/mir/` or `kernel_latest/`:

```bash
# 1. Rebuild WASM kernel
cd etherlink/kernel_latest
cargo build --target wasm32-unknown-unknown --release -p evm_kernel

# 2. Copy to repo root (Tezt expects it there)
cp target/wasm32-unknown-unknown/release/evm_kernel.wasm ../../evm_kernel.wasm

# 3. Rebuild OCaml EVM node if OCaml code changed
make octez-evm-node

# 4. Rebuild Tezt binary if test code changed
dune build etherlink/tezt/tests/main.exe
```

`dune build` does NOT rebuild the WASM kernel — steps 1-2 are always manual.

## Sapling Backend

- VK files contain `VerifyingKey`, not `Parameters` — use `groth16::VerifyingKey::<Bls12>::read()`
- Backend initialization MUST be lazy (only on first `sapling_backend()` call) — eager VK loading panics in WASM
- Anti-replay format: `contract_b58check + chain_id_b58check` (concatenated, no separator)
- Sighash: `Blake2B(key=anti_replay, data=[raw_inputs... + raw_outputs... + bound_data])`
