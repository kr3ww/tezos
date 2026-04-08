# Tezt — Agent and Contributor Guide

Quick reference for writing L1 integration tests. Read this before touching `tezt/tests/`.

> **Writing a new test file in `tezt/tests/`?**
> Read **`tezt/tests/AGENTS.md`** immediately — before reading any other file or searching
> the codebase. It documents every API you need and has worked examples. Reading it first
> eliminates the need for codebase exploration.

> **Updating or improving an existing test file in `tezt/tests/`?**
> Jump directly to the **"Updating an existing test file"** section in
> `tezt/tests/AGENTS.md` before reading any other file or the target `.ml` file itself.

---

## Rule: keep `lib_tezos` `.mli` files up to date

When you discover anything non-obvious about a `tezt/lib_tezos/` function
while writing or debugging a test — a required parameter value, a subtle
semantic, a common pitfall, the shape of a returned JSON structure — **add it
as a docstring in the corresponding `.mli` file** once the test is passing.

Do this as a final step after the test succeeds, not during initial
exploration. Do not read `.mli` files specifically to find things to
document — only record what you incidentally learned while implementing.

This keeps the knowledge in the authoritative location (the interface file)
rather than locked in a test file or lost entirely, and ensures future agents
and contributors benefit from it without repeating the same discovery.

Format: OCaml docstring immediately above the `val` declaration:
```ocaml
(** [my_function ~foo bar] does X.

    Note: [~foo] must be at least N because <reason>. Passing a lower value
    causes the node to reject with "<error message>". *)
val my_function : ?foo:int -> bar:string -> t -> result Lwt.t
```

---

## Module inventory (`tezt/lib_tezos/`)

| Module | Purpose |
|---|---|
| `Node` | Manage `octez-node` process: create, run, wait for level/ready/events |
| `Client` | Wrap `octez-client` CLI: activate protocol, transfers, baking, RPCs |
| `Agnostic_baker` | Manage the baker daemon (primary baking mode — prefer over `Baker`) |
| `Accuser` | Manage the accuser daemon |
| `Cluster` | Multi-node topology helpers: `clique`, `ring`, `star`, batch start |
| `Protocol` | Protocol enum, `register_test`, `write_parameter_file` |
| `Account` / `Account.Bootstrap` | Key management; 5 default bootstrap keys |
| `Constant` | Well-known values: `bootstrap1..5`, binary paths (`octez_agnostic_baker`, etc.) |
| `Operation.Manager` | Forge and inject manager operations (transfer, delegation, origination) |
| `RPC` | Typed RPC call wrappers |
| `Mempool` | Mempool inspection helpers |
| `Tez` | Tez amount type (`Tez.one`, `Tez.of_int`, `Tez.zero`) |
| `Helpers` | Miscellaneous utilities |
| `Daemon` | Base abstraction for all daemons — event system, `wait_for` |

---

## Bootstrap patterns

### Pattern 1 — Mockup (no node, fast)

Use when: pure client logic, no baking, no P2P.

```ocaml
Protocol.register_test
  ~__FILE__ ~title:"..." ~tags:[Tag.layer1; "component"; "feature"]
  ~uses_node:false        (* suppresses the implicit node dependency *)
@@ fun protocol ->
let* client = Client.init_mockup ~protocol () in
(* use Client.bake_for_and_wait for manual baking in mockup *)
```

Reference: `tezt/tests/transfer.ml:35` (`test_zero_transfer_to_implicit_contract`)

---

### Pattern 2 — Node + manual baking

Use when: you need fine-grained control over which blocks are baked and by whom.

```ocaml
Protocol.register_test ~__FILE__ ~title:"..." ~tags:[...] @@ fun protocol ->
let* parameter_file =
  Protocol.write_parameter_file ~base:(Right (protocol, None))
    [(["blocks_per_cycle"], `Int 4)]
in
let* node, client =
  Client.init_with_protocol `Client ~protocol ~parameter_file ()
in
let* () = Client.bake_for_and_wait ~keys:[Constant.bootstrap1.alias] client in
```

`Client.init_with_protocol` handles node creation, client creation, and protocol
activation. Pass `~parameter_file` for custom overrides; omit it to use sandbox defaults.

Reference: `tezt/lib_tezos/client.mli:2661` (`init_with_protocol`)

---

### Pattern 3 — Node + agnostic baker (automatic baking)

Use when: you need the chain to progress on its own (nonce revelation, cycles, DAL, etc.).

