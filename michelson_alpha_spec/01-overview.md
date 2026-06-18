# Michelson (Tezos `alpha`) — Overview, Execution Model and Conventions

*This is document §1 of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index, the pinned-version table, and the
scope of this specification.*

Unless a full path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`.

---

## 1. What a Michelson script is

A Michelson **script** is a Micheline sequence (a `Seq` node, see §4 below)
whose elements are top-level *primitive* nodes. Exactly three top-level
primitives are mandatory and at most one of each is allowed:

| Primitive | Token | Arity | Meaning |
|-----------|-------|-------|---------|
| `K_parameter` | `parameter` | 1 | the contract's parameter type |
| `K_storage`   | `storage`   | 1 | the contract's storage type |
| `K_code`      | `code`      | 1 | the contract's main code (a Michelson instruction sequence) |

A fourth top-level primitive may appear zero or more times:

| Primitive | Token | Arity | Meaning |
|-----------|-------|-------|---------|
| `K_view`  | `view` | 4 | an on-chain view: `view <name:string> <input-ty> <output-ty> <code>` |

These are the only primitives accepted at top level; any other primitive there
is rejected with `Invalid_primitive (loc, [K_parameter; K_storage; K_code;
K_view], name)` (`script_ir_translator.ml:2032`-`2033`). The primitive
constructors are defined at `michelson_v1_primitives.ml:40`-`43`; their token
spellings (`"parameter"`, `"storage"`, `"code"`, `"view"`) at
`michelson_v1_primitives.ml:258`-`261` and `:423`-`426`.

Top-level parsing is performed by `parse_toplevel`
(`script_ir_translator.ml:1975`). Observable rules:

- The top level must be a `Seq`; an `Int`/`String`/`Bytes`/`Prim` at the root
  is rejected with `Invalid_kind (loc, [Seq_kind], …)`
  (`script_ir_translator.ml:1981`-`1984`).
- Each element of the sequence must be a `Prim`; a non-`Prim` element is
  rejected with `Invalid_kind (loc, [Prim_kind], …)`
  (`script_ir_translator.ml:1989`-`1996`).
- `parameter`, `storage`, `code` must each have **exactly one** argument;
  otherwise `Invalid_arity (loc, name, 1, n)`
  (`script_ir_translator.ml:2009`-`2011`). `view` must have **exactly four**
  arguments, else `Invalid_arity (loc, K_view, 4, n)`
  (`script_ir_translator.ml:2029`-`2030`).
- A second occurrence of `parameter`/`storage`/`code` is rejected with
  `Duplicate_field (loc, name)` (`script_ir_translator.ml:2000`, `:2004`,
  `:2008`).
- A missing field is rejected, in this priority order, with
  `Missing_field K_parameter`, then `…K_storage`, then `…K_code`
  (`script_ir_translator.ml:2039`-`2041`).
- The order of the three fields is **not** significant (they are collected by
  name, `script_ir_translator.ml:1986`-`2036`).
- Annotations on `parameter`, `storage` and `code` are rejected
  (`error_unexpected_annot`, `script_ir_translator.ml:2046`-`2048`); annotations
  *inside* the parameter type are how entrypoints are declared (see §3).
- View names: a `view`'s name must be a `String` of length ≤ 31 over the
  charset `[a-zA-Z0-9_.%@]`, else `View_name_too_long` / `Bad_view_name`
  (`script_ir_translator.ml:1951`-`1973`). Duplicate view names give
  `Duplicated_view_name` (`script_ir_translator.ml:2020`). See
  [§8 protocol features](./08-protocol-features.md) for view semantics.

### Type of the main `code` lambda

The `code` field is type-checked as a single lambda from an **input pair** to an
**output pair**:

```
lambda (pair <parameter> <storage>)
       (pair (list operation) <storage>)
