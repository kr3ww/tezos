# Tezt CLAUDE.md

This file provides guidance to Claude Code when working with the Tezt test
framework.

## Overview

Tezt is the main integration test framework for Octez. It provides:

- Protocol-specific and protocol-independent tests
- Long-running performance regression tests
- Cloud-based distributed testing
- Event-driven test patterns (avoiding flaky timeouts)

## Running Tests

```bash
# Run all integration tests
make test-tezt

# Run with info logging
make test-tezt-i

# Run specific test file
dune exec tezt/tests/main.exe -- --file basic.ml

# Filter by tag
dune exec tezt/tests/main.exe -- node bake

# Exclude a tag (prefix with /)
dune exec tezt/tests/main.exe -- node /rpc

# Filter by title pattern (regex)
dune exec tezt/tests/main.exe -- --match "consensus_key"

# Exact title match
dune exec tezt/tests/main.exe -- --title "my exact test title"

# Run long tests (performance regression)
make test-long
dune exec tezt/long_tests/main.exe

# Run manual tests
dune exec tezt/manual_tests/main.exe

# Run self-tests (framework tests)
dune exec tezt/self_tests/main.exe

# List all tests without running
dune exec tezt/tests/main.exe -- --list

# List as TSV (for scripting)
dune exec tezt/tests/main.exe -- --list-tsv

# Run with specific protocol
dune exec tezt/tests/main.exe -- --match "alpha"
```

### Command-Line Reference

#### Test Execution

| Option | Description |
|--------|-------------|
| `--job-count N`, `-j N` | Run N tests in parallel (separate processes) |
| `--keep-going`, `-k` | Continue after test failure |
| `--retry COUNT` | Retry failing tests up to COUNT times |
| `--loop` | Restart tests until failure or Ctrl+C |
| `--loop-count N` | Run all tests N times then stop |
| `--global-timeout SECS` | Fail if entire suite exceeds SECS |
| `--test-timeout SECS` | Fail if single test exceeds SECS |
| `--seed SEED` | Force random seed for reproducibility |

#### Test Selection

| Option | Description |
|--------|-------------|
| `--file FILE`, `-f FILE` | Run tests from files ending with FILE |
| `--not-file FILE` | Exclude tests from files ending with FILE |
| `--title VALUE`, `-t VALUE` | Run tests with exact title VALUE |
| `--not-title VALUE` | Exclude tests with exact title VALUE |
| `--match REGEX`, `-m REGEX` | Run tests where "FILE: TITLE" matches REGEX |
| `--not-match REGEX` | Exclude tests matching REGEX |
| `--job INDEX/COUNT` | Split tests into COUNT jobs, run INDEX-th |
| `--skip N` | Skip first N tests |
| `--only N` | Run only first N tests |
| `TAG` | Select tests with tag (positional arg) |
| `/TAG` | Exclude tests with tag (negated) |

#### Logging

| Option | Description |
|--------|-------------|
| `--info`, `-i` | Info log level |
| `--verbose`, `-v` | Debug log level |
| `--quiet`, `-q` | Quiet log level |
| `--log-level LEVEL` | Set level: quiet, error, warn, report, info, debug |
| `--log-file FILE` | Also log to FILE |
| `--commands`, `-c` | Print commands for manual reproduction |
| `--color` / `--no-color` | Enable/disable colored output |
| `--log-buffer-size N` | Buffer last N messages before errors (default: 50) |

#### Reports and Records

| Option | Description |
|--------|-------------|
| `--list`, `-l` | List tests without running |
| `--list-tsv` | List as tab-separated values |
| `--time` | Show timing summary (use with `--from-record`) |
| `--record FILE` | Record results to FILE |
| `--from-record FILE` | Load previous results from FILE |
| `--record-mem-peak` | Include memory usage in records |
| `--junit FILE` | Output JUnit XML report |
| `--suggest-jobs` | Suggest job partitioning for CI |

#### Regression Tests

| Option | Description |
|--------|-------------|
| `--reset-regressions` | Regenerate expected outputs |
| `--on-unknown-regression-files MODE` | Handle unknown files: warn, ignore, fail, delete |

#### Temporary Files

| Option | Description |
|--------|-------------|
| `--keep-temp` | Keep temp files after tests |
| `--delete-temp` | Delete temp files (default) |
| `--delete-temp-if-success` | Delete only on success |

#### Resume Functionality

| Option | Description |
|--------|-------------|
| `--resume`, `-r` | Resume from previous run |
| `--resume-file FILE` | Specify resume file (default: tezt-resume.json) |