```ocaml
Protocol.register_test
  ~__FILE__ ~title:"..." ~tags:[...]
  ~uses:(fun _protocol -> [Constant.octez_agnostic_baker])
@@ fun protocol ->
let* node, client = Client.init_with_protocol `Client ~protocol () in
let* baker = Agnostic_baker.init node client in
let* _ = Node.wait_for_level node 5 in
let* () = Agnostic_baker.terminate baker in
```

`Node.wait_for_level` is retroactive (checks cached level), so ordering relative to baker
start does not matter — see `tezt/lib_tezos/node.ml:782`.

For custom parameter overrides, write the parameter file first and pass it to
`Client.init_with_protocol ~parameter_file`.

**Special case**: if the baker must be active from block 1 (e.g. nonce revelation across
cycles), start it before `Client.activate_protocol_and_wait ~timestamp:Now`. See
`tezt/tests/nonce_seed_revelation.ml:95`.

References:
- `tezt/tests/agnostic_baker_test.ml:353` — standard pattern with `init_with_protocol`
- `tezt/tests/signer_test.ml:87` — level promises after `init_with_protocol`, before baker

---

### Pattern 4 — Multi-node (P2P, fork, synchronisation scenarios)

Use when: testing reorgs, double baking, synchronisation, network splits.

```ocaml
Protocol.register_test
  ~__FILE__ ~title:"..." ~tags:[...]
  ~uses:(fun _protocol -> [Constant.octez_accuser])  (* or whatever daemon *)
@@ fun protocol ->
let* node_1, client_1 =
  Client.init_with_protocol
    ~nodes_args:[Synchronisation_threshold 0; Private_mode]
    `Client ~protocol ()
and* node_2, client_2 =
  Client.init_with_node
    ~nodes_args:[Synchronisation_threshold 0; Private_mode]
    `Client ()
in
let* () = Client.Admin.trust_address client_1 ~peer:node_2
and* () = Client.Admin.trust_address client_2 ~peer:node_1 in
let* () = Client.Admin.connect_address client_1 ~peer:node_2 in
let* _ = Node.wait_for_level node_2 1 in
(* ... manipulate the network ... *)
```

For structured topologies, use `Cluster`:
```ocaml
let nodes = Cluster.create 5 [Synchronisation_threshold 0; History_mode Archive] in
Cluster.clique nodes ;
let* () = Cluster.start nodes in
```

Reference: `tezt/tests/double_bake.ml:135` — full fork + accuser scenario

---

## Registering a new test file

Two steps — **both are required** or the test will never run.

### Step 1 — Create `tezt/tests/my_test.ml`

All `.ml` files in `tezt/tests/` are automatically picked up by dune. No manifest change needed.

Expose a `register` function:
```ocaml
let my_test =
  Protocol.register_test ~__FILE__ ~title:"..." ~tags:[...] @@ fun protocol ->
  (* ... *)

let register ~protocols = my_test protocols

(* For protocol-independent tests: *)
let register_independent () = my_independent_test ()
```

### Step 2 — Call it from `tezt/tests/main.ml`

Add to the right bucket (see `tezt/tests/main.ml:42` for bucket descriptions):

| Bucket | When to use |
|---|---|
| `register_protocol_independent_tests` | Test takes no `protocol` argument |
| `register_protocol_migration_tests` | Migration-specific test |
| `register_protocol_tests_that_use_supports_correctly` | Normal protocol-parametric test — **use this for almost everything** |

```ocaml
(* In register_protocol_tests_that_use_supports_correctly: *)
My_test.register ~protocols ;
```

Reference: `tezt/tests/main.ml:116`

---

## Protocol support annotation

```ocaml
~supports:(Protocol.From_protocol 023)   (* runs on protocol >= 023 only *)
~supports:(Protocol.Until_protocol 022)  (* runs on protocol <= 022 only *)
~supports:(Protocol.Between_protocols (019, 022))
(* Omit ~supports to run on all active protocols *)
```

---

## `~uses` declarations

Every test that uses a daemon binary must declare it with `~uses`. This is enforced
by a meta-test in `lib_wrapper`. Missing declarations cause CI failures.

```ocaml
~uses:(fun _protocol -> [Constant.octez_agnostic_baker])
~uses:(fun _protocol -> [Constant.octez_accuser])
~uses:(fun _protocol -> [Constant.octez_agnostic_baker; Constant.octez_accuser])
```

If the test uses no extra binary beyond the node and client, omit `~uses` entirely.
Use `~uses_node:false` to declare a test that doesn't need a node at all (mockup pattern).

References:
- `tezt/tests/nonce_seed_revelation.ml:60` — baker declaration
- `tezt/tests/double_bake.ml:140` — accuser declaration

---

## `wait_for` — event ordering rules

### `Node.wait_for_level` is retroactive

It checks the node's cached level before registering. If the node is already at or past
the requested level, it resolves immediately. Safe to call in any order.

Reference: `tezt/lib_tezos/node.ml:782`

### Generic `Daemon.wait_for` is NOT retroactive

`Node.wait_for`, `Accuser.wait_for`, `Agnostic_baker.wait_for`, etc. attach a one-shot
listener to the process stdout stream. If the event fires before the `wait_for` call,
it is missed permanently.

**Rule**: always create generic `wait_for` promises before the action that may trigger them.

```ocaml
(* CORRECT: promise registered before connecting nodes *)
let denunciation_promise = wait_for_denunciation_injection node_3 client_3 accuser_3 in
let* () = Client.Admin.connect_address client_2 ~peer:node_3 in
let* oph = denunciation_promise in

