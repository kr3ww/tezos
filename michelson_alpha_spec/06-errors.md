# Errors and their JSON presentation

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document enumerates **every Michelson-related error** the protocol can
raise, the **exact condition** that triggers each one, and the **JSON shape**
in which it is presented to the outside world (RPCs, operation receipts, the
`run_script`/`typecheck` mock RPCs, etc.). Per the spec scope decision, only
the **JSON** presentation of errors is described; the binary error encoding is
out of scope.

Cross-references: instruction semantics are in
[`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md); gas accounting and the gas
errors are in [`./05-gas-model.md`](./05-gas-model.md); the numeric limits whose
violation triggers many of these errors are in [`./07-limits.md`](./07-limits.md).

All source citations are given as `path:line`, relative to
`src/proto_alpha/lib_protocol` unless the path is absolute.

---

## 1. The error framework, as observable from outside

### 1.1 What an error is

Every protocol error is a value of the open variant type `error` (declared with
`type error += ...`). Each error is **registered** exactly once via
`register_error_kind`, which associates with it:

- a **category** — one of `` `Permanent ``, `` `Temporary ``, `` `Branch ``,
  `` `Outdated `` (Michelson uses only the first three);
- an **`id`** string (the *short* id, e.g. `"michelson_v1.script_rejected"`);
- a **`title`** (short human label);
- a **`description`** (one sentence);
- a **`data_encoding`** describing the error's payload fields.

The category strings, the id prefix, and the JSON object layout are all fixed by
the protocol-environment machinery, not by the individual error registration.

### 1.2 The `id` prefix

Inside `register_error_kind`, the registered id is `Prefix.id ^ short_id`
(`/home/cue/git/tezos/src/lib_error_monad/core_maker.ml:225`). For an economic
protocol the prefix is computed as
`Format.asprintf "proto.%s." Param.name`
(`/home/cue/git/tezos/src/lib_protocol_environment/environment_V10.ml:651`),
and for this protocol `Param.name = "alpha"`.

> **Verified id prefix: `proto.alpha.`**

So an error declared with `~id:"michelson_v1.script_rejected"` is exposed in
JSON with the full id `proto.alpha.michelson_v1.script_rejected`. In the tables
below the **id** column gives the *short* id as written in the source; prepend
`proto.alpha.` to obtain the id seen in JSON.

### 1.3 The `kind` field and the category strings

The category is rendered to JSON as a string by `string_of_category`
(`/home/cue/git/tezos/src/lib_protocol_environment/environment_V10.ml:663`):

| OCaml category | JSON `"kind"` string |
|----------------|----------------------|
| `` `Permanent `` | `"permanent"` |
| `` `Temporary `` | `"temporary"` |
| `` `Branch ``    | `"branch"` |
| `` `Outdated ``  | `"outdated"` |

> **Verified `kind` strings**: `"permanent"`, `"temporary"`, `"branch"`,
> `"outdated"`.

### 1.4 The JSON object shape of a single error

Every registered error is encoded as a JSON **object** that merges two parts
(`/home/cue/git/tezos/src/lib_error_monad/core_maker.ml:263`):

1. a header object `{"kind": <category-string>, "id": <full-id>}` — both are
   JSON `constant`s, i.e. they are fixed for a given error and serve as the
   discriminant;
2. the error's own payload, which **must be a JSON object** (the registration
   `invalid_arg`s at startup if the payload encoding is not an object —
   `core_maker.ml:265`). Errors with no payload use `Data_encoding.empty` /
   `unit`, which contributes no extra fields.

Thus a single error always looks like:

```json
{ "kind": "permanent",
  "id": "proto.alpha.michelson_v1.invalid_arity",
  "location": 12,
  "primitive_name": "PAIR",
  "expected_arity": 2,
  "wrong_arity": 3 }
```

Notes on field JSON types used throughout the tables below:

- a **`location`** (`Script.location`) is a JSON **integer** (the Micheline node
  index);
- an **`expr`** field (`Script.expr_encoding`) is a JSON **Micheline value**
  (object/array per the generic Micheline JSON), used for both types and values;
- a **`prim`** field (`Script.prim_encoding`) is a JSON **string** (the
  primitive name);
- a **stack type** (`stack_ty_enc`) is a JSON **array of expr**;
- `int8`/`int16`/`int31`/`uint16` are JSON **integers**; `z` is a JSON
  **string-or-integer** big integer.

### 1.5 Traces: the JSON array and its ordering

Errors are not returned alone but as a **trace**, which is a *list* of errors
(`/home/cue/git/tezos/src/lib_error_monad/TzTrace.ml:27`). The trace is encoded
as a JSON **array** of error objects
(`TzTrace.ml:57`: `encoding e = Data_encoding.list e`).

Context is added with `trace`/`record_trace`, which **cons** the new contextual
error onto the front of the list
(`/home/cue/git/tezos/src/lib_error_monad/monad_maker.ml:239,245`,
`TzTrace.ml:31`: `cons err trace = err :: trace`). Therefore:

> **Verified ordering**: the JSON array is **outermost-first / innermost-last**.
> The most contextual (toplevel) error is the **first** array element; the
> original, most specific error is the **last** element.

Concretely, when a contract fails with `FAILWITH`, the array typically reads:

```json
[ { "kind": "temporary", "id": "proto.alpha.michelson_v1.runtime_error", ... },
  { "kind": "temporary", "id": "proto.alpha.michelson_v1.script_rejected", ... } ]
```

— `runtime_error` (the wrapper added by `trace (Runtime_contract_error …)` at
`script_interpreter.ml:1874`) first, then the actual `script_rejected`
(`Reject`) last. Many typechecking errors follow the same idiom: a toplevel
`ill_typed_data` / `ill_formed_type` / `ill_typed_contract` first, followed by
one or more increasingly specific errors. The descriptions in the source
explicitly note errors that are "always followed by more precise errors" or
"always accompanied by a more precise one".

A whole protocol error, when surfaced at the shell level, is additionally
wrapped in an `Ecoproto_error` whose own id is `proto.alpha.wrapper`
(`environment_V10.ml:766`); this is the generic wrapper and not a Michelson
error.

---

## 2. The user-facing runtime errors (interpreter)

Defined in `script_interpreter_errors.ml` (registrations at
`script_interpreter_errors.ml:23`) plus the gas/arith errors raised from the
interpreter. These are the errors a *successfully typechecked* script can still
produce at run time.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload fields |
|---|---|---|---|---|---|
| `Reject (loc, v, trace)` | `michelson_v1.script_rejected` | temporary | Script failed | A `FAILWITH` instruction was executed; the popped value `v` is the failure value, `loc` its location. Raised at `script_interpreter.ml:430`; the value is first unparsed (`Optimized`) — see `Cannot_serialize_failure`. | `location` (int), `with` (expr — the failure value), `trace` (optional array of `{location:int, gas:string, stack:[expr]}`, present only under tracing/`run_script` with logging) |
| `Overflow (loc, trace)` | `michelson_v1.script_overflow` | temporary | Script failed (overflow error) | An arithmetic overflow detected at run time: `MUL` on `mutez`×`nat`/`nat`×`mutez` when the `nat` does not fit in `int64` (`script_interpreter.ml:371,384`), `LSL`/`LSR` on `nat` when the shift amount > 256 (`:396,406`), `LSL` on `bytes` overflow (`:416`). | `location` (int), `trace` (optional, same shape as above) |
| `Runtime_contract_error contract` | `michelson_v1.runtime_error` | temporary | Script runtime error | Toplevel wrapper added around all runtime failures of a given contract during `execute` (`script_interpreter.ml:1874,1880`). Carries the originated contract hash. Always the outermost element of a runtime-failure trace. | `contract_handle` (string — KT1 address), `contract_code` (constant `"Deprecated"`) |
| `Bad_contract_parameter contract` | `michelson_v1.bad_contract_parameter` | permanent | Contract supplied an invalid parameter | The parameter supplied to a contract does not match its parameter type / entrypoint, or a non-unit parameter was passed where none is accepted. Wrapped around parameter parsing (`script_interpreter.ml:1856,1860`). | `contract` (string — address) |
| `Cannot_serialize_failure` | `michelson_v1.cannot_serialize_failure` | temporary | Not enough gas to serialize argument of FAILWITH | While serializing the `FAILWITH` argument (to put it in `Reject`), gas ran out. Added as context via `trace Cannot_serialize_failure …` at `script_interpreter.ml:427`. | *(none)* |
| `Cannot_serialize_storage` | `michelson_v1.cannot_serialize_storage` | temporary | Not enough gas to serialize execution storage | The contract's resulting storage was too big to serialize within the remaining gas after successful execution. | *(none)* |
| `Michelson_too_many_recursive_calls` | *(unregistered)* | — | — | Declared (`script_interpreter_errors.ml:21`, `.mli:25`) but **never registered and never raised** in the pinned tree. It has no `id`, `kind`, title or JSON encoding. Listed for completeness. | n/a |

### 2.1 `mutez` (Tez) overflow / underflow / division

`mutez` arithmetic that is *not* guarded by the `Overflow` path above goes
through the `Tez` module, whose errors are registered in `tez_repr.ml:214`
with id prefix `tez` (so full ids `proto.alpha.tez.*`). These surface from
Michelson `ADD`/`SUB`/`MUL` on `mutez`:

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Addition_overflow (a,b)` | `tez.addition_overflow` | temporary | Overflowing mutez addition | `ADD` on two `mutez` exceeds `2^63-1` (`x +? y`). | `amounts` (array `[mutez,mutez]`, each a string) |
| `Subtraction_underflow (a,b)` | `tez.subtraction_underflow` | temporary | Underflowing mutez subtraction | `SUB_MUTEZ` is total (returns `option`, no error); plain `mutez` subtraction `x -? y` with `y > x` underflows. | `amounts` (array `[mutez,mutez]`) |
| `Multiplication_overflow (a,b)` | `tez.multiplication_overflow` | temporary | Overflowing mutez multiplication | `MUL` on `mutez`×`nat` where the product exceeds `2^63-1` (the `nat` fit the `int64` check, so this is the product overflow `x *? y`). | `amount` (string mutez), `multiplicator` (z) |
| `Negative_multiplicator (a,b)` | `tez.negative_multiplicator` | temporary | Negative mutez multiplicator | Internal: multiplication by a negative integer. Not reachable from Michelson `MUL` (operand is `nat`). | `amount`, `multiplicator` (z) |
| `Invalid_divisor (a,b)` | `tez.invalid_divisor` | temporary | Invalid mutez divisor | Internal: division by a non-positive integer. Not reachable from Michelson `EDIV` (see below). | `amount`, `divisor` (z) |

> **Division by zero is not an error.** Michelson `EDIV` (all variants:
> `nat/nat`, `int/int`, `mutez/nat`, `mutez/mutez`) and `EDIV` of `mutez`
> return an `option` and yield `None` when the divisor is `0`; no error is
> raised. Likewise `SUB_MUTEZ` returns `None` on underflow. This is part of the
> instruction semantics in [`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md), not
> an error.

---

## 3. Gas errors

Raised from gas accounting; cross-link [`./05-gas-model.md`](./05-gas-model.md).
`Operation_quota_exceeded` and `Block_quota_exceeded` are registered in
`raw_context.ml:463` (no `michelson_v1` / `gas` short-id prefix);
`Gas_limit_too_high` in `gas_limit_repr.ml:224`.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Operation_quota_exceeded` | `gas_exhausted.operation` | temporary | Gas quota exceeded for the operation | The operation's remaining gas reached zero while executing/typechecking a script. Raised from the local gas counter (`script_interpreter.ml:236,641`) and `raw_context.ml:646,2418`. This is the ordinary "out of gas" during contract execution. | *(none)* |
| `Block_quota_exceeded` | `gas_exhausted.block` | temporary | Gas quota exceeded for the block | The cumulative gas of all operations in the block exceeds the block hard limit (`raw_context.ml:626`). | *(none)* |
| `Gas_limit_too_high` | `gas_limit_too_high` | permanent | Gas limit out of protocol hard bounds | A transaction's declared `gas_limit` is negative or exceeds the per-operation hard limit (`gas_limit_repr.ml:235`). | *(none)* |

Full JSON ids: `proto.alpha.gas_exhausted.operation`,
`proto.alpha.gas_exhausted.block`, `proto.alpha.gas_limit_too_high`.

---

## 4. Value- and script-parsing errors (Micheline / primitives / strings)

### 4.1 Primitive name errors (`michelson_v1_primitives.ml:822`)

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Unknown_primitive_name s` | `michelson_v1.unknown_primitive_name` | permanent | Unknown primitive name | A `Prim` node uses a primitive name that does not exist. | `wrong_primitive_name` (string) |
| `Invalid_case s` | `michelson_v1.invalid_primitive_name_case` | permanent | Invalid primitive name case | A primitive name is neither all-uppercase, all-lowercase, nor capitalized. | `wrong_primitive_name` (string) |
| `Invalid_primitive_name (expr, loc)` | `michelson_v1.invalid_primitive_name` | permanent | Invalid primitive name | A primitive name is unknown or wrongly-cased (carries the surrounding expression + location). | `expression` (Micheline canonical expr), `location` (int) |

### 4.2 String values (`script_string.ml:34`)

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Non_printable_character (pos, s)` | `michelson_v1.non_printable_character` | permanent | Non printable character in a Michelson string | A `string` literal/value contains a byte outside the allowed set (newline `0x0A`, or `0x20`–`0x7E`). | `position` (int31), `string` (string) |

### 4.3 Binary decode (`script_repr.ml:48`)

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Lazy_script_decode` | `invalid_binary_format` | permanent | Invalid binary format | A lazily-stored script/expression could not be deserialized from its binary form (e.g. corrupt/incompatible bytes; also surfaces from `UNPACK` of malformed bytes feeding decode). Full id `proto.alpha.invalid_binary_format`. | *(none)* |

**Confirmed:** `UNPACK` never raises and never surfaces `Lazy_script_decode`. All
three failure paths return `(None, ctxt)` (`script_interpreter_defs.ml:771`-`802`,
consumed by `IUnpack`, `script_interpreter.ml:1206`-`1212`): (1) bytes whose
first byte is not the `0x05` magic fall through to the final `else return (None,
ctxt)`; (2) bytes that fail Micheline binary decoding yield `None`; (3) bytes
that decode but fail re-typechecking yield `None` (after charging
`unpack_failed` gas). `Lazy_script_decode` (`invalid_binary_format`) is reserved
for the lazy script/storage decode path and is unreachable from `UNPACK`.

---

## 5. Typechecking errors (`script_tc_errors.ml`, registered in `script_tc_errors_registration.ml`)

All registered in `script_tc_errors_registration.ml` (the `register_error_kind`
block starting at line 45). All are `` `Permanent `` except the two stack-overflow
errors which are `` `Temporary ``. Full JSON id = `proto.alpha.` + the short id
in the table.

### 5.1 Toplevel / "always followed by a more precise error" errors

These are the outermost typechecking errors; they appear **first** in the trace
array, followed by the specific cause.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Ill_typed_data (id?, expr, ty)` | `michelson_v1.ill_typed_data` | permanent | Ill typed data | Toplevel wrapper when typechecking a data expression against an expected type fails. | `identifier` (string, optional), `expected_type` (expr), `ill_typed_expression` (expr) |
| `Ill_formed_type (id?, expr, loc)` | `michelson_v1.ill_formed_type` | permanent | Ill formed type | Toplevel wrapper when parsing a type expression fails. | `identifier` (string, optional), `ill_formed_expression` (expr), `location` (int) |
| `Ill_typed_contract (expr, type_map)` | `michelson_v1.ill_typed_contract` | permanent | Ill typed contract | Toplevel wrapper when typechecking contract code against its parameter/storage types fails. | `ill_typed_code` (expr), `type_map` (array of `{location:int, stack_before:[expr], stack_after:[expr]}`) |

### 5.2 Structure errors (arity / kind / namespace / fields)

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Invalid_arity (loc, prim, exp, got)` | `michelson_v1.invalid_arity` | permanent | Invalid arity | A primitive applied to the wrong number of arguments. | `location` (int), `primitive_name` (prim), `expected_arity` (int8), `wrong_arity` (int8) |
| `Invalid_seq_arity (loc, exp, got)` | `michelson_v1.invalid_seq_arity` | permanent | Invalid sequence arity | A sequence has fewer elements than required. | `location` (int), `minimal_expected_arity` (int8), `wrong_arity` (int8) |
| `Missing_field prim` | `michelson_v1.missing_script_field` | permanent | Script is missing a field (parse error) | A required toplevel field (`parameter`/`storage`/`code`) was not provided. | `prim` (prim) |
| `Duplicate_field (loc, prim)` | `michelson_v1.duplicate_script_field` | permanent | Script has a duplicated field (parse error) | A toplevel field appears more than once. | `loc` (int), `prim` (prim) |
| `Invalid_primitive (loc, exp, got)` | `michelson_v1.invalid_primitive` | permanent | Invalid primitive | A primitive that is not expected in this position. | `location` (int), `expected_primitive_names` (array of prim, default `[]`), `wrong_primitive_name` (prim) |
| `Invalid_kind (loc, exp, got)` | `michelson_v1.invalid_expression_kind` | permanent | Invalid expression kind | An expression of the wrong Micheline kind (int/string/bytes/prim/seq) is used. | `location` (int), `expected_kinds` (array of kind-string), `wrong_kind` (kind-string) |
| `Invalid_namespace (loc, prim, exp, got)` | `michelson_v1.invalid_primitive_namespace` | permanent | Invalid primitive namespace | A primitive of the wrong namespace (type/constant/instruction/keyword/constant_hash) is used. | `location` (int), `primitive_name` (prim), `expected_namespace` (string), `wrong_namespace` (string) |
| `Invalid_never_expr loc` | `michelson_v1.invalid_never_expr` | permanent | Invalid expression for type never | A value was given where type `never` is expected (no value has type `never`). | `location` (int) |
| `Unexpected_lazy_storage loc` | `michelson_v1.unexpected_lazy_storage` | permanent | Lazy storage in unauthorized position (type error) | A `big_map`/`sapling_state` type appears where it could end up inside a `big_map`. | `loc` (int) |
| `Unexpected_operation loc` | `michelson_v1.unexpected_operation` | permanent | Operation in unauthorized position (type error) | `operation` type appears in `parameter`/`storage`. | `loc` (int) |
| `Unexpected_contract loc` | `michelson_v1.unexpected_contract` | permanent | Contract in unauthorized position (type error) | `contract` type appears in `parameter`/`storage`. | `loc` (int) |
| `Unpackable_type loc` | `michelson_v1.unpackable_type` | permanent | Type cannot be packed (type error) | A non-packable type was given to a primitive requiring a packable type (`PACK`/`UNPACK`). | `loc` (int) |

### 5.3 Entrypoint / view name errors

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `No_such_entrypoint e` | `michelson_v1.no_such_entrypoint` | permanent | No such entrypoint (type error) | `CONTRACT %ep` / call targets an entrypoint absent from the target's parameter type. | `entrypoint` (string) |
| `Duplicate_entrypoint e` | `michelson_v1.duplicate_entrypoint` | permanent | Duplicate entrypoint (type error) | Two entrypoints share a name. | `path` (string) |
| `Unreachable_entrypoint path` | `michelson_v1.unreachable_entrypoint` | permanent | Unreachable entrypoint (type error) | An `%annot`-named entrypoint is not reachable in the parameter type. | `path` (array of prim) |
| `Name_too_long s` (entrypoint) | `michelson_v1.entrypoint_name_too_long` | permanent | Entrypoint name too long (type error) | An entrypoint name exceeds 31 characters (`entrypoint_repr.ml:50`). | `name` (string) |
| `Unexpected_default loc` | `michelson_v1.unexpected_default_entrypoint` | permanent | The annotation 'default' was encountered where an entrypoint is expected | An entrypoint annotation is exactly `default` where that is disallowed (`entrypoint_repr.ml:62`). | `location` (int) |
| `View_name_too_long s` | `michelson_v1.view_name_too_long` | permanent | View name too long (type error) | A view name exceeds 31 characters. | `name` (string) |
| `Bad_view_name loc` | `michelson_v1.bad_view_name` | permanent | Bad view name | The view name in a `view` declaration is not a string. | `loc` (int) |
| `Duplicated_view_name loc` | `michelson_v1.duplicated_view_name` | permanent | Duplicated view name | Two toplevel views share a name. | `location` (int) |
| `Ill_typed_view {loc, actual, expected}` | `michelson_v1.ill_typed_view` | permanent | Ill typed view | A view body's resulting stack does not match its declared return type. | `loc` (int), `resulted_view_stack` (stack-ty), `expected_view_stack` (stack-ty) |

### 5.4 Instruction-typing errors

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Fail_not_in_tail_position loc` | `michelson_v1.fail_not_in_tail_position` | permanent | FAIL not in tail position | Non-trivial code follows a `FAILWITH` in a sequence. | `location` (int) |
| `Undefined_binop (loc, prim, tyl, tyr)` | `michelson_v1.undefined_binop` | permanent | Undefined binop | A binary op applied to operand types for which it is undefined. | `location` (int), `operator_name` (prim), `wrong_left_operand_type` (expr), `wrong_right_operand_type` (expr) |
| `Undefined_unop (loc, prim, ty)` | `michelson_v1.undefined_unop` | permanent | Undefined unop | A unary op applied to an operand type for which it is undefined. | `location` (int), `operator_name` (prim), `wrong_operand_type` (expr) |
| `Bad_return (loc, stack, ty)` | `michelson_v1.bad_return` | permanent | Bad return | The stack at the end of a lambda/script does not match the required return. | `location` (int), `expected_return_type` (expr), `wrong_stack_type` (stack-ty) |
| `Bad_stack (loc, prim, n, stack)` | `michelson_v1.bad_stack` | permanent | Bad stack | The stack has an unexpected length/contents before an instruction. | `location` (int), `primitive_name` (prim), `relevant_stack_portion` (int16), `wrong_stack_type` (stack-ty) |
| `Unmatched_branches (loc, a, b)` | `michelson_v1.unmatched_branches` | permanent | Unmatched branches | At a branch join (`IF`, `IF_NONE`, …) the two stacks differ in length/contents. | `location` (int), `first_stack_type` (stack-ty), `other_stack_type` (stack-ty) |
| `Unexpected_annotation loc` | `michelson_v1.unexpected_annotation` | permanent | An annotation was encountered where no annotation is expected | A node is annotated where annotations are not allowed. | `location` (int) |
| `Ungrouped_annotations loc` | `michelson_v1.ungrouped_annotations` | permanent | Annotations of the same kind were found spread apart | Same-kind annotations are not grouped together. | `location` (int) |
| `Bad_stack_item n` | `michelson_v1.bad_stack_item` | permanent | Bad stack item | A specific stack item has an unexpected type (always accompanied by a more precise error). | `item_level` (int16) |
| `Bad_stack_length` | `michelson_v1.inconsistent_stack_lengths` | permanent | Inconsistent stack lengths | A stack has an unexpected length (always inside a located error). | *(none)* |
| `Forbidden_instr_in_context (loc, ctx, prim)` | `michelson_v1.forbidden_instr_in_context` | permanent | Forbidden instruction in context | An instruction appears in a context (`Lambda`/`View`) where it is forbidden (e.g. `SELF`, op-emitting instructions inside a view). | `location` (int), `context` (string `"Lambda"`/`"View"`), `forbidden_instruction` (prim) |
| `Invalid_map_body (loc, stack)` | `michelson_v1.invalid_map_body` | permanent | Invalid map body | The body of `MAP` did not produce the expected stack. | `loc` (int), `body_type` (stack-ty) |
| `Invalid_map_block_fail loc` | `michelson_v1.invalid_map_block_fail` | permanent | FAIL instruction occurred as body of map block | `FAILWITH` is the only instruction in a `MAP` body (result element type cannot be inferred). | `loc` (int) |
| `Invalid_iter_body (loc, bef, aft)` | `michelson_v1.invalid_iter_body` | permanent | ITER body returned wrong stack type | The `ITER` body changes the stack type. | `loc` (int), `bef_stack` (stack-ty), `aft_stack` (stack-ty) |
| `Type_too_large (loc, max)` | `michelson_v1.type_too_large` | permanent | Stack item type too large | An instruction produced a type whose size exceeds the limit (see [`./07-limits.md`](./07-limits.md)). | `loc` (int), `maximum_type_size` (uint16) |
| `Pair_bad_argument loc` | `michelson_v1.bad_pair_argument` | permanent | 0 or 1 passed to PAIR | `PAIR n` with `n < 2`. | `loc` (int) |
| `Unpair_bad_argument loc` | `michelson_v1.bad_unpair_argument` | permanent | 0 or 1 passed to UNPAIR | `UNPAIR n` with `n < 2`. | `loc` (int) |
| `Dup_n_bad_argument loc` | `michelson_v1.bad_dupn_argument` | permanent | 0 passed to DUP n | `DUP n` with `n = 0`. | `loc` (int) |
| `Dup_n_bad_stack loc` | `michelson_v1.bad_dupn_stack` | permanent | Stack too short when typing DUP n | `DUP n` where the stack has fewer than `n` items. | `loc` (int) |
| `Deprecated_instruction prim` | `michelson_v1.deprecated_instruction` | permanent | Script is using a deprecated instruction | A deprecated instruction is used in a newly typechecked contract. | `prim` (prim) |

### 5.5 Value-typing errors

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Invalid_constant (loc, expr, ty)` | `michelson_v1.invalid_constant` | permanent | Invalid constant | A data expression is invalid for its expected type. | `location` (int), `expected_type` (expr), `wrong_expression` (expr) |
| `Invalid_syntactic_constant (loc, expr, exp)` | `michelson_v1.invalid_syntactic_constant` | permanent | Invalid constant (parse error) | A compile-time constant has the wrong syntactic form. | `location` (int), `expected_form` (string), `wrong_expression` (expr) |
| `Invalid_contract (loc, c)` | `michelson_v1.invalid_contract` | permanent | Invalid contract | A reference to a non-existent contract, or wrong-typed existing contract. | `location` (int), `contract` (string) |
| `Invalid_big_map (loc, id)` | `michelson_v1.invalid_big_map` | permanent | Invalid big_map | A reference to a non-existent big_map, or wrong-typed existing big_map. | `location` (int), `big_map` (z) |
| `Comparable_type_expected (loc, expr)` | `michelson_v1.comparable_type_expected` | permanent | Comparable type expected | A non-comparable type used where a comparable type is required (e.g. set element, map key, `COMPARE`). | `location` (int), `wrong_type` (expr) |
| `Inconsistent_type_sizes (a, b)` | `michelson_v1.inconsistent_type_sizes` | permanent | Inconsistent type sizes | Two types expected equal but have different sizes. | `first_type_size` (int31), `other_type_size` (int31) |
| `Inconsistent_types (loc, a, b)` | `michelson_v1.inconsistent_types` | permanent | Inconsistent types | The basic type-clash error; always accompanied by a more contextual error. | `loc` (int), `first_type` (expr), `other_type` (expr) |
| `Unexpected_implicit_account_parameters_type (loc, ty)` | `michelson_v1.unexpected_implicit_account_parameters_type` | permanent | Unexpected implicit account parameters type | An implicit account is called with a parameter type other than `unit` or `ticket`. | `loc` (int), `type` (expr) |
| `Inconsistent_memo_sizes (a, b)` | `michelson_v1.inconsistent_memo_sizes` | permanent | Inconsistent memo sizes | Two sapling states/transactions have different memo sizes. | `first_memo_size` (int), `other_memo_size` (int) |
| `Unordered_map_keys (loc, expr)` | `michelson_v1.unordered_map_literal` | permanent | Invalid map key order | Map literal keys not strictly increasing. | `location` (int), `item` (expr) |
| `Duplicate_map_keys (loc, expr)` | `michelson_v1.duplicate_map_keys` | permanent | Duplicate map keys | Map literal contains duplicate keys. | `location` (int), `item` (expr) |
| `Unordered_set_values (loc, expr)` | `michelson_v1.unordered_set_literal` | permanent | Invalid set value order | Set literal values not strictly increasing. | `location` (int), `value` (expr) |
| `Duplicate_set_values (loc, expr)` | `michelson_v1.duplicate_set_values_in_literal` | permanent | Sets literals cannot contain duplicate elements | Set literal contains a duplicate value. | `location` (int), `value` (expr) |

### 5.6 Ticket-typing and forged-value errors

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Unexpected_ticket loc` | `michelson_v1.unexpected_ticket` | permanent | Ticket in unauthorized position (type error) | A `ticket` type appears where tickets are forbidden. | `loc` (int) |
| `Unexpected_forged_value loc` | `michelson_v1.unexpected_forged_value` | permanent | Unexpected forged value | A forged value (e.g. forged big_map id / lazy storage) is supplied where disallowed. | `location` (int) |
| `Non_dupable_type (loc, ty)` | `michelson_v1.non_dupable_type` | permanent | Non-dupable type duplication attempt | `DUP`/`DUP n` applied to a non-dupable type (e.g. a type containing `ticket`). | `loc` (int), `type` (expr) |
| `Unexpected_ticket_owner d` | `michelson_v1.unexpected_ticket_owner` | permanent | Unexpected ticket owner | A ticket is presented with a ticketer that is not a smart contract. | `ticketer` (string — destination) |
| `Forbidden_zero_ticket_quantity` | `michelson_v1.forbidden_zero_amount_ticket` | permanent | Zero ticket amount is not allowed | A zero-amount ticket is used where forbidden (raised from the interpreter too, `script_interpreter.ml:1629`). | *(none)* |

### 5.7 Stack-overflow guards (typechecking/unparsing)

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Typechecking_too_many_recursive_calls` | `michelson_v1.typechecking_too_many_recursive_calls` | temporary | Too many recursive calls during typechecking | The recursion-depth guard tripped while typechecking (very deeply nested expression). | *(none)* |
| `Unparsing_too_many_recursive_calls` | `michelson_v1.unparsing_stack_overflow` | temporary | Too many recursive calls during unparsing | The recursion-depth guard tripped while unparsing. Note the id is `unparsing_stack_overflow` (not `…_recursive_calls`). | *(none)* |

### 5.8 Transaction-rollup / SCORU / ZKRU typing errors (deprecated / feature-gated)

Declared in `script_tc_errors.ml` and registered in
`script_tc_errors_registration.ml`. The TX-rollup and several feature errors
relate to deprecated or disabled features; included for exhaustiveness.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Tx_rollup_bad_deposit_parameter (loc, expr)` | `michelson_v1.tx_rollup_bad_deposit_parameter` | permanent | Bad deposit parameter | A tx-rollup `deposit` entrypoint parameter is not the expected ticket/recipient pair. | `location` (int), `parameter` (expr) |
| `Tx_rollup_invalid_ticket_amount z` | `michelson_v1.invalid_tx_rollup_ticket_amount` | permanent | Invalid ticket amount | Ticket amount to deposit not in `(0, 2^63)`. | `requested_value` (z) |
| `Sc_rollup_disabled loc` | `michelson_v1.sc_rollup_disabled` | permanent | Sc rollup are disabled | A smart-rollup-only Michelson feature used while disabled. | `location` (int) |

**Confirmed:** `script_tc_errors.ml` declares three more disabled/guard errors —
`Zk_rollup_disabled of location` (`:87`), `Tz5_account_disabled of location`
(`:89`), and `Zk_rollup_bad_deposit_parameter of location * expr` (`:91`) — and
they *are* raised during typechecking: `Zk_rollup_disabled` and
`Tz5_account_disabled` from `parse_address`'s `destination_allowed` guard
(`script_ir_translator.ml:1684`, `:1688`) when the corresponding feature flag is
off, and `Zk_rollup_bad_deposit_parameter` from the tx/zk deposit-entrypoint
check (`:5081`). However, **none of these three has a `register_error_kind`
entry** in `script_tc_errors_registration.ml` (unlike `Sc_rollup_disabled`,
which is registered with id `michelson_v1.sc_rollup_disabled`). The
identically-named `Zk_rollup_disabled`/`Tz5_account_disabled` *registered* in
`validate_errors.ml` are distinct, nullary, validation-layer constructors (ids
`validate.operation.zk_rollup_disabled` / `validate.operation.tz5_account_disabled`)
and are not the Michelson ones. When raised from the typechecker, the three
Michelson constructors therefore surface only through the generic
`proto.alpha.wrapper` fallback (no stable id, no structured payload).

---

## 6. Global-constants errors (`global_constants_storage.ml:73`)

These relate to the `constant`/`H` namespace and the `Register_global_constant`
operation; they affect Michelson because expansion of global constants happens
during script parsing. All `` `Branch ``; note the short ids are *capitalized*
(no `michelson_v1.` prefix), so full JSON ids are e.g.
`proto.alpha.Expression_too_deep`.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Expression_too_deep` | `Expression_too_deep` | branch | Expression too deep | After expanding all referenced constants, nesting depth exceeds the limit. | *(none)* |
| `Expression_already_registered` | `Expression_already_registered` | branch | Expression already registered | Registering a constant already present. | *(none)* |
| `Badly_formed_constant_expression` | `Badly_formed_constant_expression` | branch | Badly formed constant expression | A `constant` primitive is not followed by a single string hash. | *(none)* |
| `Nonexistent_global` | `Nonexistent_global` | branch | Tried to look up nonexistent global | A `constant <hash>` references a hash with no registered global (`global_constants_storage.ml:144`). | *(none)* |
| `Expression_too_large` | `Expression_too_large` | branch | Expression too large | After expansion, the expression exceeds the size limit (see [`./07-limits.md`](./07-limits.md)). | *(none)* |

---

## 7. Ticket-scanning errors (`ticket_scanner.ml:33`)

Raised when scanning Michelson values for tickets (e.g. during ticket
accounting on storage). Both `` `Branch ``; short ids are capitalized → full ids
`proto.alpha.Unsupported_non_empty_overlay`, `proto.alpha.Unsupported_type_operation`.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Unsupported_non_empty_overlay` | `Unsupported_non_empty_overlay` | branch | Unsupported non empty overlay | A big-map value with a non-empty in-memory overlay is scanned for tickets. | *(none)* |
| `Unsupported_type_operation` | `Unsupported_type_operation` | branch | Unsupported type operation | A type embedding `operation` is scanned for tickets. | *(none)* |

---

## 8. Interpreter-emitted operation errors (`script_interpreter_defs.ml:43`)

Raised by `TRANSFER_TOKENS` targeting a rollup. Short ids carry an
`operation.` prefix, so full ids are `proto.alpha.operation.rollup_*`.

| OCaml constructor | id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|---|
| `Rollup_invalid_transaction_amount` | `operation.rollup_invalid_transaction_amount` | permanent | Transaction amount to a rollup must be zero | A transfer to a rollup carries a non-zero `amount`. | *(none)* |
| `Rollup_invalid_entrypoint` | `operation.rollup_invalid_entrypoint` | permanent | Only the default entrypoint is allowed for rollups | A transfer to a rollup targets a non-default entrypoint. | *(none)* |

---

## 9. Summary of the JSON contract

- An error in JSON is an **object** with at least `{"kind": <category>, "id":
  "proto.alpha.<short-id>"}` plus its payload fields.
- `kind ∈ {"permanent","temporary","branch","outdated"}`; Michelson uses
  `permanent`, `temporary`, `branch`.
- Errors are returned as a **JSON array** (a trace), **outermost error first,
  innermost (most specific) error last**.
- Locations are integers; types and values are Micheline JSON expressions;
  primitives are strings.

**JSON rendering of embedded expressions and addresses.** `Script.expr` payload
fields render as **Micheline canonical JSON** (`script_repr.ml:41`-`44`, which
delegates to `micheline_encoding.ml`): an integer node is `{"int":"<decimal>"}`,
a string node `{"string":"<s>"}`, a bytes node `{"bytes":"<hex>"}`, a sequence a
bare JSON array `[ … ]`, and a primitive application
`{"prim":"<NAME>","args":[ … ],"annots":[ … ]}` where `args` and `annots` default
to `[]` and are omitted when empty; source locations are stripped in the JSON
form. `Contract.encoding` / `Destination.encoding` fields render as their
base58check strings (`tz1…`/`KT1…`/`txr1…`/`sr1…` etc.). This is the same
Micheline JSON encoding specified in
[`./02-data-model.md`](./02-data-model.md); a faithful reimplementation must
reproduce it for error payloads carrying `expr`/`location`/address fields.