## Test Selection Language (TSL)

For complex test selection, use TSL expressions:

```bash
# Tests in bootstrap.ml OR tests with 'bake' tag but not 'rpc'
dune exec tezt/tests/main.exe -- 'file = bootstrap.ml || bake && /rpc'

# Negation
dune exec tezt/tests/main.exe -- 'not (some_tag || other_tag)'

# Regex matching on file
dune exec tezt/tests/main.exe -- 'file =~ ".*bootstrap.*"'

# Regex matching on title
dune exec tezt/tests/main.exe -- 'title =~ "consensus.*"'

# Exact file match (note: different from --file which matches suffix)
dune exec tezt/tests/main.exe -- 'file = tezt/tests/basic.ml'

# Combine multiple expressions (AND)
dune exec tezt/tests/main.exe -- 'layer1' 'file =~ baker'
```

### TSL Syntax

| Expression | Description |
|------------|-------------|
| `true` / `false` | Always true/false |
| `TAG` | Test has tag |
| `/TAG` | Test does not have tag |
| `not EXPR` | Negation |
| `EXPR && EXPR` | Conjunction |
| `EXPR \|\| EXPR` | Disjunction |
| `file = STRING` | Exact file path match |
| `file <> STRING` | File path not equal |
| `file =~ REGEX` | File matches regex |
| `file =~! REGEX` | File doesn't match regex |
| `title = STRING` | Exact title match |
| `title <> STRING` | Title not equal |
| `title =~ REGEX` | Title matches regex |
| `title =~! REGEX` | Title doesn't match regex |
| `(EXPR)` | Grouping |

**Precedence**: `not` > `&&` > `||`

**Quoting**: Strings need double quotes if they contain special characters.
Use `\"` and `\\` for escaping.

### Examples

```bash
# All node tests except RPC tests from specific files
dune exec tezt/tests/main.exe -- node /rpc --file bootstrap.ml --file sync.ml

# Tests with timing data
dune exec tezt/tests/main.exe -- --from-record records/ --list --time

# CI job partitioning
dune exec tezt/tests/main.exe -- --from-record records/ --job 1/3
dune exec tezt/tests/main.exe -- --from-record records/ --job 2/3
dune exec tezt/tests/main.exe -- --from-record records/ --job 3/3
```

## Directory Structure

### Test Suites

| Directory | Purpose | Entry Point |
|-----------|---------|-------------|
| `tests/` | Main integration tests | `tests/main.exe` |
| `long_tests/` | Performance regression tests | `long_tests/main.exe` |
| `manual_tests/` | Tests requiring manual setup | `manual_tests/main.exe` |
| `remote_tests/` | SSH/remote execution examples | `remote_tests/main.exe` |
| `self_tests/` | Framework self-tests | `self_tests/main.exe` |
| `vesting_contract_test/` | Long-running contract tests | `vesting_contract_test/main.exe` |

### Libraries

| Library | Purpose |
|---------|---------|
| `lib_tezos/` | High-level API for testing Octez (nodes, clients, daemons) |
| `lib_performance_regression/` | Long test framework with InfluxDB/Grafana integration |
| `lib_cloud/` | Cloud infrastructure (Terraform, GCloud, Docker) |
| `lib_alcotezt/` | Alcotest compatibility layer |
| `lib_qcheck/` | Property-based testing (QCheck) integration |
| `lib_tx_kernel/` | Transaction kernel utilities |
| `lib_wrapper/` | Expected output management |

### Supporting Infrastructure

| Directory | Purpose |
|-----------|---------|
| `records/` | Test duration records for CI load balancing |
| `stats/` | Test statistics analysis tools |
| `scripts/` | Utility scripts |
| `snoop/` | Gas benchmarking tools |

## Writing Tests

### Basic Test

```ocaml
let () =
  Test.register
    ~__FILE__
    ~title:"my test name"
    ~tags:["component"; "feature"]
  @@ fun () ->
    Log.info "Running test..." ;
    (* Test body using Lwt *)
    unit
```

### Protocol-Dependent Test

```ocaml
let register ~protocols =
  Protocol.register_test
    ~__FILE__
    ~title:"protocol-specific test"
    ~tags:["layer1"; "feature"]
    ~supports:Protocol.(From_protocol 022)
  @@ fun protocol ->
    let* node = Node.init [Synchronisation_threshold 0] in
    let* client = Client.init ~endpoint:(Node node) () in
    (* Use protocol parameter for protocol-specific logic *)
    unit

(* In main.ml: *)
let () = My_test.register ~protocols
```

### Regression Test