(* WRONG: event may have already fired by the time wait_for is called *)
let* () = Client.Admin.connect_address client_2 ~peer:node_3 in
let* oph = wait_for_denunciation_injection node_3 client_3 accuser_3 in
```

Reference: `tezt/tests/double_bake.ml:212`

---

## Manual baking vs agnostic baker

| | Manual (`Client.bake_for_and_wait`) | Agnostic baker (`Agnostic_baker.init`) |
|---|---|---|
| **Control** | Explicit — you decide when and who bakes | Automatic — bakes when slots are available |
| **Use for** | Operation ordering, fee tests, fork crafting | Cycle-dependent logic, nonces, DAL, realistic scenarios |
| **Attestations** | Must be injected manually if needed | Handled automatically |
| **Speed** | As fast as you call it | Depends on `minimal_block_delay` parameter |

Use `~timestamp:Now` when starting with the agnostic baker to avoid a 1-year delay before
the first block.

---

## Protocol parameter overrides

`Protocol.write_parameter_file` takes a list of `(string list * json_value)` pairs.
The `string list` is a JSON path into the parameter file.

```ocaml
let* parameter_file =
  Protocol.write_parameter_file
    ~base:(Right (protocol, None))   (* use sandbox defaults for this protocol *)
    [
      (["blocks_per_cycle"],            `Int 4);
      (["nonce_revelation_threshold"],  `Int 2);
      (["minimal_block_delay"],         `String_of_int 1);
      (["delay_increment_per_round"],   `String_of_int 1);
    ]
in
```

Common overrides:

| Parameter | Typical test value | Purpose |
|---|---|---|
| `blocks_per_cycle` | `4` | Shorten cycles |
| `nonce_revelation_threshold` | `2` | Shorten nonce window |
| `minimal_block_delay` | `1` | Speed up baking |
| `delay_increment_per_round` | `1` | Speed up rounds |
| `consensus_threshold_size` | `0` | Disable attestation requirement (protocol >= 022) |
| `consensus_threshold` | `0` | Disable attestation requirement (protocol < 022) |

For consensus-rights-delay adjustments (which have cross-parameter invariants), use the
dedicated helper: `Protocol.parameters_with_custom_consensus_rights_delay`.

References:
- `tezt/tests/nonce_seed_revelation.ml:64` — delay overrides
- `tezt/tests/tenderbake.ml:43` — `default_overrides` with protocol version guard

---

## Tags

```ocaml
let team = Tag.layer1   (* or Tag.layer2, Tag.smart_rollup, Tag.dal, etc. *)

~tags:[team; "component"; "feature"]
```

The first tag should always be the team tag. Run tests by tag:
```bash
dune exec tezt/tests/main.exe -- --tag layer1
dune exec tezt/tests/main.exe -- --file my_test.ml
```

---

## Common pitfalls

1. **Forgetting `main.ml` registration** — test compiles, runs zero times in CI.
2. **Missing `~uses`** — the `Uses` meta-test fails in CI, not the test itself.
3. **`wait_for` after the triggering action** — event is silently missed, test hangs.
4. **Not using `Private_mode` in multi-node tests** — spurious P2P connections cause
   non-deterministic "already connected" errors.
5. **Using `Baker` instead of `Agnostic_baker`** — `Baker` is protocol-specific and
   deprecated for most uses; prefer `Agnostic_baker`.
6. **Removing a top-level `let` binding without checking consumers** — run
   `grep -r <name> tezt/` first; other files may depend on it (e.g. `RPC_test.ml`
   depends on `Prevalidator.bake_empty_block`).

---

@tezt/tests/AGENTS.md
