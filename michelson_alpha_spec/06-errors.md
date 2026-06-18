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

### 1.1 What an error is, observably

When a Michelson operation cannot be carried out, the protocol returns one or
more **errors**. Observably, each error has four attributes that a
reimplementation must reproduce:

- a **category**, one of the strings `permanent`, `temporary`, `branch`,
  `outdated` (Michelson only ever produces the first three) — rendered in JSON
  as the `"kind"` field;
- an **id**, a dotted string that uniquely identifies the kind of error (e.g.
  `michelson_v1.script_rejected`) — rendered in JSON as the `"id"` field;
- a fixed **title** and **description** (short human-readable strings);
- a **payload**: zero or more named fields giving the specifics of this
  occurrence (e.g. the location, the offending type). The payload is always
  rendered as a JSON object.

A single failure is reported not as one error but as an ordered **list** of
errors, the *trace* (§1.5): the most specific cause first, wrapped by more
general contextual errors.

### 1.2 The `id` prefix

Every id is published with the prefix **`proto.alpha.`**. Thus the error whose
short id is `michelson_v1.script_rejected` appears in JSON with the full id
`proto.alpha.michelson_v1.script_rejected`. In the tables below the **id**
column gives the *short* id; prepend `proto.alpha.` to obtain the id seen in
JSON. (For any economic protocol the prefix is `proto.<protocol-name>.`; here
the protocol name is `alpha`.)

### 1.3 The `kind` field and the category strings

The category appears verbatim in the JSON `"kind"` field as one of:

| Category | JSON `"kind"` string |
|----------|----------------------|
| Permanent | `"permanent"` |
| Temporary | `"temporary"` |
| Branch    | `"branch"` |
| Outdated  | `"outdated"` |

The category determines how a node treats the error (a permanent error
invalidates the operation outright; a temporary one may be retried later); it is
fixed per error id.

### 1.4 The JSON object shape of a single error

Each error is a JSON **object** combining two parts:

1. a fixed header `{"kind": <category-string>, "id": <full-id>}` — these two
   fields identify the kind of error and are the same for every occurrence of a
   given id;
2. the error's **payload**: its named fields, merged directly into the same
   object (an error with no payload contributes no extra fields).

Thus a single error always looks like:

```json
{ "kind": "permanent",
  "id": "proto.alpha.michelson_v1.invalid_arity",
  "location": 12,
  "primitive_name": "PAIR",
  "expected_arity": 2,
  "wrong_arity": 3 }
```

Notes on the JSON types of fields used throughout the tables below:

- a **`location`** is a JSON **integer** (the index of a Micheline node, see
  [§2](./02-micheline.md));
- an **`expr`** field is a JSON **Micheline value** (object/array, per the
  Micheline JSON encoding), used for both types and values;
- a **`prim`** field is a JSON **string** (a primitive name);
- a **stack type** is a JSON **array of `expr`**;
- fields described as `int8`/`int16`/`int31`/`uint16` are JSON **integers**;
  a `z` field is an arbitrary-precision integer rendered as a JSON
  **string-or-integer**.

### 1.5 Traces: the JSON array and its ordering

A failure is reported as a **trace**: a JSON **array** of error objects. As an
error propagates outward, each layer of context is **prepended** to the array.
Therefore:

> **Ordering**: the array is **outermost-first / innermost-last**. The most
> general, contextual error is the **first** element; the original, most specific
> error is the **last** element.

Concretely, when a contract fails with `FAILWITH`, the array typically reads:

```json
[ { "kind": "temporary", "id": "proto.alpha.michelson_v1.runtime_error", ... },
  { "kind": "temporary", "id": "proto.alpha.michelson_v1.script_rejected", ... } ]
```

— the contextual `runtime_error` wrapper (which carries the failing contract's
address) first, then the actual `script_rejected` last. Many typechecking
failures follow the same idiom: a top-level `ill_typed_data` / `ill_formed_type`
/ `ill_typed_contract` first, followed by one or more increasingly specific
errors. Some errors are documented as "always followed by a more precise error"
or "always accompanied by a more precise one".

