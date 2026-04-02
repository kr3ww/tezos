---
title: "Gas System"
last-updated: 2026-04-01
status: draft
---

# Gas System

Gas is the mechanism for metering computational resources in the protocol. Every operation has a gas limit; exceeding it causes the operation to fail.

## Gas Representation

**Key file**: `gas_limit_repr.ml`

```ocaml
type t =
  | Unaccounted    (* no gas tracking, used during consensus operations *)
  | Limited of { remaining : Arith.fp }  (* remaining gas budget *)
```

### Fixed-Point Arithmetic

Gas uses **1000x internal scaling** (3 decimal places):

- 1 gas unit = 1000 internal units
- This allows fractional costs (e.g., 0.1 gas for cheap operations)
- All arithmetic uses `Saturation_repr` (overflow-safe saturating integers)

```ocaml
let scaling_factor = 1000  (* 1 gas = 1000 milligas *)
```

The `Arith` module provides two phantom-typed arithmetic types:
- `Arith.fp` — fixed-point (raw internal units)
- `Arith.integral` — whole gas units (automatically scaled by 1000)

### Base Costs

```ocaml
let allocation_weight = 2      (* 2 milligas = 0.002 gas *)
let step_weight = 1            (* 1 milligas = 0.001 gas *)
let read_base_weight = 100     (* 0.1 gas base for reads *)
let write_base_weight = 160    (* 0.16 gas base for writes *)
let byte_read_weight = 10      (* per byte read *)
let byte_written_weight = 15   (* per byte written *)
```

Cost constructors combine base + variable costs:
```ocaml
let alloc_cost n = S.scale_fast allocation_weight n
let read_bytes_cost n = add read_base_weight (S.scale_fast byte_read_weight n)
let write_bytes_cost n = add write_base_weight (S.scale_fast byte_written_weight n)
```

## Gas Limits

Two levels of gas limits:

1. **Per-operation limit** (`hard_gas_limit_per_operation`): Maximum gas for a single manager operation
2. **Per-block limit** (`hard_gas_limit_per_block`): Maximum total gas for all operations in a block

These are protocol constants defined in `Constants_parametric_repr`.

## Gas Monad

**Key file**: `gas_monad.ml`

The gas monad threads gas consumption through computations:

```ocaml
type ('a, 'trace) t =
  Local_gas_counter.local_gas_counter ->
    (('a, 'trace) result * Local_gas_counter.local_gas_counter) option
```

- Outer `option`: `None` = gas exhausted
- Inner `result`: `Ok` / `Error` for domain-specific errors

Usage pattern:
```ocaml
let open Gas_monad in
let* x = consume_gas cost_of_operation in
let* y = do_something x in
return y
```

The `run` function extracts the result with an updated context:
```ocaml
val run : context -> ('a, 'trace) t -> (('a, 'trace) result * context) tzresult
```

## Cost Model Files

Gas costs are defined in specialized modules:

| Module | What it costs |
|--------|--------------|
| `michelson_v1_gas_costs.ml` | Michelson instruction execution |
| `michelson_v1_gas_costs_generated.ml` | Auto-generated from benchmarks |
| `storage_costs.ml` | Context read/write operations |
| `script_repr_costs.ml` | Script encoding/decoding |
| `dal_costs.ml` | DAL operations |
| `sc_rollup_costs.ml` | Smart rollup operations |
| `ticket_costs.ml` | Ticket operations |
| `skip_list_costs.ml` | Skip list operations |
| `global_constants_costs.ml` | Global constant expansion |
| `operation_costs.ml` | Operation validation |

### Auto-Generated Costs

Files ending in `*_costs_generated.ml` are produced by benchmarks using `octez-snoop`. They contain empirical cost functions fitted to measured data. **Do not edit these files by hand** — regenerate via the benchmark framework.

Cost functions are typically parameterized by data size:
```ocaml
(* Example from script_repr_costs_generated.ml *)
let cost_DECODING_MICHELINE ~nodes ~z_bytes ~string_bytes =
  (* polynomial function of input sizes *)
```

## Gas Consumption Pattern

In the protocol code, gas is consumed via:

```ocaml
(* In Lwt_result_syntax context *)
let* ctxt = Gas.consume ctxt (cost_of_something size) in
...
```

The `Gas.consume` function:
1. Checks if gas tracking is active (`Limited` vs `Unaccounted`)
2. Subtracts the cost from remaining gas
3. Returns `Operation_quota_exceeded` error if insufficient gas
4. Returns updated context with decremented gas counter

## Local Gas Counter Optimization

For performance in tight loops (Michelson interpreter), the protocol uses a **local gas counter** that avoids threading through the full context:

```ocaml
(* local_gas_counter.ml *)
type local_gas_counter = int
```

The interpreter extracts the gas counter from context, runs with a local integer, then writes it back. This avoids allocating a new context record for every instruction.

## See Also

- [Michelson](../michelson/script-system.md) — Primary consumer of gas
- [Storage System](../storage/storage-system.md) — Storage operations consume gas
- [Development Workflow](../development-workflow.md) — Running benchmarks
