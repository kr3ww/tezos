# tezt/tests — Practical Recipes for Writing Tests

Operation injection, key management, block inspection, and lookup shortcuts.
Bootstrap patterns (node setup, baking, multi-node) are in `tezt/AGENTS.md`.

Do not read `bls_signature.ml`, `companion_key.ml`, `manager_operations.ml`,
or other existing test files to find an API — those files use the same
wrappers documented here.

---

## Where to look for APIs — do not read `.ml` files directly

| What you need | Read this, not that |
|---|---|
| `Client` functions | `tezt/lib_tezos/client.mli` (not `client.ml` — 5000+ lines) |
| Manager operations | `tezt/lib_tezos/operation_core.mli` (not `operation_core.ml`) |
| RPC wrappers | `tezt/lib_tezos/RPC.mli` or grep `val get_chain` in `RPC.ml` |
| Account fields | `tezt/lib_tezos/account.mli` |
| Block/receipt JSON | See "Inspecting blocks" section below — do not read receipt files |

**Before writing any code**, grep for the `val` declaration of each function
you plan to use in the relevant `.mli` and read its docstring. Docstrings
contain critical constraints (required parameter values, gas limits, format
requirements, JSON structure) that are not visible from the type signature.

The three `.mli` files that cover almost all test needs:
- `tezt/lib_tezos/client.mli` — key generation, transfers, baking, BLS proofs
- `tezt/lib_tezos/operation_core.mli` — manager operations (reveal, inject, etc.)
- `tezt/lib_tezos/RPC.mli` — block fetching and operation result inspection

```
Grep "val reveal" tezt/lib_tezos/operation_core.mli
Grep "val gen_and_show_keys" tezt/lib_tezos/client.mli
Grep "val get_chain_block" tezt/lib_tezos/RPC.mli
```

Use `Grep` with a specific `val <name>` pattern rather than reading the whole file.

---

## Key generation

```ocaml
(* Returns Account.key = { alias; public_key_hash; public_key; secret_key } *)
let* key = Client.gen_and_show_keys ~alias:"my_key" client
(* With a specific signature scheme: *)
let* key = Client.gen_and_show_keys ~alias:"my_key" ~sig_alg:"bls" client
(* sig_alg: "ed25519" | "secp256k1" | "p256" | "bls"  (default: ed25519) *)
(* "bls" produces a tz4 address *)
```

Bootstrap keys are available without generation:
```ocaml
Constant.bootstrap1  (* alias="bootstrap1", has funds *)
Constant.bootstrap2  (* ... bootstrap5 *)
(* Fields: .alias  .public_key_hash  .public_key  .secret_key *)
```

---

## Transferring funds

```ocaml
let* () =
  Client.transfer
    ~amount:(Tez.of_int 100)
    ~burn_cap:(Tez.of_int 1)   (* required when funding a fresh/unknown address *)
    ~giver:Constant.bootstrap1.alias
    ~receiver:key.public_key_hash
    client
in
let* () = Client.bake_for_and_wait ~keys:[Constant.bootstrap1.alias] client in
```

`~burn_cap` is required when the receiver address has never appeared on-chain.
Omit it for already-known contracts.

---

## Manager operations (Operation.Manager)

Use `Operation.Manager` to forge and inject manager operations (reveal,
transfer, delegation, origination, smart rollup operations, etc.) with precise
control over fees, gas, and counters.

```ocaml
let module M = Operation.Manager in

(* Single operation *)
let* (`OpHash oph) =
  M.inject
    [M.make ~source:my_key @@ M.transfer ~dest:Constant.bootstrap2 ~amount:100 ()]
    client

(* Batch of operations from the same source *)
let* (`OpHash oph) =
  M.inject
    [ M.make ~source:my_key @@ M.transfer ~dest:Constant.bootstrap2 ~amount:10 ()
    ; M.make ~source:my_key @@ M.transfer ~dest:Constant.bootstrap3 ~amount:20 () ]
    client

(* Per-operation overrides *)
M.make
  ~source:my_key   (* Account.key — who signs *)
  ~gas_limit:N     (* override gas limit — see operation_core.mli for per-operation requirements *)
  ~fee:1000        (* override fee in mutez *)
  ~counter:42      (* override counter (dangerous — usually omit) *)
  @@ <manager_content>
```

### Common manager contents

```ocaml
M.transfer ~dest:Constant.bootstrap2 ~amount:100 ()
M.reveal my_key ()
M.delegation ~delegate:Constant.bootstrap1.alias ()
M.origination ~code:[...] ~storage:[...] ()
```

See `tezt/lib_tezos/operation_core.mli` for the full list and per-operation
parameter details (required `~proof` for BLS reveals, gas requirements, etc.).

### Injecting with expected failure

By default `M.inject` raises if the node rejects the operation. To allow
mempool-level failures:
```ocaml
let* (`OpHash oph) =
  M.inject ~force:true [...] client
