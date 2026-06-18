# Michelson (Tezos `alpha`) — Overview, Execution Model and Conventions

*This is document §1 of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index, the pinned-version table, and the
scope of this specification.*

Unless a full path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`. Source citations are **non-normative**: they let
a reader cross-check a claim against the pinned reference commit, but the
specification text never depends on them.

---

## Terminology

This specification uses the following terms consistently. They are introduced
here because some differ from the names used inside the reference
implementation.

- **Micheline** is a generic data-description language — like JSON, XML or
  S-expressions — used to write down Michelson programs and values as trees.
  Micheline by itself carries no types and no semantics. Its data model and
  binary encoding are specified in [§2 Micheline](./02-micheline.md).
- **Michelson** is the smart-contract language: an interpreted, statically
  typed, stack-based programming language whose programs and values are written
  as Micheline trees. A Michelson program is a Micheline tree that has been
  checked to be a well-typed Michelson script.
- **Elaboration** is the process of turning a Micheline tree into a well-typed
  Michelson script or value: it checks that the tree is structurally valid,
  resolves and type-checks it, and yields a typed form ready to run. *The
  reference implementation calls this step "parsing" and "type-checking"; this
  document calls it elaboration throughout.* Elaboration is where all static
  (compile-time) errors and limits apply.
- **Execution** (synonyms: **interpreting**, **running**) is the process of
  running an elaborated `code` body on a stack to produce a result. This is
  where all dynamic (run-time) errors and limits apply.
- A **call** is one invocation of a contract's `code` (or of a view's body).
  A call may originate from outside the chain (a manager operation) or from
  inside another contract's execution (an internal operation, §2.2). Each call
  is elaborated (if not already cached, see [§5](./05-gas-model.md)) and then
  executed.

---

## 1. What a Michelson script is

A Michelson **script** is a Micheline sequence whose elements are **toplevel
primitives** — primitive applications that may appear only at the top level of a
script. There are exactly four toplevel primitives:

| Token | Arity | Required | Repeatable | Meaning |
|-------|------:|----------|------------|---------|
| `parameter` | 1 | yes (exactly one) | no | the contract's parameter type |
| `storage`   | 1 | yes (exactly one) | no | the contract's storage type |
| `code`      | 1 | yes (exactly one) | no | the contract's main code (an instruction sequence) |
| `view`      | 4 | no | yes | an on-chain view: `view <name> <input-ty> <output-ty> <code>` |

The structural rules an elaborator enforces on the top level are:

- the top level must be a sequence, and every element of it must be a primitive
  application;
- `parameter`, `storage` and `code` must each appear exactly once, in any
  order, each with one argument; `view` may appear any number of times, each
  with four arguments;
- a missing required field, a repeated `parameter`/`storage`/`code`, a wrong
  argument count, or any primitive other than the four above at the top level
  is rejected;
- `parameter`, `storage` and `code` carry no annotations of their own; the
  annotations that matter appear *inside* the parameter type, where they
  declare entrypoints (§3);
- a `view`'s name is a string of at most 31 characters over the entrypoint
  charset (§3), and two views may not share a name.

The exact errors raised by these checks, and their JSON form, are catalogued in
[§6 errors](./06-errors.md). View semantics are in
[§8 protocol features](./08-protocol-features.md).

### The `code` body, its input and its output

The `code` body is an instruction sequence that is elaborated as a function from
a single input value to a single output value:

```
input  : pair <parameter> <storage>
output : pair (list operation) <storage>
```

Equivalently: `code` runs on a stack holding **exactly one** element, the pair
`(parameter, storage)`, and must terminate with a stack holding **exactly one**
element, the pair `(operations, new_storage)` — the list of internal operations
to emit (§2.2), paired with the new storage value. Stack notation is given in
§5.

---

## 2. The execution pipeline

From the outside, running a contract call proceeds in two phases: **elaboration**
then **execution**.

### 2.1 Elaboration

Before any instruction runs, the script and the storage value are turned from
Micheline into a well-typed Michelson script. Observably, this happens in the
following order, and any error here aborts the call before execution:

1. The `code` Micheline tree is deserialized from its binary form, paying
   deserialization gas (the binary format is in [§2](./02-micheline.md)). When
   the script is already in the contract cache, this step and the rest of
   elaboration are skipped together with their gas — see the contract cache in
   [§5 gas model](./05-gas-model.md).
2. Any **global constants** referenced by the code are expanded in place (see
   [§8](./08-protocol-features.md)).
3. The toplevel fields are separated and checked (§1).
4. The parameter type is elaborated together with its **entrypoints** (§3), and
   the storage type is elaborated.
5. The `code` body is elaborated and type-checked against the function type
   `pair <parameter> <storage> → pair (list operation) <storage>` (§1).
6. The storage **value** is elaborated and checked against the storage type.

Storage values already on chain are elaborated in a permissive mode that accepts
ticket values and lazy-storage identifiers (big-map ids) — these can only have
been produced by the protocol itself in a previous call. The same is not true of
values arriving from outside (call parameters, `UNPACK` inputs), which are
elaborated in a strict mode that forbids such forged values. Elaboration of
values and types is specified in [§3 type system](./03-type-system.md); the
Micheline binary encoding in [§2](./02-micheline.md).

### 2.2 Execution

The second phase runs the elaborated `code` body on its single input pair (§1)
and produces the output pair together with the side effects collected during
the run.

**Contextual inputs.** Beyond the script, the storage, and the entrypoint and
parameter chosen by the caller (§3), a call can read the following values from
the blockchain context. Each is read by the instruction(s) listed; the value
each instruction pushes has a Michelson type, whose exact domain is defined in
[§3 type system](./03-type-system.md).

| Read by | Michelson type | Value provided |
|---------|----------------|----------------|
| [`NOW`](./04d-instructions-blockchain-tickets.md) | [`timestamp`](./03-type-system.md) | the block's timestamp (seconds since the Unix epoch) |
| [`LEVEL`](./04d-instructions-blockchain-tickets.md) | [`nat`](./03-type-system.md) | the block level at which the call runs |
| [`AMOUNT`](./04d-instructions-blockchain-tickets.md) | [`mutez`](./03-type-system.md) | the amount transferred to the contract by this call |
| [`BALANCE`](./04d-instructions-blockchain-tickets.md) | [`mutez`](./03-type-system.md) | the contract's spendable balance, *including* `AMOUNT` |
| [`SENDER`](./04d-instructions-blockchain-tickets.md) | [`address`](./03-type-system.md) | the immediate caller of this contract |
| [`SOURCE`](./04d-instructions-blockchain-tickets.md) | [`address`](./03-type-system.md) | the implicit account that signed and pays for the top-level operation |
| [`SELF_ADDRESS`](./04d-instructions-blockchain-tickets.md) / [`SELF`](./04d-instructions-blockchain-tickets.md) | [`address`](./03-type-system.md) / [`contract`](./03-type-system.md) | the contract currently executing |
| [`CHAIN_ID`](./04d-instructions-blockchain-tickets.md) | [`chain_id`](./03-type-system.md) | the identifier of the chain |

Further context is not supplied up front but read on demand by specific
instructions: the minimum block time ([`MIN_BLOCK_TIME`](./04d-instructions-blockchain-tickets.md)),
voting power ([`VOTING_POWER`](./04d-instructions-blockchain-tickets.md),
[`TOTAL_VOTING_POWER`](./04d-instructions-blockchain-tickets.md)), the
existence and type of another contract ([`CONTRACT`](./04d-instructions-blockchain-tickets.md)),
and big-map contents. Each such read is specified at its instruction in
[§4 instructions](./04a-instructions-stack-control.md).

**Outputs.** A successful call produces:

| Output | Meaning |
|--------|---------|
| new storage | the new storage value, of the contract's declared storage type |
| operations | the ordered list of internal operations the call emitted — `TRANSFER_TOKENS`, `CREATE_CONTRACT`, `SET_DELEGATE` and events (`EMIT`) — in interpreter order (see [§8](./08-protocol-features.md)) |
| lazy-storage diff | the changes to big maps / lazy storage to apply (absent if none) |
| ticket updates | the net changes to ticket balances, and the ticket receipt |
| balance updates | the mutez balance movements produced by the call |

Two further size measures are produced but are **not** results of the Michelson
computation itself:

- The **new storage** value is re-serialized and its byte size measured; this
  size feeds storage-burn accounting and is observable to the external caller
  through balance updates. The contract **code** is *not* re-serialized — it
  cannot change during a call — so it does not contribute here.
- An in-memory **script size** (a node-count metric, not a byte count) is
  computed and used to maintain the contract cache; it has no effect other than
  on the gas of *later* calls to the same contract (see the cache in
  [§5](./05-gas-model.md)).

Big maps / lazy storage, tickets, internal operations and events are specified
in [§8 protocol features](./08-protocol-features.md).

**Failure.** If the contract executes `FAILWITH`, runs out of gas, or hits any
other run-time error, the call produces **no** output and an error is returned
instead. An error raised while interpreting a contract's own code is wrapped in
a `Runtime_contract_error` carrying the address of the contract that failed.
All errors and their JSON presentation are in [§6 errors](./06-errors.md).

---

## 3. Entrypoints

A contract's parameter type may be decorated with **field annotations**
(`%name`), each of which declares a named **entrypoint** — a named way to call
the contract that targets a part of the parameter type rather than the whole of
it. From the caller's point of view, a call supplies a triple
`(target contract, entrypoint, argument)`: the protocol checks that the
contract has that entrypoint, that the argument has the entrypoint's type, and
builds the full parameter value around the argument.

### How entrypoints are derived from the parameter type

The entrypoints of a contract are determined entirely by the field annotations
in its parameter type:

- A field annotation `%name` placed on a node of the parameter type declares an
  entrypoint named `name` whose **argument type is the type of that node**.
- Field annotations declare entrypoints when they sit on the parameter type's
  root or on the branches of its `or` nodes; resolving a call descends the `or`
  structure looking for the requested name. (A `%name` on a node that no `or`
  path can reach does not yield a usable entrypoint.)
- Two distinct nodes may not carry the same entrypoint name; a repeated name is
  rejected at elaboration (`Duplicate_entrypoint`, [§6](./06-errors.md)).
- Calling a contract with an entrypoint it does not declare fails the call
  (reported as a bad-contract-parameter error, [§6](./06-errors.md)).

### The `default` entrypoint

`default` is the entrypoint used when a caller supplies **no** entrypoint: an
address written without an entrypoint suffix, and a transfer that names no
entrypoint, both target `default`. In an address, `default` is exactly the empty
suffix — `KT1…` and `KT1…%default` denote the same target.

What `default` *targets* depends on the parameter type:

- If the parameter type carries **no** explicit `%default` annotation anywhere,
  then `default` targets the **whole** parameter type. This is the common case:
  a contract with no entrypoint annotations is called by passing a value of its
  full parameter type.
- If the parameter type carries an explicit `%default` annotation on some node,
  then `default` targets **that node's type** instead of the whole parameter
  type. (In this case the elaborator also checks that every other entrypoint
  remains reachable.)

`default` is reserved: writing `%default` where a *named* entrypoint is required
elsewhere (for instance as the entrypoint of a value being constructed) is
rejected (`Unexpected_default`, [§6](./06-errors.md)).

### Entrypoint names

An entrypoint name is a non-empty string of at most **31** characters drawn from
the annotation charset; the empty string is not an error but denotes `default`.
The exact length limit, charset, and the rules shared with annotations are
listed in [§7 limits](./07-limits.md) and detailed, together with annotation
syntax, in [§3 type system](./03-type-system.md).

---

## 4. The Micheline node model (notation)

Every Michelson program and every Michelson value is written as a **Micheline
node**. A node is one of exactly five shapes:

| Shape | Carries |
|-------|---------|
| `Int`    | an arbitrary-precision integer |
| `String` | a byte string |
| `Bytes`  | a byte sequence |
| `Prim`   | a primitive, an ordered list of argument nodes, and a list of annotations |
| `Seq`    | an ordered list of nodes |

The primitives are drawn from a fixed set (keywords, types, instructions, and
data constructors). The full Micheline data model and its **binary** encoding —
needed to specify `PACK`/`UNPACK` — are in [§2 Micheline](./02-micheline.md);
how each Michelson type's values are written as Micheline is in
[§2b value representation](./02b-value-representation.md).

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
type system, the typed value language, and all type properties (comparable,
passable, storable, pushable, packable, big-map-value, duplicable) are in
[§3 type system](./03-type-system.md).

### Gas notation

Each elaboration and execution step consumes **gas**, accounted in *milligas*
(`1 gas = 1000 milligas`) as a non-negative integer. Whenever a cost is relevant
this spec gives the exact formula or number consumed. The full gas model and all
numeric cost tables are in [§5 gas model](./05-gas-model.md).

### Determinism guarantee

Michelson execution is **fully deterministic** given its inputs: the script, the
entrypoint, the parameter value, the storage value, and the contextual
blockchain inputs plus the relevant context reads (§2.2). No instruction
introduces nondeterminism — there is no source of randomness, wall-clock time
(only the deterministic `NOW`/`LEVEL` values), or I/O. Two implementations fed
identical inputs **must** produce identical outputs (storage, operation list,
diffs) and consume identical gas, or fail with the same error. (`Stack_overflow`
and `Out_of_memory` are deliberately never caught by the protocol, since they
reflect non-deterministic runtime conditions; a conforming reimplementation must
instead respect the explicit recursion/size limits in [§7 limits](./07-limits.md).)

---

## 6. Map of the rest of the specification

| # | Document | Contents |
|---|----------|----------|
| 1 | [01-overview.md](./01-overview.md) | (this document) execution model, scripts, pipeline, conventions |
| 2 | [02-micheline.md](./02-micheline.md) | The Micheline data model and its **binary** encoding |
| 2b | [02b-value-representation.md](./02b-value-representation.md) | How each Michelson type's values are written as Micheline |
| 3 | [03-type-system.md](./03-type-system.md) | Types and properties; typing of values; type-size limits; annotations/entrypoints |
| 4 | [04a-instructions-stack-control.md](./04a-instructions-stack-control.md) | Per-instruction typing and operational semantics (`04a`–`04d`) |
| 5 | [05-gas-model.md](./05-gas-model.md) | Gas accounting, the contract cache, cost-function structure, numeric tables |
| 6 | [06-errors.md](./06-errors.md) | Every error, trigger condition, and JSON presentation |
| 7 | [07-limits.md](./07-limits.md) | Exhaustive list of limits and their values |
| 8 | [08-protocol-features.md](./08-protocol-features.md) | Big maps / lazy storage, tickets, global constants, views, SAPLING, events, internal operations |