```

This is built at `script_ir_translator.ml:5226`-`5231`:
`arg_type_full = pair_t storage_type_loc arg_type storage_type` (input
`pair <parameter> <storage>`) and `ret_type_full = pair_t storage_type_loc
list_operation_t storage_type` (output `pair (list operation) <storage>`).

### Input and output stacks

The `code` lambda runs on a stack that holds **exactly one** element — the input
pair — and must terminate with a stack holding **exactly one** element — the
output pair. At interpretation time the contract is invoked via `interp … code
(arg, old_storage)`, i.e. the accumulator is the pair `(parameter, storage)`,
and the result is the pair `(operations, new_storage)`
(`script_interpreter.ml:1871`-`1877`). Stack notation used throughout this spec
is given in §5.

---

## 2. The execution pipeline (observable)

From the outside, executing a contract call proceeds in two phases.

### 2.1 Parse / typecheck

`parse_script` (`script_ir_translator.ml:5297`, public wrapper at `:6068`)
decodes the script and storage and type-checks them:

1. The lazy `code` expression is force-decoded (paying deserialization gas) at
   `script_ir_translator.ml:5199`-`5204`.
2. **Global constants** in the code are expanded
   (`Global_constants_storage.expand`, `script_ir_translator.ml:5206`); see
   [§8](./08-protocol-features.md).
3. `parse_toplevel` splits the four fields (§1).
4. The parameter type is parsed together with its **entrypoints**
   (`parse_parameter_ty_and_entrypoints`, `script_ir_translator.ml:5211`-`5219`);
   the storage type is parsed (`script_ir_translator.ml:5221`-`5225`).
5. The `code` field is elaborated against
   `lambda (pair param storage) (pair (list operation) storage)`
   (`script_ir_translator.ml:5232`-`5245`).
6. The storage **value** is parsed against the storage type
   (`parse_storage`, `script_ir_translator.ml:5332`-`5340`).

When invoked from a contract call the parser runs in *legacy* mode
(`~legacy:true`) and allows forged tickets / lazy-storage ids already present in
storage (`script_interpreter.ml:1818`-`1842`). Type-checking and the typed type
system are specified in [§3 type system](./03-type-system.md); value parsing and
the Micheline binary encoding in [§2 data model](./02-data-model.md).

### 2.2 Interpret

`Script_interpreter.execute` (`script_interpreter.mli:84`, body
`script_interpreter.ml:1972`; the worker is `execute_any_arg`,
`script_interpreter.ml:1815`) runs the elaborated `code` lambda.

**Inputs to execution.** Besides the `script`, the `entrypoint`, the
`parameter` value, the unparsing `mode`, and the `internal` flag, all
contextual ("blockchain") inputs are supplied through `step_constants`
(`script_interpreter.mli:52`-`61`):

| Field | Type | Observable via |
|-------|------|----------------|
| `sender` | `Destination.t` | `SENDER` |
| `payer`  | `Implicit_account_repr.t` | `SOURCE` |
| `self`   | `Contract_hash.t` | `SELF`, `SELF_ADDRESS`, `BALANCE` target |
| `amount` | `Tez.t` | `AMOUNT` |
| `balance`| `Tez.t` | `BALANCE` |
| `chain_id` | `Chain_id.t` | `CHAIN_ID` |
| `now`    | `Script_timestamp.t` | `NOW` |
| `level`  | `nat` | `LEVEL` |

Additional context-derived inputs are read from the `Alpha_context.t` itself
(e.g. `MIN_BLOCK_TIME`, `VOTING_POWER`, `TOTAL_VOTING_POWER`, `CONTRACT`
resolution, big-map contents). The complete per-instruction list of contextual
reads is in [§4 instructions](./04a-instructions-stack-control.md).

**Outputs of execution.** `execute` returns `execution_result`
(`script_interpreter.mli:40`-`50`, `script_interpreter.ml:1803`-`1813`,
populated at `:1945`-`1957`):

| Field | Meaning |
|-------|---------|
| `storage` | the new storage, unparsed to a `Script.expr` |
| `operations` | the list of internal operations emitted (`TRANSFER_TOKENS`, `CREATE_CONTRACT`, `SET_DELEGATE`, `EMIT`), in interpreter order |
| `lazy_storage_diff` | big-map / lazy-storage diff to apply (or `None`) |
| `ticket_diffs` / `ticket_receipt` | ticket-balance bookkeeping |
| `address_registry_diff` | address-registry additions |
| `balance_updates` | balance updates produced during execution |
| `script` / `code_size` | the re-serialized script and its measured size |

Big maps / lazy storage, tickets, internal operations and events are specified
in [§8 protocol features](./08-protocol-features.md).

If the contract `FAILWITH`s, runs out of gas, or hits any runtime error, no
`execution_result` is produced and an error is returned; runtime errors are
wrapped in `Runtime_contract_error step_constants.self`
(`script_interpreter.ml:1873`-`1881`). All errors are catalogued in
[§6 errors](./06-errors.md).

---

## 3. Entrypoints — the contract-call view

A contract's parameter type may be decorated with **field annotations**
(`%name`), each of which declares a named **entrypoint**. From the caller's
point of view, calling a contract requires a `(target-contract, entrypoint,
parameter)` triple; the protocol resolves the entrypoint to a sub-type of the
parameter type and constructs the full parameter value from it.

- Field annotations are written `%name` on `or`/leaf nodes of the parameter
  type; they are extracted by `extract_entrypoint_annot`
  (`script_ir_annot.ml:219`-`224`), which turns a `%name` field annotation into
  an `Entrypoint.t`.
- During parsing the entrypoint set is computed by
  `parse_parameter_ty_and_entrypoints` (§2.1); at call time the entrypoint is
  resolved by `find_entrypoint` against `arg_type`
  (`script_interpreter.ml:1845`-`1862`). An unknown entrypoint yields a
  `Bad_contract_parameter` (wrapping a "no such entrypoint" error).

### The `default` entrypoint

`default` is the implicit entrypoint that targets the **whole** parameter type.

- The empty string always denotes `default` (`entrypoint_repr.ml:96`-`101`).
- `default` is a reserved name: a `%default` field annotation used where a
  *named* entrypoint is expected is rejected with
  `Unexpected_default loc` (`entrypoint_repr.ml:60`-`73`, `:107`, `:123`).
- In an address suffix, `default` is rendered as the empty suffix: address
  `KT1…%default` is written `KT1…` (no `%…`)
  (`entrypoint_repr.ml:180`-`181`).

### Entrypoint name constraints

An entrypoint name is a string with **1 ≤ length ≤ 31** characters
(`entrypoint_repr.ml:26`-`36`; the `Pre_entrypoint` invariant). Constraints:

- **Length:** maximum 31; a longer name is rejected with `Name_too_long`
  (`entrypoint_repr.ml:46`-`58`, `:93`).
- **Non-empty:** the empty string is *not* an error — it is normalised to
  `default` (`entrypoint_repr.ml:96`-`101`).
- **Charset:** the allowed characters are `[a-zA-Z0-9_.%@]` — the
  `is_allowed_char` predicate shared with annotations
  (`script_ir_annot.ml:55`-`57`); the same predicate is applied to view names
  (`script_ir_translator.ml:1958`-`1961`).

The charset is enforced by the general annotation parser, not by
`entrypoint_repr.ml`. Every annotation — `:` (type), `@` (variable), and `%`
(field) alike — is validated by `parse_annot` (`script_ir_annot.ml:73`-`108`),
which (1) rejects an annotation whose length is `0` or `> 255`
(`max_annot_length`, `:64`); (2) requires the first character (after the leading
sigil) to be in `[a-zA-Z_0-9]`; and (3) checks every remaining character with
`check_char`/`is_allowed_char` against `[a-zA-Z0-9_.%@]` (`:55`-`62`). Because
entrypoint names are derived from `%`-field annotations, no code path can admit
an entrypoint name containing a character outside `[a-zA-Z0-9_.%@]`;
`Entrypoint.of_string`/`of_annot_*` in `entrypoint_repr.ml` additionally enforce
the length ≤ 31 bound and the `default` normalisation rule on top of this.

Detailed annotation syntax and entrypoint derivation rules live in
[§3 type system](./03-type-system.md).

---

## 4. The Micheline node model (notation)

Every Michelson program and every Michelson value is a **Micheline node**. A
node is one of exactly five shapes (`src/lib_micheline/micheline.ml:31`-`35`):

| Shape | Form | Carries |
|-------|------|---------|
| `Int`    | `Int (loc, z)` | an arbitrary-precision integer `z : Z.t` |
| `String` | `String (loc, s)` | a string `s` |
| `Bytes`  | `Bytes (loc, b)` | a byte sequence `b` |
| `Prim`   | `Prim (loc, prim, args, annots)` | a primitive, an ordered list of argument nodes, and a list of annotations |
| `Seq`    | `Seq (loc, nodes)` | an ordered list of nodes |

A Michelson expression as stored on chain is a *canonical* node:
`Michelson_v1_primitives.prim Micheline.canonical`, with integer locations
(`script_repr.mli:35`, `:41`, `:50`-`55`). The set of primitives is the
`Michelson_v1_primitives.prim` enumeration (keywords `K_*`, types `T_*`,
instructions `I_*`, data constructors `D_*`). The full data model and the
Micheline **binary** encoding (needed to specify `PACK`/`UNPACK`) are in
[§2 data model](./02-data-model.md).

---

## 5. Conventions used throughout this spec

### Stack notation

Stacks are written with the **top of stack on the LEFT**:

```
a : b : c : S
```

means `a` is on top, then `b`, then `c`, then the rest `S`. An instruction's
effect is written `before  ⟶  after`, e.g. `SWAP : a : b : S  ⟶  b : a : S`.
The empty stack is written `[]`.

### Typing judgement notation

We write the typing of an instruction `I` as a stack-transformer judgement:

```
I :: ( in-stack-type )  ⟶  ( out-stack-type )
```

where stack types list element types top-first, matching the value-stack
convention above. For data we write `v : T` ("value `v` has type `T`"). The
formal type system, the typed value language, and all type properties
(comparable, passable, storable, pushable, packable, big-map-value,
duplicable) are in [§3 type system](./03-type-system.md).

### Gas notation

Each parsing, typechecking and interpretation step consumes **gas**, accounted
in *milligas* (saturated arithmetic). Whenever a cost is relevant we cite the
named cost function (e.g. `Michelson_v1_gas.Cost_of.Interpreter.*`) and give the
exact formula/number. The full gas model and all numeric tables are in
[§5 gas model](./05-gas-model.md).

### Determinism guarantee

Michelson execution is **fully deterministic** given its inputs: the script,
the entrypoint, the parameter value, the storage value, and the
`step_constants` plus the relevant context reads (§2.2). No instruction
introduces nondeterminism — there is no source of randomness, wall-clock time
(only the deterministic `NOW`/`LEVEL` context values), or I/O. Two
implementations fed identical inputs **must** produce identical outputs
(storage, operation list, diffs) and consume identical gas, or fail with the
same error. (Note: `Stack_overflow` and `Out_of_memory` are deliberately never
caught by the protocol, since they reflect non-deterministic runtime
conditions; a conforming reimplementation must instead respect the explicit
recursion/size limits in [§7 limits](./07-limits.md).)

---

## 6. Map of the rest of the specification

| # | Document | Contents |
|---|----------|----------|
| 1 | [01-overview.md](./01-overview.md) | (this document) execution model, scripts, pipeline, conventions |
| 2 | [02-data-model.md](./02-data-model.md) | Typed values; Micheline **binary** encoding; `PACK`/`UNPACK` byte format |
| 3 | [03-type-system.md](./03-type-system.md) | Types and properties; typing of values; type-size limits; annotations/entrypoints |
| 4 | [04a-instructions-stack-control.md](./04a-instructions-stack-control.md) | Per-instruction typing and operational semantics |
| 5 | [05-gas-model.md](./05-gas-model.md) | Gas accounting, cost-function structure, input-size metrics, numeric tables |
| 6 | [06-errors.md](./06-errors.md) | Every error, trigger condition, and JSON presentation |
| 7 | [07-limits.md](./07-limits.md) | Exhaustive list of limits and their values |
| 8 | [08-protocol-features.md](./08-protocol-features.md) | Big maps / lazy storage, tickets, global constants, views, SAPLING, events, internal operations |
