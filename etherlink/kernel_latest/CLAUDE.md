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

## Adding a Feature Flag (Dynamic)

Feature flags for new Michelson instructions are stored under **`/tezlink/feature_flags/`** (NOT `/evm/feature_flags/`).

**Why `/tezlink/` and not `/evm/`**: In multichain setup, the host in `apply_tezos_operation` and `tezosx-tezos-runtime` is a **prefixed SafeStorage** scoped to the `/tezlink/` subtree. Paths under `/evm/` are NOT accessible from this host. Existing FFs like `enable_tezos_runtime` use `/evm/` because they are read from `ExperimentalFeatures` at boot (global host), but FFs read directly by `crate::storage::enable_*()` MUST be under `/tezlink/`.

### 1. Storage path + reader (`kernel/src/storage.rs`)
```rust
pub const ENABLE_MY_FEATURE: RefPath = RefPath::assert_from(b"/tezlink/feature_flags/enable_my_feature");

pub fn enable_my_feature(host: &impl StorageV1) -> bool {
    Some(ValueType::Value) == host.store_has(&ENABLE_MY_FEATURE).unwrap_or(None)
}
```

### 2. ExperimentalFeatures (`kernel/src/chains.rs`)
Add field to `ExperimentalFeatures`, read in `read_from_storage()`, add getter.

### 3. Propagation chain
```
ExperimentalFeatures (read from global host at config time)
  → EvmChainConfig.experimental_features
    → apply_tezos_operation(allow_my_feature) parameter
      → BlockCtx.allow_my_feature
        → TcCtx.mir_feature_flags
          → CtxTrait::feature_flags()
```

### 4. OCaml CLI (`bin_node/main.ml` + `kernel_config.ml`)
- Add `(config_key_flag ~name:"enable_my_feature")` to the args tuple
- Update `argsN` → `argsN+1` if the tuple overflows (max ~24 per group)
- Add `?enable_my_feature` parameter to `kernel_config.ml:make`
- Add `make_instr ~path_prefix:["tezlink"; "feature_flags"] enable_my_feature`

### 5. Tezt setup
- Add `enable_my_feature : bool option` to `evm_node.ml` kernel_setup record + `.mli`
- Add `?enable_my_feature` to `make_kernel_setup`
- Wire `~enable_my_feature:true` explicitly in relevant tests (default is `false`)
- Pass via `Cli_arg.optional_switch "enable-my-feature" ...`

### 6. MIR guard (`contrib/mir/src/interpreter.rs`)
```rust
if !ctx.feature_flags().allow_my_feature {
    return Err(InterpretError::FailedWith(Type::String, V::String("... is disabled".into())));
}
```

## Sapling Backend

- VK files contain `VerifyingKey`, not `Parameters` — use `groth16::VerifyingKey::<Bls12>::read()`
- Backend initialization MUST be lazy (only on first `sapling_backend()` call) — eager VK loading panics in WASM
- Anti-replay format: `contract_b58check + chain_id_b58check` (concatenated, no separator)
- Sighash: `Blake2B(key=anti_replay, data=[raw_inputs... + raw_outputs... + bound_data])`
- `reset_verification_ctx()` MUST be called before each `SAPLING_VERIFY_UPDATE` — the SaplingVerificationContext accumulates cv values across check_output/check_spend calls. Without reset, a contract that ITERs over multiple transactions would contaminate the second tx's final_check.

## Feature Flag Lifecycle

When `enable_sapling` is toggled OFF after contracts with shielded funds exist:
- `SAPLING_VERIFY_UPDATE` returns `FailedWith("disabled")` → contract FAILWITH
- Shielded funds are **frozen** (cannot shield, unshield, or transfer)
- The funds are **NOT lost** — re-enabling the FF makes them accessible again
- Durable storage (commitments, nullifiers, roots) is preserved across toggles
- Non-sapling operations on the same contract still work (the FF only guards sapling instructions)