```ocaml
let () =
  Protocol.register_regression_test
    ~__FILE__
    ~title:"output regression test"
    ~tags:["regression"]
  @@ fun protocol ->
    (* Test that captures output for comparison *)
    let* output = some_operation () in
    Regression.capture output ;
    unit
```

### Long Test (Performance Regression)

```ocaml
let () =
  Long_test.register
    ~__FILE__
    ~title:"performance benchmark"
    ~tags:["performance"]
    ~team:"layer1"
    ~executors:[Long_test.x86_executor1]
    ~timeout:(Long_test.Hours 2)
  @@ fun () ->
    let* measurement = run_benchmark () in
    Long_test.measure
      ~measurement
      ~tags:["benchmark_name"]
      () ;
    unit
```

## Key Concepts

### Event-Driven Testing

Avoid timeouts and sleeps. Use event waits instead:

```ocaml
(* Bad - flaky *)
let* () = Lwt_unix.sleep 5.0 in

(* Good - event-driven *)
let* _ = Node.wait_for_level node 10 in

(* Good - wait for specific event *)
let* () = Node.wait_for node "node_chain_validator.v0" (fun _ -> Some ()) in
```

### Protocol Support Filtering

```ocaml
(* Run on all protocols *)
~supports:Protocol.All

(* From specific protocol onwards *)
~supports:Protocol.(From_protocol 022)

(* Only on specific protocol *)
~supports:Protocol.(At_protocol 024)

(* Until specific protocol *)
~supports:Protocol.(Until_protocol 023)
```

### Daemon Management

```ocaml
(* Create and start a node *)
let* node = Node.init [Synchronisation_threshold 0; Connections 1] in

(* Create client connected to node *)
let* client = Client.init ~endpoint:(Node node) () in

(* Start baker *)
let* baker = Baker.init ~protocol ~delegate node client in

(* Wait for node level *)
let* _ = Node.wait_for_level node 5 in

(* Terminate daemon *)
let* () = Node.terminate node in
```

### RPC Calls

```ocaml
(* Using Client.RPC *)
let* rights =
  Client.RPC.call client
  @@ RPC.get_chain_block_helper_baking_rights ()
in

(* Direct node RPC *)
let* head = Node.RPC.call node @@ RPC.get_chain_block () in

(* Parse JSON response *)
let level = JSON.(head |-> "header" |-> "level" |> as_int) in
```

### Assertions

```ocaml
(* Check equality *)
Check.((actual = expected) int ~error_msg:"expected %R, got %L") ;

(* Check with custom message *)
Check.((result = true) bool ~error_msg:"operation should succeed") ;

(* Check list membership *)
Check.(List.mem item list = true) bool ~error_msg:"item not found" ;
```

## Test Organization

### File Naming

- Component-focused: `baker_test.ml`, `consensus_key.ml`, `dal.ml`
- Feature-focused: `contract_opcodes.ml`, `proxy_server_test.ml`

### Tag Conventions

```ocaml
~tags:["team"; "component"; "feature"]

(* Examples *)
~tags:["layer1"; "baker"; "attestation"]
~tags:["etherlink"; "evm"; "sequencer"]
~tags:["dal"; "availability"]
```

### Special Tags

| Tag | Purpose |
|-----|---------|
| `ci_disabled` | Skip in CI |
| `slow` | Long-running test |
| `quick` | Fast test |
| `flaky` | Known flaky test |

### Test Registration in main.ml

```ocaml
(* tests/main.ml pattern *)
let () =
  (* Protocol-independent tests *)
  Basic.register () ;
  P2p.register () ;

  (* Protocol-dependent tests *)
  let protocols = Protocol.all in
  Baker_test.register ~protocols ;
  Consensus_key.register ~protocols ;

  (* Run all registered tests *)
  Test.run ()
```

## lib_tezos API Reference

### Node Module

```ocaml
Node.init : ?name:string -> Node.argument list -> Node.t Lwt.t
Node.run : Node.t -> unit Lwt.t
Node.terminate : Node.t -> unit Lwt.t
Node.wait_for_level : Node.t -> int -> int Lwt.t
Node.wait_for_ready : Node.t -> unit Lwt.t
Node.RPC.call : Node.t -> 'a RPC.t -> 'a Lwt.t
```

### Client Module

```ocaml
Client.init : ?endpoint:endpoint -> unit -> Client.t Lwt.t
Client.bake_for : ?keys:string list -> Client.t -> unit Lwt.t
Client.transfer : amount:Tez.t -> giver:string -> receiver:string -> Client.t -> unit Lwt.t
Client.originate_contract : alias:string -> prg:string -> Client.t -> string Lwt.t
Client.RPC.call : Client.t -> 'a RPC.t -> 'a Lwt.t
```