When surfaced at the shell (node RPC) level, a whole protocol error trace is
additionally wrapped by a generic envelope whose own id is `proto.alpha.wrapper`;
that envelope is not itself a Michelson error.

---

## 2. The user-facing runtime errors (interpreter)

These are the errors a *successfully typechecked* script can still produce at
run time: the failures observable while the script's code executes, plus the gas
and arithmetic failures surfaced during execution
(`script_interpreter_errors.ml:23`).

| id (short) | kind | title | Triggering condition | JSON payload fields |
|---|---|---|---|---|
| `michelson_v1.script_rejected` | temporary | Script failed | A `FAILWITH` instruction was executed; the value popped from the stack is the failure value, reported together with its location. (Serializing that value can itself run out of gas — see `Cannot_serialize_failure`.) | `location` (int), `with` (expr — the failure value), `trace` (optional array of `{location:int, gas:string, stack:[expr]}`, present only under tracing/`run_script` with logging) |
| `michelson_v1.script_overflow` | temporary | Script failed (overflow error) | An arithmetic overflow detected at run time: `MUL` on `mutez`×`nat`/`nat`×`mutez` when the `nat` exceeds `2^63 − 1` (`script_interpreter.ml:371,384`); `LSL`/`LSR` on `nat` when the shift amount > 256 (`:396,406`); `LSL` on `bytes` overflow (`:416`). | `location` (int), `trace` (optional, same shape as above) |
| `michelson_v1.runtime_error` | temporary | Script runtime error | Contextual wrapper added around every run-time failure of a given contract during execution (`script_interpreter.ml:1874,1880`). Carries the originated contract's address. Always the outermost (first) element of a run-time-failure trace. | `contract_handle` (string — KT1 address), `contract_code` (the constant string `"Deprecated"`) |
| `michelson_v1.bad_contract_parameter` | permanent | Contract supplied an invalid parameter | The parameter supplied to a contract does not match its parameter type / entrypoint, or a non-`unit` parameter was passed where none is accepted (`script_interpreter.ml:1856,1860`). | `contract` (string — address) |
| `michelson_v1.cannot_serialize_failure` | temporary | Not enough gas to serialize argument of FAILWITH | Gas ran out while serializing the `FAILWITH` argument for inclusion in the `script_rejected` error (`script_interpreter.ml:427`). | *(none)* |
| `michelson_v1.cannot_serialize_storage` | temporary | Not enough gas to serialize execution storage | After successful execution, the contract's resulting storage was too big to serialize within the remaining gas. | *(none)* |
| *(unregistered)* | — | — | A "too many recursive calls" interpreter error is declared in the reference tree (`script_interpreter_errors.ml:21`, `.mli:25`) but **never assigned an id and never raised** at the pinned commit. It therefore has no observable `id`, `kind`, title or JSON form. Listed only for completeness. | n/a |

### 2.1 `mutez` overflow / underflow / division

`mutez` arithmetic that is not caught by the `script_overflow` path above is
reported with the ids prefixed `tez` (full ids `proto.alpha.tez.*`,
`tez_repr.ml:214`). These surface from Michelson `ADD`/`SUB`/`MUL` on `mutez`.
A `mutez` value ranges over `[0, 2^63 − 1]`; a `multiplicator`/`divisor` field
is an arbitrary-precision integer.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `tez.addition_overflow` | temporary | Overflowing mutez addition | `ADD` on two `mutez` whose sum exceeds `2^63 − 1`. | `amounts` (array `[mutez,mutez]`, each rendered as a string) |
| `tez.subtraction_underflow` | temporary | Underflowing mutez subtraction | A `mutez` subtraction `x − y` with `y > x` underflows. (`SUB_MUTEZ` instead yields the empty optional result rather than this error.) | `amounts` (array `[mutez,mutez]`) |
| `tez.multiplication_overflow` | temporary | Overflowing mutez multiplication | `MUL` on `mutez`×`nat` whose product exceeds `2^63 − 1` (the `nat` itself fit within `2^63 − 1`, so this is the product overflow). | `amount` (string mutez), `multiplicator` (z) |
| `tez.negative_multiplicator` | temporary | Negative mutez multiplicator | Multiplication by a negative integer. Not reachable from Michelson `MUL`, whose multiplier is a `nat`. | `amount`, `multiplicator` (z) |
| `tez.invalid_divisor` | temporary | Invalid mutez divisor | Division by a non-positive integer. Not reachable from Michelson `EDIV` (see below). | `amount`, `divisor` (z) |