```

---

## Inspecting blocks and operation results

```ocaml
(* Fetch current head as JSON *)
let* block = Client.RPC.call client @@ RPC.get_chain_block () in

(* Four validation passes — index into operations array: *)
(*   0: consensus  1: voting  2: anonymous  3: manager  *)
let manager_ops = JSON.(block |-> "operations" |=> 3 |> as_list) in

(* Find a specific operation by hash *)
let op =
  List.find_opt
    (fun op -> oph = JSON.(op |-> "hash" |> as_string))
    manager_ops
in

(* Read the result status of the first content *)
let status =
  JSON.(op |-> "contents" |=> 0
        |-> "metadata" |-> "operation_result" |-> "status"
        |> as_string)
in
(* Possible values: "applied" | "failed" | "backtracked" | "skipped" *)

(* Assert with a readable error message *)
Check.(status = "applied") Check.string
  ~error_msg:"Expected 'applied', got '%L'"
```

For internal results (e.g. inside a batch or smart contract call):
```ocaml
JSON.(op |-> "contents" |=> 0
      |-> "metadata" |-> "internal_operation_results" |=> 0
      |-> "result" |-> "status" |> as_string)
```

---

## Checking balances

```ocaml
let* balance =
  Client.RPC.call client
  @@ RPC.get_chain_block_context_contract_balance
       ~id:key.public_key_hash ()
in
let mutez = JSON.as_int balance in
Check.(mutez = 100_000_000) Check.int
  ~error_msg:"Expected 100tz, got %L mutez"
```

---

## Useful Log calls

```ocaml
Log.info "Injected operation: %s" oph ;
Log.debug "Balance is %d mutez" balance ;
```

---

## Test runtime budget and timeouts

Individual Tezt integration tests should complete in **under 5 minutes**.
Standard `Protocol.register_test` has no built-in `~timeout` parameter
(`~timeout` only exists on `Protocol.register_long_test`). To prevent a
buggy implementation from hanging the runner indefinitely, wrap blocking
promises with `Lwt.pick`:

```ocaml
(* Fail with a clear message if an operation takes more than 60 seconds *)
let with_timeout ?(seconds = 60.) msg promise =
  Lwt.pick
    [ promise
    ; (let* () = Lwt_unix.sleep seconds in
       Test.fail "Timeout after %.0fs: %s" seconds msg) ]

(* Usage *)
let* result =
  with_timeout "waiting for level 5" @@ Node.wait_for_level node 5
in
```

A test that exceeds its timeout is reported as a clear failure rather than
a silent hang.

Common ways to stay within budget:

- Use manual baking (`Client.bake_for_and_wait`) rather than the agnostic baker
  when you only need a few blocks — it is instant.
- Keep `blocks_per_cycle` small (e.g. `4`) if you need cycles.
- Set `minimal_block_delay` and `delay_increment_per_round` to `1` if using
  the agnostic baker.
- Avoid polling loops with fixed sleeps; use `Node.wait_for_level` or
  `Daemon.wait_for` instead.

---

## Updating an existing test file

**Step 0 — cross-file safety check (do this before any edit):**
For every top-level `let` binding you plan to remove, run
`grep -r <name> tezt/` first. Other test files may depend on it and will
break silently at build time.

**Step 1 — read the current API, not the test file:**
Read `operation_core.mli`, `client.mli`, and `RPC.mli` in `tezt/lib_tezos/`.
These define what single-call helpers exist today. Do NOT read the target
`.ml` file yet — reading the API first tells you what "modern" looks like.

**Step 2 — identify the most repeated outdated pattern:**
Do NOT read the target file in full at any point — even if it is short.
Use grep only. Reading the whole file invites scope creep regardless of file size.

Grep the target file for signs of boilerplate that a helper now abstracts:
- Multi-step sequences replaced by a single call (e.g. fetch-then-use patterns)
- Raw `Client.RPC.call @@ RPC.<endpoint>` calls where a typed wrapper exists
- Verbose construction + injection where a convenience function now does both
- Module-qualified calls to lower-level primitives where a higher-level
  function in the same module now covers the use case

Use `grep -c <pattern> <file>` to count occurrences. Pick the pattern with
the highest count — that is your target.

**Step 3 — replace and stop:**
Replace all occurrences of the chosen pattern. Run
`dune build tezt/tests/main.exe`. As soon as the build succeeds, stop
immediately — do not make further changes regardless of what else you notice.
One pattern per session.

Do **not** make unrelated changes (dead code removal, license header updates,
formatting) even if they seem obviously correct.

---

## What NOT to do

- Do **not** read `tezt/lib_tezos/client.ml` in full — use `client.mli`.
- Do **not** read `tezt/lib_tezos/operation_core.ml` — use `operation_core.mli`.
- Do **not** read manifest/ files — dune/opam are auto-generated; new
  `.ml` files in `tezt/tests/` are picked up automatically.
- Do **not** read protocol source (`src/proto_*/`) to understand operation
  semantics for testing purposes — the lib_tezos wrappers are sufficient.