### Baker Module

```ocaml
Baker.init : protocol:Protocol.t -> delegate:string -> Node.t -> Client.t -> Baker.t Lwt.t
Baker.terminate : Baker.t -> unit Lwt.t
Baker.wait_for_ready : Baker.t -> unit Lwt.t
```

### Process Module

```ocaml
Process.spawn : ?name:string -> string -> string list -> Process.t
Process.check : Process.t -> unit Lwt.t
Process.check_and_read_stdout : Process.t -> string Lwt.t
Process.check_and_read_stderr : Process.t -> string Lwt.t
```

## Cloud Testing

Cloud tests in `tests/cloud/` support distributed multi-node scenarios:

```bash
# Run basic cloud test locally
dune exec tezt/tests/cloud/main.exe -- BASIC simple --localhost

# Run DAL cloud test with monitoring
dune exec tezt/tests/cloud/main.exe -- DAL --localhost --prometheus
```

Key modules:
- `layer1.ml` - L1 network scenarios
- `dal.ml` - Data Availability Layer tests
- `etherlink.ml` - Etherlink (EVM L2) tests
- `tezlink.ml` - TezLink integration

## Expected Outputs

Regression tests compare output against `expected/` directories:

```
tezt/tests/expected/
tezt/manual_tests/expected/
```

To update expected outputs after intentional changes:
```bash
dune exec tezt/tests/main.exe -- --reset-regressions --file my_test.ml
```

## Test Records (CI Load Balancing)

The `records/` directory contains JSON files tracking test durations for CI
parallelization:

```bash
# Update records from CI pipeline
dune exec scripts/ci/update_records/update.exe -- -i --from PIPELINE_ID
```

Record format:
```json
{
  "file": "path/to/test.ml",
  "title": "test title",
  "tags": ["tag1", "tag2"],
  "successful_runs": {"total_time": 1234, "count": 10}
}
```

## TESTOWNERS.json

Maps tests to product teams:

```json
{
  "layer1": {
    "tags": ["protocol", "layer1"],
    "path_patterns": ["^src/proto_.*/lib_protocol/"]
  }
}
```

Query test ownership:
```bash
# Tests for a product
scripts/tests_of_product.sh layer1

# Products for a test
scripts/tests_of_product.sh --reverse 'tag || file =~ pattern'
```

## Snoop (Gas Benchmarking)

The `snoop/` directory contains gas cost measurement tools:

```bash
# Run benchmarks
dune exec tezt/snoop/main.exe -- perform-benchmarks

# Generate gas cost code
dune exec tezt/snoop/main.exe -- perform-codegen
```

## Common Patterns

### Setup Node with Client

```ocaml
let* node, client =
  Client.init_with_protocol
    ~protocol
    `Client
    ~timestamp:Now
    ()
in
```

### Multiple Nodes

```ocaml
let* node1 = Node.init [Connections 1] in
let* node2 = Node.init [Connections 1] in
let* client1 = Client.init ~endpoint:(Node node1) () in
let* () = Client.Admin.connect_address client1 ~peer:node2 in
```

### Wait for Synchronization

```ocaml
let* _ = Node.wait_for_level node1 target_level in
let* _ = Node.wait_for_level node2 target_level in
```

### Contract Interaction

```ocaml
let* contract_address =
  Client.originate_contract
    ~alias:"my_contract"
    ~amount:Tez.zero
    ~src:"bootstrap1"
    ~prg:"file:contract.tz"
    ~init:"Unit"
    ~burn_cap:Tez.one
    client
in
let* () =
  Client.transfer
    ~amount:Tez.one
    ~giver:"bootstrap1"
    ~receiver:contract_address
    ~arg:"Unit"
    client
in
```

## Debugging Tips

1. **Use `--info` or `--verbose`** for detailed logging
2. **Use `--match`** to isolate failing tests
3. **Use `--commands`** to see exact commands for manual reproduction
4. **Use `--keep-temp`** to preserve temporary files for inspection
5. **Use `--retry N`** to detect flaky tests
6. **Use `--loop`** to reproduce non-deterministic failures
7. **Use `--seed SEED`** to reproduce random test failures
8. **Check `expected/`** directories for regression mismatches
9. **Use `Log.info`** liberally during development
10. **Check node logs** with `Node.log_file node`
11. **Use `--log-file FILE`** to capture full logs while running
12. **Use `--resume`** to skip already-passed tests when debugging
