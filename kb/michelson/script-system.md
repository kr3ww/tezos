---
title: "Michelson & Script System"
last-updated: 2026-04-01
status: draft
---

# Michelson & Script System

Michelson is Tezos's native smart contract language — a strongly-typed, stack-based language designed for formal verification. The protocol implements Michelson through a multi-layer pipeline: parsing, type-checking, and interpretation.

## Pipeline Overview

```
On-chain storage (bytes)
  │
  ▼ Data_encoding.Binary.of_bytes
Micheline AST (untyped)           ← script_repr.ml
  │
  ▼ Script_ir_translator.parse_*
Typed IR (script_typed_ir.ml)     ← type-checked, GADTs
  │
  ▼ Script_interpreter.step
Execution (stack machine)         ← gas-metered
```

## Layer 1: Micheline (Untyped AST)

**Key file**: `script_repr.ml`

Scripts are stored as Micheline trees — a generic S-expression format:

```ocaml
type expr = Michelson_v1_primitives.prim Micheline.canonical

type t = {
  code : lazy_expr;     (* contract code *)
  storage : lazy_expr;  (* contract storage *)
}

type lazy_expr = expr Data_encoding.lazy_t
```

- `lazy_expr` defers deserialization — bytes on disk are only parsed when accessed
- This is critical for performance: big maps and unused scripts stay as bytes

### Michelson Primitives

**Key file**: `michelson_v1_primitives.ml`

The `prim` type has 200+ variants covering:

| Category | Prefix | Examples |
|----------|--------|---------|
| Keywords | `K_` | `K_parameter`, `K_storage`, `K_code` |
| Types | `T_` | `T_int`, `T_string`, `T_pair`, `T_lambda`, `T_big_map` |
| Instructions | `I_` | `I_ADD`, `I_TRANSFER_TOKENS`, `I_IF_LEFT`, `I_DIP` |
| Data constructors | `D_` | `D_Pair`, `D_Some`, `D_None`, `D_Left`, `D_Right` |

## Layer 2: Typed IR (Type-Checked)

**Key file**: `script_typed_ir.mli`

After type-checking, Micheline is converted to a **GADT-based typed intermediate representation**:

```ocaml
(* Phantom-typed stack representation *)
type ('a, 'b) stack_ty =
  | Item_t : 'a ty * ('b, 'c) stack_ty -> ('a * ('b * 'c)) stack_ty
  | Bot_t : (empty_cell, empty_cell) stack_ty

(* Typed instructions *)
type ('before, 'after) instr =
  | Add_intint : ((n num * (n num * 'rest)), (n num * 'rest)) instr
  | Transfer_tokens : (('param * (Tez.t * (('param, _) typed_contract * 'rest))),
                       (operation * 'rest)) instr
  | ...
```

The type system ensures at compile time that:
- Instructions receive correctly-typed inputs
- Stack types match between consecutive instructions
- Contract entrypoints have compatible parameter types

### Step Constants

The interpreter carries constants available to running contracts:

```ocaml
type step_constants = {
  sender : Destination.t;       (* SENDER instruction *)
  payer : public_key_hash;      (* SOURCE instruction *)
  self : Contract_hash.t;       (* SELF / SELF_ADDRESS *)
  amount : Tez.t;               (* AMOUNT instruction *)
  balance : Tez.t;              (* BALANCE instruction *)
  chain_id : Chain_id.t;        (* CHAIN_ID instruction *)
  now : Script_timestamp.t;     (* NOW instruction *)
  level : n num;                (* LEVEL instruction *)
}
```

## Layer 3: Type-Checking

**Key file**: `script_ir_translator.ml` (~6200 lines — largest file in the protocol)

Type-checking transforms Micheline → Typed IR. Key functions:

- `parse_ty` — Parse a Micheline type expression into a typed representation
- `parse_data` — Parse a Micheline value against an expected type
- `parse_instr` — Parse a Micheline instruction, inferring stack effects
- `parse_toplevel` — Parse a full contract (parameter, storage, code)

Type-checking consumes gas (prevents DoS via complex type expressions).

**Error handling**: `script_tc_errors.ml` defines all type-checking errors (type mismatch, undefined entrypoint, etc.).

## Layer 4: Interpretation

**Key file**: `script_interpreter.ml` (~2000 lines)

The interpreter is a tail-recursive step function that processes typed instructions:

```
step : ... -> ('a, 'b) instr -> 'a stack -> ('b stack) result
```

**Performance optimization**: Uses a `local_gas_counter` (plain `int`) instead of threading through the full context for every instruction. Gas is extracted from context at entry, decremented locally, and written back at exit.

### Key execution operations:

| Instruction | Effect |
|-------------|--------|
| `TRANSFER_TOKENS` | Creates an internal transfer operation |
| `CREATE_CONTRACT` | Originates a new contract |
| `SET_DELEGATE` | Sets delegation for the contract |
| `EMIT` | Emits an event |
| `VIEW` | Calls an on-chain view (re-enters interpreter with modified step_constants) |

## Supporting Modules

### Collection Types
- `script_map.ml` — Michelson maps (ordered, in-memory)
- `script_set.ml` — Michelson sets (ordered, in-memory)
- `script_big_map.ml` — Big maps (lazily loaded from context)
- `script_list.ml` — Michelson lists

### Scalar Types
- `script_int.ml` — Arbitrary-precision integers (`Z.t` wrapper)
- `script_string.ml` — Validated Michelson strings
- `script_bytes.ml` — Byte sequences
- `script_timestamp.ml` — Timestamps

### Tickets
- `ticket_token.ml` — Ticket token type (ticketer + content type + content)
- `ticket_scanner.ml` — Scan values for tickets
- `ticket_accounting.ml` — Track ticket creation/destruction
- `ticket_transfer.ml` — Transfer tickets between contracts

### Caching
- `script_cache.ml` — LRU cache for parsed/type-checked scripts, avoiding redundant parsing

### Gas Costs
- `michelson_v1_gas.ml` — Instruction-level gas costs
- `michelson_v1_gas_costs_generated.ml` — Auto-generated from benchmarks
- `gas_comparable_input_size.ml`, `gas_input_size.ml` — Size computations for cost models

## See Also

- [Gas System](../economic/gas.md) — How gas metering works
- [Operation Types](../operations/operation-types.md) — Transaction and origination operations
- [Storage System](../storage/storage-system.md) — How scripts and big maps are stored
