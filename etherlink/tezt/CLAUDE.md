# Etherlink Tezt Tests

## Running Tests

```bash
# Build test binary
dune build etherlink/tezt/tests/main.exe

# List available tests
dune exec etherlink/tezt/tests/main.exe -- --list

# Run by exact title (use --list to find the full title)
dune exec etherlink/tezt/tests/main.exe -- \
  --title "Alpha: Sapling shield (tezlink) (latest, without dal, multichain)" \
  --keep-temp -v

# Run by tag
dune exec etherlink/tezt/tests/main.exe -- --tag sapling --keep-temp -v
```

- `--keep-temp` preserves logs in `/tmp/tezt-*` for inspection
- `-v` enables verbose output
- Test titles include variant suffixes like `(latest, without dal, multichain)` — use `--list` to get exact titles

## Tezlink Test Setup

Tests using the tezlink RPC endpoint need a separate client:

```ocaml
let* tezlink_client =
  Client.init
    ~endpoint:(Client.Foreign_endpoint
      {(Evm_node.rpc_endpoint_record sequencer) with path = "/tezlink"})
    ()
in
(* Register contracts on the tezlink client *)
let* () = Client.remember_contract ~alias:"my_contract" ~address tezlink_client in
```

`Client.sapling_shield` and similar commands use the client's default endpoint — they do NOT take an `~endpoint` parameter.

## Multichain Setup with Michelson Runtime

```ocaml
~l2_setups:[{
  (Evm_node.default_l2_setup ~l2_chain_id:2937611481) with
  l2_chain_family = "Michelson";
  michelson_runtime_chain_id = Some "NetXnHfVqm9iesp";
  tez_bootstrap_accounts = [...];
}]
```

`michelson_runtime_chain_id` must be set explicitly. Without it, the kernel defaults to `[0,0,0,0]` which won't match what `octez-client` uses for anti-replay strings.

The `l2_chain_id` integer and `michelson_runtime_chain_id` base58check must represent the same value (e.g., `2937611481` = `NetXnHfVqm9iesp`).

## Debugging Kernel Behavior

Kernel debug output appears in test logs as `[sequencer_evm_node1] [... write_debug]`. To see it:

```bash
# After a failed test with --keep-temp:
grep "write_debug" /tmp/tezt-*/1/*.log

# Or filter in real-time:
dune exec etherlink/tezt/tests/main.exe -- --title "..." -v 2>&1 | grep write_debug
```

To read kernel durable storage values during a test:

```ocaml
let* result = Rpc.state_value sequencer "/tezlink/chain_id" in
(* Returns hex string of raw bytes *)
```

## Common Pitfalls

- **WASM kernel not rebuilt**: `dune build` does NOT rebuild the Rust WASM kernel. After changing Rust code, manually run `cargo build --target wasm32-unknown-unknown --release -p evm_kernel` and copy the `.wasm` to repo root.
- **Tezt binary stale**: After changing OCaml test code, run `dune build etherlink/tezt/tests/main.exe` before `dune exec`.
- **RPC path arg types**: All services sharing the same RPC path segment must use the same arg type. Use `import_service_with_arg` to reuse L1 service definitions with correct `contract_id` arg type.