> **Division by zero is not an error.** All `EDIV` variants (`nat/nat`,
> `int/int`, `mutez/nat`, `mutez/mutez`) yield the empty optional result when the
> divisor is `0`; no error is raised. Likewise `SUB_MUTEZ` yields the empty
> optional result on underflow. This is part of the instruction semantics in
> [`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md),
> not an error.

---

## 3. Gas errors

Surfaced from gas accounting; cross-link [`./05-gas-model.md`](./05-gas-model.md).
The gas-exhaustion ids carry no `michelson_v1`/`gas` prefix
(`raw_context.ml:463`, `gas_limit_repr.ml:224`).

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `gas_exhausted.operation` | temporary | Gas quota exceeded for the operation | The operation's remaining gas reached zero while executing or typechecking a script (`script_interpreter.ml:236,641`, `raw_context.ml:646,2418`). This is the ordinary "out of gas" during contract execution. | *(none)* |
| `gas_exhausted.block` | temporary | Gas quota exceeded for the block | The cumulative gas of all operations in the block exceeds the block hard limit (`raw_context.ml:626`). | *(none)* |
| `gas_limit_too_high` | permanent | Gas limit out of protocol hard bounds | A transaction's declared `gas_limit` is negative or exceeds the per-operation hard limit (`gas_limit_repr.ml:235`). | *(none)* |

Full JSON ids: `proto.alpha.gas_exhausted.operation`,
`proto.alpha.gas_exhausted.block`, `proto.alpha.gas_limit_too_high`.

---

## 4. Value- and script-parsing errors (Micheline / primitives / strings)

### 4.1 Primitive name errors (`michelson_v1_primitives.ml:822`)

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.unknown_primitive_name` | permanent | Unknown primitive name | A primitive application node uses a primitive name that does not exist. | `wrong_primitive_name` (string) |
| `michelson_v1.invalid_primitive_name_case` | permanent | Invalid primitive name case | A primitive name is neither all-uppercase, all-lowercase, nor capitalized. | `wrong_primitive_name` (string) |
| `michelson_v1.invalid_primitive_name` | permanent | Invalid primitive name | A primitive name is unknown or wrongly-cased; carries the surrounding expression and its location. | `expression` (Micheline canonical expr), `location` (int) |

### 4.2 String values (`script_string.ml:34`)

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.non_printable_character` | permanent | Non printable character in a Michelson string | A `string` literal/value contains a byte outside the allowed set (newline `0x0A`, or the range `0x20`–`0x7E`). | `position` (int31), `string` (string) |

### 4.3 Binary decode (`script_repr.ml:48`)

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `invalid_binary_format` | permanent | Invalid binary format | A lazily-stored script/expression could not be deserialized from its binary form (e.g. corrupt or incompatible bytes). Full id `proto.alpha.invalid_binary_format`. | *(none)* |

**Confirmed:** `UNPACK` never produces `invalid_binary_format`. In all three of
its failure cases it yields the empty optional result instead of an error
(`script_interpreter_defs.ml:771`-`802`, `script_interpreter.ml:1206`-`1212`):
(1) bytes whose first byte is not the `0x05` magic byte; (2) bytes that fail
Micheline binary decoding; (3) bytes that decode but fail re-typechecking (which
still consumes `unpack_failed` gas). The `invalid_binary_format` error appears
only for the lazy script/storage decode path and is unreachable from `UNPACK`.

---

## 5. Typechecking errors (`script_tc_errors.ml`, `script_tc_errors_registration.ml`)

Every error in this section has category `permanent`, except the two
stack-overflow errors (§5.7), which are `temporary`. Full JSON id =
`proto.alpha.` + the short id in the table.

### 5.1 Toplevel / "always followed by a more precise error" errors

These are the outermost typechecking errors; they appear **first** in the trace
array, followed by the specific cause.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.ill_typed_data` | permanent | Ill typed data | Contextual wrapper for a failure to typecheck a data expression against an expected type. | `identifier` (string, optional), `expected_type` (expr), `ill_typed_expression` (expr) |
| `michelson_v1.ill_formed_type` | permanent | Ill formed type | Contextual wrapper for a failure to parse a type expression. | `identifier` (string, optional), `ill_formed_expression` (expr), `location` (int) |
| `michelson_v1.ill_typed_contract` | permanent | Ill typed contract | Contextual wrapper for a failure to typecheck contract code against its parameter/storage types. | `ill_typed_code` (expr), `type_map` (array of `{location:int, stack_before:[expr], stack_after:[expr]}`) |

### 5.2 Structure errors (arity / kind / namespace / fields)

In this subsection, `expected_arity`/`wrong_arity`/`minimal_expected_arity` are
small non-negative integers (range `[0, 255]`); `relevant_stack_portion` is a
non-negative integer in `[0, 65535]`.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.invalid_arity` | permanent | Invalid arity | A primitive applied to the wrong number of arguments. | `location` (int), `primitive_name` (prim), `expected_arity` (int8), `wrong_arity` (int8) |
| `michelson_v1.invalid_seq_arity` | permanent | Invalid sequence arity | A sequence has fewer elements than required. | `location` (int), `minimal_expected_arity` (int8), `wrong_arity` (int8) |
| `michelson_v1.missing_script_field` | permanent | Script is missing a field (parse error) | A required toplevel field (`parameter`/`storage`/`code`) was not provided. | `prim` (prim) |
| `michelson_v1.duplicate_script_field` | permanent | Script has a duplicated field (parse error) | A toplevel field appears more than once. | `loc` (int), `prim` (prim) |
| `michelson_v1.invalid_primitive` | permanent | Invalid primitive | A primitive that is not expected in this position. | `location` (int), `expected_primitive_names` (array of prim, default `[]`), `wrong_primitive_name` (prim) |
| `michelson_v1.invalid_expression_kind` | permanent | Invalid expression kind | An expression of the wrong Micheline kind (int/string/bytes/prim/seq) is used. | `location` (int), `expected_kinds` (array of kind-string), `wrong_kind` (kind-string) |
| `michelson_v1.invalid_primitive_namespace` | permanent | Invalid primitive namespace | A primitive of the wrong namespace (type/constant/instruction/keyword/constant_hash) is used. | `location` (int), `primitive_name` (prim), `expected_namespace` (string), `wrong_namespace` (string) |
| `michelson_v1.invalid_never_expr` | permanent | Invalid expression for type never | A value was given where type `never` is expected (no value has type `never`). | `location` (int) |
| `michelson_v1.unexpected_lazy_storage` | permanent | Lazy storage in unauthorized position (type error) | A `big_map`/`sapling_state` type appears where it could end up inside a `big_map`. | `loc` (int) |
| `michelson_v1.unexpected_operation` | permanent | Operation in unauthorized position (type error) | The `operation` type appears in `parameter`/`storage`. | `loc` (int) |
| `michelson_v1.unexpected_contract` | permanent | Contract in unauthorized position (type error) | The `contract` type appears in `parameter`/`storage`. | `loc` (int) |
| `michelson_v1.unpackable_type` | permanent | Type cannot be packed (type error) | A non-packable type was given to a primitive requiring a packable type (`PACK`/`UNPACK`). | `loc` (int) |

### 5.3 Entrypoint / view name errors

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.no_such_entrypoint` | permanent | No such entrypoint (type error) | `CONTRACT %ep` or a call targets an entrypoint absent from the target's parameter type. | `entrypoint` (string) |
| `michelson_v1.duplicate_entrypoint` | permanent | Duplicate entrypoint (type error) | Two entrypoints share a name. | `path` (string) |
| `michelson_v1.unreachable_entrypoint` | permanent | Unreachable entrypoint (type error) | A field-annotation-named entrypoint is not reachable in the parameter type. | `path` (array of prim) |
| `michelson_v1.entrypoint_name_too_long` | permanent | Entrypoint name too long (type error) | An entrypoint name exceeds 31 characters (`entrypoint_repr.ml:50`). | `name` (string) |
| `michelson_v1.unexpected_default_entrypoint` | permanent | The annotation 'default' was encountered where an entrypoint is expected | An entrypoint annotation is exactly `default` where that is disallowed (`entrypoint_repr.ml:62`). | `location` (int) |
| `michelson_v1.view_name_too_long` | permanent | View name too long (type error) | A view name exceeds 31 characters. | `name` (string) |
| `michelson_v1.bad_view_name` | permanent | Bad view name | The view name in a `view` declaration is not a string. | `loc` (int) |
| `michelson_v1.duplicated_view_name` | permanent | Duplicated view name | Two toplevel views share a name. | `location` (int) |
| `michelson_v1.ill_typed_view` | permanent | Ill typed view | A view body's resulting stack does not match its declared return type. | `loc` (int), `resulted_view_stack` (stack-ty), `expected_view_stack` (stack-ty) |

### 5.4 Instruction-typing errors

Here `relevant_stack_portion` and `item_level` are non-negative integers in
`[0, 65535]`; `maximum_type_size` is a non-negative integer in `[0, 65535]`.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.fail_not_in_tail_position` | permanent | FAIL not in tail position | Non-trivial code follows a `FAILWITH` in a sequence. | `location` (int) |
| `michelson_v1.undefined_binop` | permanent | Undefined binop | A binary operation applied to operand types for which it is undefined. | `location` (int), `operator_name` (prim), `wrong_left_operand_type` (expr), `wrong_right_operand_type` (expr) |
| `michelson_v1.undefined_unop` | permanent | Undefined unop | A unary operation applied to an operand type for which it is undefined. | `location` (int), `operator_name` (prim), `wrong_operand_type` (expr) |
| `michelson_v1.bad_return` | permanent | Bad return | The stack at the end of a lambda/script does not match the required return. | `location` (int), `expected_return_type` (expr), `wrong_stack_type` (stack-ty) |
| `michelson_v1.bad_stack` | permanent | Bad stack | The stack has an unexpected length/contents before an instruction. | `location` (int), `primitive_name` (prim), `relevant_stack_portion` (int16), `wrong_stack_type` (stack-ty) |
| `michelson_v1.unmatched_branches` | permanent | Unmatched branches | At a branch join (`IF`, `IF_NONE`, …) the two stacks differ in length/contents. | `location` (int), `first_stack_type` (stack-ty), `other_stack_type` (stack-ty) |
| `michelson_v1.unexpected_annotation` | permanent | An annotation was encountered where no annotation is expected | A node is annotated where annotations are not allowed. | `location` (int) |
| `michelson_v1.ungrouped_annotations` | permanent | Annotations of the same kind were found spread apart | Same-kind annotations are not grouped together. | `location` (int) |
| `michelson_v1.bad_stack_item` | permanent | Bad stack item | A specific stack item has an unexpected type (always accompanied by a more precise error). | `item_level` (int16) |
| `michelson_v1.inconsistent_stack_lengths` | permanent | Inconsistent stack lengths | A stack has an unexpected length (always inside a located error). | *(none)* |
| `michelson_v1.forbidden_instr_in_context` | permanent | Forbidden instruction in context | An instruction appears in a context (`Lambda`/`View`) where it is forbidden (e.g. `SELF`, or operation-emitting instructions inside a view). | `location` (int), `context` (string `"Lambda"`/`"View"`), `forbidden_instruction` (prim) |
| `michelson_v1.invalid_map_body` | permanent | Invalid map body | The body of `MAP` did not produce the expected stack. | `loc` (int), `body_type` (stack-ty) |
| `michelson_v1.invalid_map_block_fail` | permanent | FAIL instruction occurred as body of map block | `FAILWITH` is the only instruction in a `MAP` body (the result element type cannot be inferred). | `loc` (int) |
| `michelson_v1.invalid_iter_body` | permanent | ITER body returned wrong stack type | The `ITER` body changes the stack type. | `loc` (int), `bef_stack` (stack-ty), `aft_stack` (stack-ty) |
| `michelson_v1.type_too_large` | permanent | Stack item type too large | An instruction produced a type whose size exceeds the limit (see [`./07-limits.md`](./07-limits.md)). | `loc` (int), `maximum_type_size` (uint16) |
| `michelson_v1.bad_pair_argument` | permanent | 0 or 1 passed to PAIR | `PAIR n` with `n < 2`. | `loc` (int) |
| `michelson_v1.bad_unpair_argument` | permanent | 0 or 1 passed to UNPAIR | `UNPAIR n` with `n < 2`. | `loc` (int) |
| `michelson_v1.bad_dupn_argument` | permanent | 0 passed to DUP n | `DUP n` with `n = 0`. | `loc` (int) |
| `michelson_v1.bad_dupn_stack` | permanent | Stack too short when typing DUP n | `DUP n` where the stack has fewer than `n` items. | `loc` (int) |
| `michelson_v1.deprecated_instruction` | permanent | Script is using a deprecated instruction | A deprecated instruction is used in a newly typechecked contract. | `prim` (prim) |

### 5.5 Value-typing errors

Here `first_type_size`/`other_type_size` are non-negative integers in
`[0, 2^31 − 1]`; `big_map` is an arbitrary-precision integer (a big-map
identifier); `first_memo_size`/`other_memo_size` are integers in `[0, 65535]`.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.invalid_constant` | permanent | Invalid constant | A data expression is invalid for its expected type. | `location` (int), `expected_type` (expr), `wrong_expression` (expr) |
| `michelson_v1.invalid_syntactic_constant` | permanent | Invalid constant (parse error) | A compile-time constant has the wrong syntactic form. | `location` (int), `expected_form` (string), `wrong_expression` (expr) |
| `michelson_v1.invalid_contract` | permanent | Invalid contract | A reference to a non-existent contract, or a wrong-typed existing contract. | `location` (int), `contract` (string) |
| `michelson_v1.invalid_big_map` | permanent | Invalid big_map | A reference to a non-existent big_map, or a wrong-typed existing big_map. | `location` (int), `big_map` (z) |
| `michelson_v1.comparable_type_expected` | permanent | Comparable type expected | A non-comparable type used where a comparable type is required (e.g. set element, map key, `COMPARE`). | `location` (int), `wrong_type` (expr) |
| `michelson_v1.inconsistent_type_sizes` | permanent | Inconsistent type sizes | Two types expected to be equal have different sizes. | `first_type_size` (int31), `other_type_size` (int31) |
| `michelson_v1.inconsistent_types` | permanent | Inconsistent types | The basic type-clash error; always accompanied by a more contextual error. | `loc` (int), `first_type` (expr), `other_type` (expr) |
| `michelson_v1.unexpected_implicit_account_parameters_type` | permanent | Unexpected implicit account parameters type | An implicit account is called with a parameter type other than `unit` or `ticket`. | `loc` (int), `type` (expr) |
| `michelson_v1.inconsistent_memo_sizes` | permanent | Inconsistent memo sizes | Two sapling states/transactions have different memo sizes. | `first_memo_size` (int), `other_memo_size` (int) |
| `michelson_v1.unordered_map_literal` | permanent | Invalid map key order | Map literal keys are not strictly increasing. | `location` (int), `item` (expr) |
| `michelson_v1.duplicate_map_keys` | permanent | Duplicate map keys | Map literal contains duplicate keys. | `location` (int), `item` (expr) |
| `michelson_v1.unordered_set_literal` | permanent | Invalid set value order | Set literal values are not strictly increasing. | `location` (int), `value` (expr) |
| `michelson_v1.duplicate_set_values_in_literal` | permanent | Sets literals cannot contain duplicate elements | Set literal contains a duplicate value. | `location` (int), `value` (expr) |

### 5.6 Ticket-typing and forged-value errors

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.unexpected_ticket` | permanent | Ticket in unauthorized position (type error) | A `ticket` type appears where tickets are forbidden. | `loc` (int) |
| `michelson_v1.unexpected_forged_value` | permanent | Unexpected forged value | A forged value (e.g. a forged big-map identifier or lazy storage) is supplied where disallowed. | `location` (int) |
| `michelson_v1.non_dupable_type` | permanent | Non-dupable type duplication attempt | `DUP`/`DUP n` applied to a non-dupable type (e.g. a type containing `ticket`). | `loc` (int), `type` (expr) |
| `michelson_v1.unexpected_ticket_owner` | permanent | Unexpected ticket owner | A ticket is presented with a ticketer that is not a smart contract. | `ticketer` (string — destination) |
| `michelson_v1.forbidden_zero_amount_ticket` | permanent | Zero ticket amount is not allowed | A zero-amount ticket is used where forbidden (also surfaced from the interpreter, `script_interpreter.ml:1629`). | *(none)* |

### 5.7 Stack-overflow guards (typechecking/unparsing)

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.typechecking_too_many_recursive_calls` | temporary | Too many recursive calls during typechecking | The recursion-depth guard tripped while typechecking a very deeply nested expression. | *(none)* |
| `michelson_v1.unparsing_stack_overflow` | temporary | Too many recursive calls during unparsing | The recursion-depth guard tripped while unparsing. Note that the id is `unparsing_stack_overflow` (not `…_recursive_calls`). | *(none)* |

### 5.8 Transaction-rollup / SCORU / ZKRU typing errors (deprecated / feature-gated)

The transaction-rollup and several feature-gated errors relate to deprecated or
disabled features; included for exhaustiveness
(`script_tc_errors.ml`, `script_tc_errors_registration.ml`). `requested_value`
is an arbitrary-precision integer.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `michelson_v1.tx_rollup_bad_deposit_parameter` | permanent | Bad deposit parameter | A transaction-rollup `deposit` entrypoint parameter is not the expected ticket/recipient pair. | `location` (int), `parameter` (expr) |
| `michelson_v1.invalid_tx_rollup_ticket_amount` | permanent | Invalid ticket amount | A ticket amount to deposit is not in the open interval `(0, 2^63)`. | `requested_value` (z) |
| `michelson_v1.sc_rollup_disabled` | permanent | Sc rollup are disabled | A smart-rollup-only Michelson feature is used while that feature is disabled. | `location` (int) |

**Confirmed: three feature-guard conditions have no stable error id.** The
typechecker can additionally reject (a) a value addressing a ZK rollup while ZK
rollups are disabled, (b) a value addressing a `tz5` account while that feature
is disabled, and (c) an ill-formed ZK-rollup deposit-entrypoint parameter
(`script_tc_errors.ml:87,89,91`; the first two arise from address parsing,
`script_ir_translator.ml:1684,1688`, the third from the deposit check `:5081`).
**None of these three is assigned an error id**, unlike
`michelson_v1.sc_rollup_disabled`.
(Identically-named conditions registered at the validation layer, with ids
`validate.operation.zk_rollup_disabled` / `validate.operation.tz5_account_disabled`,
are distinct and carry no payload.) When raised from the typechecker, these three
conditions therefore surface only through the generic `proto.alpha.wrapper`
envelope — with no stable Michelson id and no structured payload.

---

## 6. Global-constants errors (`global_constants_storage.ml:73`)

These relate to the `constant` namespace and the `Register_global_constant`
operation; they affect Michelson because expansion of global constants happens
during script parsing. All have category `branch`; the short ids are
*capitalized* (no `michelson_v1.` prefix), so the full JSON ids are e.g.
`proto.alpha.Expression_too_deep`.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `Expression_too_deep` | branch | Expression too deep | After expanding all referenced constants, the nesting depth exceeds the limit (see [`./07-limits.md`](./07-limits.md)). | *(none)* |
| `Expression_already_registered` | branch | Expression already registered | Registering a constant that is already present. | *(none)* |
| `Badly_formed_constant_expression` | branch | Badly formed constant expression | A `constant` primitive is not followed by a single string hash. | *(none)* |
| `Nonexistent_global` | branch | Tried to look up nonexistent global | A `constant <hash>` references a hash with no registered global (`global_constants_storage.ml:144`). | *(none)* |
| `Expression_too_large` | branch | Expression too large | After expansion, the expression exceeds the size limit (see [`./07-limits.md`](./07-limits.md)). | *(none)* |

---

## 7. Ticket-scanning errors (`ticket_scanner.ml:33`)

Surfaced when scanning Michelson values for tickets (e.g. during ticket
accounting on storage). Both have category `branch`; the short ids are
capitalized, so the full ids are `proto.alpha.Unsupported_non_empty_overlay` and
`proto.alpha.Unsupported_type_operation`.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `Unsupported_non_empty_overlay` | branch | Unsupported non empty overlay | A big-map value with a non-empty in-memory overlay is scanned for tickets. | *(none)* |
| `Unsupported_type_operation` | branch | Unsupported type operation | A type embedding `operation` is scanned for tickets. | *(none)* |

---

## 8. Interpreter-emitted operation errors (`script_interpreter_defs.ml:43`)

Produced by `TRANSFER_TOKENS` targeting a rollup. The short ids carry an
`operation.` prefix, so the full ids are `proto.alpha.operation.rollup_*`.

| id (short) | kind | title | Triggering condition | JSON payload |
|---|---|---|---|---|
| `operation.rollup_invalid_transaction_amount` | permanent | Transaction amount to a rollup must be zero | A transfer to a rollup carries a non-zero `amount`. | *(none)* |
| `operation.rollup_invalid_entrypoint` | permanent | Only the default entrypoint is allowed for rollups | A transfer to a rollup targets a non-default entrypoint. | *(none)* |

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

**JSON rendering of embedded expressions and addresses.** Payload fields that
carry an expression (a type or a value) render as **Micheline canonical JSON**
(`script_repr.ml:41`-`44`, `micheline_encoding.ml`): an integer node is
`{"int":"<decimal>"}`, a string node `{"string":"<s>"}`, a bytes node
`{"bytes":"<hex>"}`, a sequence a bare JSON array `[ … ]`, and a primitive
application `{"prim":"<NAME>","args":[ … ],"annots":[ … ]}` where `args` and
`annots` default to `[]` and are omitted when empty; source locations do not
appear in the JSON form. Payload fields that carry a contract or destination
render as their base58check strings (`tz1…`/`KT1…`/`txr1…`/`sr1…` etc.). This
canonical Micheline JSON form (over the same node kinds and primitive set as
[§2](./02-micheline.md)) is described above; a faithful reimplementation must
reproduce it for error payloads carrying `expr`/`location`/address fields.
