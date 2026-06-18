# Michelson Type System (Tezos protocol `alpha`)

*This is document §3 of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index and scope.*

Unless an absolute path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`.

This document describes the Michelson **type system**: the set of type
primitives, the *properties* of each type (comparable, passable, storable,
pushable, packable, big-map-containing, duplicable), the discipline by which
values and instructions are type-checked, annotations, and the type-size limit.
How each value is written as a Micheline tree is specified in
[`./02b-value-representation.md`](./02b-value-representation.md) and the
byte-level Micheline encoding in [`./02-micheline.md`](./02-micheline.md); the
per-instruction typing rules
are in [`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md); gas in
[`./05-gas-model.md`](./05-gas-model.md); errors in
[`./06-errors.md`](./06-errors.md); limits in [`./07-limits.md`](./07-limits.md).

---

## A. Type primitives

A Michelson **type** is a Micheline expression whose head primitive belongs to
the *type namespace*. There are exactly **34** type primitives. Each has a fixed
argument **arity**; supplying the wrong number of arguments is rejected with
`Invalid_arity (loc, prim, expected, given)`. (Constructors at
`michelson_v1_primitives.ml:166`-`199`, token spellings at `:384`-`417`; arity
checked while parsing a type, `script_ir_translator.ml:548`, arity-error arms at
`:877`-`892`.)

| # | Primitive (token) | Arity | Argument form |
|---|-------------------|-------|---------------|
| 1 | `unit` | 0 | — |
| 2 | `never` | 0 | — |
| 3 | `bool` | 0 | — |
| 4 | `int` | 0 | — |
| 5 | `nat` | 0 | — |
| 6 | `string` | 0 | — |
| 7 | `bytes` | 0 | — |
| 8 | `mutez` | 0 | — |
| 9 | `key_hash` | 0 | — |
| 10 | `key` | 0 | — |
| 11 | `signature` | 0 | — |
| 12 | `timestamp` | 0 | — |
| 13 | `address` | 0 | — |
| 14 | `chain_id` | 0 | — |
| 15 | `option a` | 1 | a type |
| 16 | `pair a b …` | ≥ 2 | a sequence of ≥ 2 types (comb, see below) |
| 17 | `or a b` | 2 | two types |
| 18 | `list a` | 1 | a type |
| 19 | `set a` | 1 | a **comparable** type |
| 20 | `map k v` | 2 | k **comparable**, v any |
| 21 | `big_map k v` | 2 | k **comparable**, v restricted (see B) |
| 22 | `lambda a b` | 2 | two types |
| 23 | `contract a` | 1 | a **passable** type |
| 24 | `operation` | 0 | — |
| 25 | `ticket a` | 1 | a **comparable** type |
| 26 | `sapling_state {ms}` | 1 | a non-negative `Int` memo-size `{ms}` |
| 27 | `sapling_transaction {ms}` | 1 | a non-negative `Int` memo-size `{ms}` |
| 28 | `sapling_transaction_deprecated {ms}` | 1 | memo-size `{ms}` — **legacy only** |
| 29 | `bls12_381_g1` | 0 | — |
| 30 | `bls12_381_g2` | 0 | — |
| 31 | `bls12_381_fr` | 0 | — |
| 32 | `chest` | 0 | — |
| 33 | `chest_key` | 0 | — |
| 34 | `tx_rollup_l2_address` | — | **deprecated; always rejected** |

> Note on the count: the 34 rows above are all the type primitives the protocol
> recognises. Row 28 (`sapling_transaction_deprecated`) is accepted only in
> `legacy` mode (§A.3); row 34 (`tx_rollup_l2_address`) is always rejected.
> (`michelson_v1_primitives.ml:166`-`199`.)

### A.1 `pair` comb form and sequence sugar

`pair` accepts **two or more** arguments. An *n*-ary
`pair t1 t2 … tn` (n ≥ 2) denotes a right-nested *comb* of binary pairs,
unfolded as `pair t1 (pair t2 (… (pair t(n-1) tn)))`. A `pair` with fewer than
2 arguments is rejected with `Invalid_arity (loc, T_pair, 2, …)`.
(`script_ir_translator.ml:670`-`705`, comment at `:689`; arity error at `:891`.)

The same comb encoding governs comb values (`Pair a b c …` data) and the comb
instructions (`PAIR n`, `UNPAIR n`, `GET n`, `UPDATE n`); see
[`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md).

### A.2 `sapling_state` / `sapling_transaction` memo size `{ms}`

The single argument of the three SAPLING types is a **non-negative integer
literal** giving the *memo size*. The argument must be an `Int` node holding a
non-negative value; a non-`Int` node is rejected with `Invalid_kind (…,
[Int_kind], …)` and a bad value with `Invalid_syntactic_constant`. Two sapling
types of the same kind are equal **iff their memo sizes are equal**; the memo
size is *not* counted in type size (see §F). (`parse_memo_size`,
`script_ir_translator.ml:513`-`522`; equality at `:421`-`433`.)

### A.3 Deprecated primitives

- `tx_rollup_l2_address`: always rejected with
  `Deprecated_instruction T_tx_rollup_l2_address`, regardless of `legacy` mode.
  (`script_ir_translator.ml:893`-`894`.)
- `sapling_transaction_deprecated`: accepted **only** in `legacy` mode;
  otherwise rejected with `Deprecated_instruction
  T_sapling_transaction_deprecated`. The non-deprecated `sapling_transaction` is
  always accepted. (`script_ir_translator.ml:847`-`852`, `:843`-`846`.)

`legacy` mode applies only when re-reading already-stored on-chain data (so that
contracts originated under older protocols keep type-checking); freshly
submitted scripts are parsed in non-legacy mode.

---

## B. Type properties (master table)

Whether a type is accepted depends on the **position** in which it appears. Each
position permits or forbids four features anywhere inside the type: the lazy
storage types (`big_map`, `sapling_state`), `operation`, `contract a`, and
`ticket a`. A feature forbidden by a position is forbidden **anywhere** inside
the type, not just at the top — it is rejected even when buried inside a
`pair`, `or`, `option`, `list`, or `map` value. Some containers *change* the
position for their arguments: a `ticket a` requires `a` to be **comparable**,
and a `big_map`'s value may not itself contain lazy storage.

The named positions and which of the four features each permits:

| Position | lazy storage | operation | contract | ticket | Source |
|----------|:---:|:---:|:---:|:---:|--------|
| contract **parameter** / `contract a` argument | ✓ | ✗ | ✓ | ✓ | `:956`-`971` |
| contract **storage** | ✓ | ✗ | ✗ | ✓ | `:1060`-`1070` |
| `lambda` argument / result | ✓ | ✓ | ✓ | ✓ | `:973`-`988` |
| `big_map` **value** | ✗ | ✗ | ✗ | ✓ | `:1010`-`1020` |
| `UNPACK` target type / `PUSH` type | ✗ | ✗ | ✗ | ✗ | `:1022`-`1034`, `:2977` |
| `view` input / output type | ✗ | ✗ | ✓ | ✗ | `:1036`-`1058` |
| comparable (set/map/big_map key, ticket content) | ✗ | ✗ | ✗ | ✗ | `:930`-`954` |

(All positions share one type-acceptance discipline, differing only in which of
the four features they permit, `script_ir_translator.ml:548`; the permission of
each feature propagates unchanged through containers, `:670`-`842`. Packability
of *values* under `PACK` follows a separate rule, `:1072`-`1117`, see §B.5.)

The following table summarises, **for each type primitive**, the seven
observable properties (defined in §B.1–§B.7 below). "✓" = the property holds,
"✗" = it does not, "↑" = "holds iff all components have the property".
This table is authoritative; the per-property sections do not re-list it.

| Type | Comparable | Passable | Storable | Pushable | Packable | bm-value-able | Duplicable |
|------|:--:|:--:|:--:|:--:|:--:|:--:|:--:|
| `unit` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `never` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `bool` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `int` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `nat` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `string` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `bytes` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `mutez` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `key_hash` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `key` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `signature` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `timestamp` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `address` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `chain_id` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `bls12_381_g1` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `bls12_381_g2` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `bls12_381_fr` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `chest` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `chest_key` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `option a` | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ |
| `pair a b` | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ |
| `or a b` | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ |
| `list a` | ✗ | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ |
| `set a` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `map k v` | ✗ | ↑(v) | ↑(v) | ↑(v) | ↑(v) | ↑(v) | ↑(v) |
| `lambda a b` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `contract a` | ✗ | ✓ | ✗ | ✗ | ✗(*) | ✗ | ✓ |
| `ticket a` | ✗ | ✓ | ✓ | ✗ | ✗ | ✓ | **✗** |
| `operation` | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ | ✓ |
| `big_map k v` | ✗ | ✓ | ✓ | ✗ | ✗ | ✗ | ↑(v) |
| `sapling_state {ms}` | ✗ | ✓ | ✓ | ✗ | ✗ | ✗ | ✓ |
| `sapling_transaction {ms}` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `sapling_transaction_deprecated {ms}` | ✗ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

Reading the table:
- `set a` and `map k v` keys are comparable, hence always duplicable/packable;
  only `map`'s **value** carries restrictions, written `↑(v)`.
- (*) `contract a` is forbidden as an `UNPACK`/`PUSH` type but **is** packable as
  a *value* via `PACK` (see §B.5).

### B.1 Comparable

A type is **comparable** when its values admit the protocol's total order (used
by `COMPARE`, `set` membership, and `map`/`big_map` keys). The comparable types
are those marked in the master table: the simple value types
(`never, unit, int, nat, signature, string, bytes, mutez, bool, key_hash, key,
timestamp, chain_id, address`), plus `option a`, `pair a b…`, and `or a b` when
**all** their components are comparable (the `↑` rows); no other type is
comparable.

Comparability is **required** as the element type of `set`, the key type of
`map`/`big_map`, and the content type of `ticket`; a non-comparable type in any
of those positions is rejected with `Comparable_type_expected`. The total order
itself is defined in
[`./04b-instructions-arithmetic-logic.md`](./04b-instructions-arithmetic-logic.md)
(see `COMPARE`). (`is_comparable`, `script_typed_ir.ml:1871`-`1904`; comparable
position `:930`-`954`; order `script_comparable.ml:43`-`89`.)

### B.2 Passable

A type is *passable* if it may be a contract **parameter** type (equivalently,
the argument of `contract a`). Per the parameter row of the position table, a
passable type may contain everything **except** `operation` (an `operation` in a
parameter type is rejected with `Unexpected_operation`).

The top-level `parameter` type additionally has its **entrypoints** checked for
well-formedness (outside `legacy` mode). (`parse_passable_ty`,
`script_ir_translator.ml:956`-`971`; operation rejection `:636`-`640`;
entrypoint check `well_formed_entrypoints`, `:1411`-`1432`.)

### B.3 Storable

A type is *storable* if it may be a contract **storage** type. Per the storage
row of the position table, storage admits the same features as a parameter type
**except** `contract a`, which is rejected with `Unexpected_contract`. This is
the one difference between the two positions: `contract a` is passable but not
storable. (`parse_storage_ty`, `script_ir_translator.ml:1060`-`1070`; contract
rejection `:656`-`669`.)

### B.4 Pushable

A type is *pushable* if it can be the type argument of `PUSH`. A `PUSH` type
admits none of the four features: `operation`, `contract`, `ticket`, `big_map`,
and `sapling_state` (and any type containing one of them) are **not** pushable;
all other types are. The value pushed is parsed forbidding forged tickets and
forged lazy-storage ids (see §C).

> The pushable types are **exactly** the types accepted by `UNPACK` (§B.5): both
> use the same restriction. (Note this is the type accepted by `UNPACK`; `PACK`
> of a *value* is slightly more permissive, accepting `contract` — see §B.5.)

(`script_ir_translator.ml:2977`; forge flags `:2069`-`2082`.)

### B.5 Packable

"Packable" covers two closely related, observably different checks:

1. **The `UNPACK` target type (also the `PUSH` type).** A type is accepted iff
   it contains no `big_map`, `sapling_state`, `operation`, `ticket`, **or
   `contract`**. `contract` is rejected here even though `contract` *values*
   pack (a deliberate restriction, issue tezos/tezos#301).

2. **The value packed by `PACK`.** A value is packable iff its type contains no
   `big_map`, `sapling_state`, `operation`, or `ticket`. `contract` **is**
   allowed here. Each forbidden feature has its own error
   (`Unexpected_lazy_storage`, `Unexpected_operation`, `Unexpected_ticket`,
   `Unexpected_contract`), all wrapped as `Unpackable_type loc`.

So the only difference between the two is `contract`: allowed inside a `PACK`ed
value, never inside the type produced by `UNPACK`. The master-table "Packable"
column records the value-level rule (note (*) on the `contract` row).
(`script_ir_translator.ml:1022`-`1034`; `check_packable`, `:1072`-`1117`.)

### B.6 Big-map-value-able / lazy storage

`big_map` and `sapling_state` are **lazy storage** types. The "bm-value-able"
column of the master table records whether a type may appear as the **value**
type of a `big_map`. The governing facts:

- Lazy storage is accepted only in the parameter, storage, and lambda
  argument/result positions (the three "lazy storage ✓" rows of the position
  table); anywhere else a `big_map`/`sapling_state` is rejected with
  `Unexpected_lazy_storage`. It *may* sit deep inside a `pair`/`or`/`option`/
  `list`/`map` value in those positions, since the permission propagates
  unchanged through containers.
- A `big_map`'s **value** type may not itself contain lazy storage — so **a
  `big_map` cannot be nested inside another `big_map` (or `sapling_state`)** —
  but it may contain `ticket`.
- A `big_map`/`sapling_state` is neither packable nor pushable: allowing it
  would let a contract steal another's lazy-storage id.

(`script_ir_translator.ml:853`-`876`; `big_map` value position `:1010`-`1020`.)

### B.7 Duplicable

A type is *non-duplicable* iff it **is or contains** a `ticket`; every other
type is duplicable (the master-table "Duplicable" column). A `lambda` is
duplicable regardless of its body, and comparable types are always duplicable,
so `set` elements and `map`/`big_map` keys never affect duplicability.

The duplicability check is applied exactly by the two stack-copy instructions:

- `DUP` — copies the top element; fails with `Non_dupable_type (loc, t)` if that
  element is non-duplicable.
- `DUP n` (n ≥ 1) — copies the *n*-th element; `DUP 0` is rejected with
  `Dup_n_bad_argument`, a too-short stack with `Dup_n_bad_stack`, and a
  non-duplicable target with `Non_dupable_type`.

These are the **only** ways to implicitly copy a stack element, so a ticket can
only be moved, split (`SPLIT_TICKET`), or joined (`JOIN_TICKETS`), never
duplicated. (`check_dupable_ty`, `script_ir_translator.ml:194`-`256`; `DUP`
`:2888`-`2889`; `DUP n` `:2913`-`2925`.)

---

## C. Typing of values

Parsing a value checks a Micheline expression **against a target type** and
yields the typed value. The discipline is observable as follows:

- It is **type-directed**: the *expected type* decides which literal forms are
  accepted, so the same Micheline node may be valid at one type and invalid at
  another. On mismatch the error is
  `Invalid_constant (loc, stripped_node, serialized_ty)`.
- Recursion (the nesting depth of the parsed value) is bounded at `10_000`;
  exceeding it fails with `Typechecking_too_many_recursive_calls`. Gas is
  charged per Micheline node (see [§5](./05-gas-model.md)).
- Two "forge" permissions govern values that only the protocol may have created
  — already-existing tickets and already-existing lazy-storage ids. Both are
  **denied** for `PUSH`, `UNPACK`, and storage at origination; both **granted**
  for internal-call parameters and post-origination storage; for user-submitted
  script parameters, forged lazy-storage ids are denied but forged tickets are
  permitted. A forged `big_map`/`sapling_state` is presented as an integer id.
  (`parse_data`, `script_ir_translator.ml:2084`-`…`; mismatch `:2118`-`2122`;
  recursion bound `:2104`-`2107`; forge permissions `:2069`-`2082`; ids
  `:2446`-`2472`, `:2529`.)

Per-type accepted literal forms (how each value is written as a Micheline tree
is specified in [`./02b-value-representation.md`](./02b-value-representation.md)):

| Type | Accepted Micheline form(s) | Source |
|------|----------------------------|--------|
| `unit` | `Prim D_Unit` (no args) | `:2249` |
| `bool` | `Prim D_True` / `Prim D_False` | `:2252` |
| `string` | `String` | `:2253` |
| `bytes` | `Bytes` | `:2254` |
| `int` | `Int` | `:2255` |
| `nat` | `Int` ≥ 0 | `:2256` |
| `mutez` | `Int` in `[0, 2^63−1]` | `:2257` |
| `timestamp` | `Int` (seconds) or RFC-3339 `String` | `:2258`-`2259` |
| `key` | `String` (base58) or `Bytes` | `:2260` |
| `key_hash` | `String` (base58) or `Bytes` | `:2261` |
| `signature` | `String` (base58) or `Bytes` | `:2262`-`2263` |
| `chain_id` | `String` (base58) or `Bytes` | `:2268` |
| `address` | `String` `addr%entrypoint` or `Bytes` | `:2269` |
| `contract a` | same forms as `address`; checked against target type | `:2270`-`2284` |
| `pair a b` | `Prim D_Pair [a; b]` (comb `Pair a b c…` re-folds) | `:2285`-`2290` |
| `or a b` | `Prim D_Left [a]` / `Prim D_Right [b]` | `:2291`-`2295` |
| `option a` | `Prim D_Some [a]` / `Prim D_None` | `:2332`-`2335` |
| `list a` | `Seq` of elements | `:2336`-`2343` |
| `set a` | `Seq`, strictly ascending, no duplicates | `:2400`-`2438` |
| `map k v` | `Seq` of `Prim D_Elt [k; v]`, strictly ascending keys | `:2442`-`2443` |
| `big_map k v` | `Int` id, or `Prim D_Pair [Int id; Seq diff]`, or literal `Seq` of `Elt` | `:2446`-`2472` |
| `lambda a b` | `Seq` (instruction sequence), or `Prim D_Lambda_rec [Seq]` | `:2296`-`2329` |
| `ticket a` | `Prim D_Ticket [ticketer; content; amount]` (internal) | `:2347`-`2389` |
| `operation` | **never** parsed from data — `Unexpected_operation` | `:2264`-`2267` |
| `never` | no valid value — parsing always fails | `:2510` |
| `bls12_381_g1` / `g2` / `fr` | `Bytes` | `:2512`-`2521` |
| `sapling_transaction[_deprecated] {ms}` | `Bytes` (binary tx), memo-size checked | `:2523`-`2528` |
| `sapling_state {ms}` | `Int` id, or empty `Seq []` | `:2529`-`2544` |
| `chest_key` | `Bytes` | `:2550` |
| `chest` | `Bytes` | `:2552` |

Observable `legacy`-mode effects when parsing values:
- annotations on a `map`/`big_map`/`set` element (`Prim D_Elt`) are rejected
  outside `legacy` mode (`:2134`-`2138`, `:2189`-`2193`);
- duplicate or unordered keys are always rejected (`Duplicate_map_keys`,
  `Unordered_map_keys`, e.g. `:2156`-`2160`, `:2212`-`2227`);
- a literal such as `Unit` or `True`/`False` accepts extra annotations only in
  `legacy` mode (e.g. `script_ir_translator.ml:1464`-`1470`).

---

## D. Typing of instructions

An instruction (or instruction sequence) is type-checked against an **input
stack type** and produces an **output stack type**. A *stack type* is an ordered
list of value types, top of stack first. Per-instruction rules in
[`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md) use
the notation:

```
INSTR :  before-stack  ⟶  after-stack
```

read top-of-stack leftmost, e.g. `ADD : int : int : S  ⟶  int : S`.

### D.1 Two outcomes: well-typed vs always-failing

Type-checking a piece of code has two possible outcomes:

- **Typed** — the code is well typed and has a concrete output stack type.
- **Failed** — the code **always** ends with a stack-clearing failure
  (`FAILWITH`). Its output stack is **polymorphic**: it is compatible with *any*
  output stack the surrounding context demands. This models the "bottom" stack:
  a `FAILWITH` terminates the current sequence, so whatever the context expects
  afterwards is satisfied.

`FAILWITH` consumes the top stack element, which must be packable as an
`UNPACK`-type would be (§B.5) — it must contain no `big_map`, `sapling_state`,
`operation`, `ticket`, **or `contract`**. It then yields the always-failing
outcome; no instruction following a `FAILWITH` in a sequence is reachable.
(`script_ir_translator.ml:469`-`474`; `FAILWITH` `:3845`-`3848`.)

### D.2 Branch unification

Branching instructions (`IF`, `IF_NONE`, `IF_LEFT`, `IF_CONS`, `LOOP`,
`LOOP_LEFT`, `MAP`, `ITER`, `DIP`, …) type-check each branch independently and
then **merge** the two outcomes:

| Left branch | Right branch | Result |
|-------------|--------------|--------|
| Typed | Typed | the two output stacks must be **equal**, else `Unmatched_branches (loc, …)` |
| Failed | Failed | Failed (output still polymorphic) |
| Typed | Failed | Typed; the failing branch adopts the typed branch's output |
| Failed | Typed | symmetric |

Two stack types are **equal** when they have the same length and equal element
types, position by position. Type equality is **structural** and **ignores all
annotations** (§E), as well as type-size metadata and sapling memo sizes. For
`LOOP`/`LOOP_LEFT`, the body's output stack must equal the loop's input stack so
the loop is well typed for any number of iterations.

Stack-underflow (an instruction expecting more elements than present) is
reported with a `Bad_stack`-family error, catalogued in
[`./06-errors.md`](./06-errors.md). (`merge_branches`,
`script_ir_translator.ml:485`-`511`; stack/type equality `:446`-`464`,
`:289`-`441`.)

---

## E. Annotations

Annotations are the trailing strings of a `Prim` node (the third Micheline
field). There are **three** kinds, distinguished by the **first character**
(`script_ir_annot.ml:94`-`108`):

| Kind | Leading char | Source |
|------|:---:|-------------|
| type annotation | `:` | `script_ir_annot.ml:33`, `:95`-`100` |
| variable annotation | `@` | `:31`, `:101`-`106` |
| field annotation | `%` | `:35`, `:107` |

### E.1 Lexical rules

- **Length**: a non-empty annotation must have length `1 ≤ len ≤ 255`
  (`max_annot_length = 255`, `script_ir_annot.ml:65`, `:89`-`91`). The empty
  string and any string longer than 255 bytes raise `Unexpected_annotation`.
- **First character after the sigil**: the wildcard form (sigil alone, e.g.
  `:`, `@`, `%`) is allowed (`sub_or_wildcard`, `:78`-`88`). Otherwise the
  first character must be `[a-zA-Z_0-9]` (`:82`-`87`); a `%`-annotation may also
  be just `%` (empty entrypoint) or, in field-annotation positions, the special
  forms below.
- **Remaining characters**: every subsequent character must satisfy
  `is_allowed_char` (`:55`-`57`), i.e. one of `a–z A–Z 0–9 _ . % @`; any other
  character raises `Unexpected_annotation` (`:60`-`62`).
- **Grouping**: when several annotations are attached, all variable annots must
  precede all type annots which must precede all field annots — they may not be
  interleaved (`classify_annot`, `:125`-`148`; error `Ungrouped_annotations`).
- **Multiplicity**: each primitive accepts a fixed number of each annotation
  kind; excess annotations raise `Unexpected_annotation`, and a type position
  rejects any variable or field annotation (`script_ir_annot.ml:165`-`315`).
- Special tokens `@%`, `@%%` (special variable) and `%@` (special field) are
  accepted only in the specific positions that permit them
  (`script_ir_annot.ml:110`-`119`).

### E.2 Semantic effect

In the current protocol annotations are **almost entirely non-semantic**:

- **Type annotations (`:`)** and **variable annotations (`@`)** have **no
  observable effect** whatsoever. They are checked for well-formedness (§E.1)
  and then discarded: they do not participate in type equality (§D), are not
  stored in the typed value, and cannot influence any later behaviour. Any
  re-derivation of `:`/`@` when a value is printed back out is a client concern
  (e.g. `octez-client` unparsing), outside the protocol and out of scope here.
- **Field annotations (`%`)** are **meaningful in exactly one place**: on the
  `or`/`pair` arms of a contract's **parameter** type, where they name
  **entrypoints**. A `%`-annotation there names the corresponding entrypoint; a
  field annotation in any other position has no observable effect.
  (`script_ir_annot.ml:191`-`224`, `script_ir_translator.ml:706`-`765`,
  `:672`, `:687`, `:711`-`712`.)

Entrypoint semantics (default entrypoint, `%default`, well-formedness, lookup by
name) are specified in [`./01-overview.md`](./01-overview.md).

---

## F. Type size and related limits

### F.1 The limit

The maximum type size is **2001**. (`michelson_maximum_type_size`,
`constants_repr.ml:63`.) The value is historical: it was 1000 in older protocols
where the **input** type `pair <parameter> <storage>` was not checked as a whole
(only its two components were), so an effective size of ~2001 was reachable; the
constant was raised to 2001 to match (`constants_repr.ml:57`-`62`).

### F.2 How type size is measured

The size of a type is **the number of type nodes** it contains: a base type has
size 1, and a compound type has size `1 + Σ(sizes of its type arguments)`. So
`option`, `list`, `set`, and `contract` add 1 to their single argument; `pair`,
`or`, `lambda`, `map`, and `big_map` add 1 to the sum of their two arguments.

What **counts**: only the type nodes themselves. What **does not count**:

- **Annotations** (`:`, `@`, `%`).
- The **memo-size argument** of `sapling_state` /
  `sapling_transaction[_deprecated]` — each sapling type is a base type of size
  1, and its `{ms}` integer is not a type node.

(`Type_size`, `script_typed_ir.ml:263`-`300`; sapling sizes `:1757`-`1763`.)

### F.3 Where the check is enforced

A type whose size exceeds 2001 is rejected with
`Type_too_large (loc, 2001)`. The limit applies to **every sub-type**, not only
the whole: the first sub-tree whose own size exceeds 2001 nodes is rejected, so
the reported location is that of the smallest offending sub-type rather than the
enclosing type. (`script_typed_ir.ml:291`-`295`.)

### F.4 Comb-pair and nesting consequences

- An *n*-ary `pair t1 … tn` desugars to `n−1` nested binary pairs (§A.1), so its
  type size is `(n−1)` for the pair nodes plus the sizes of `t1 … tn`. A flat
  comb of *k* base components therefore has size `2k − 1`.
- The 2001 limit bounds the **total** node count of any single type, including
  the synthetic `pair <parameter> <storage>` used for the contract's input;
  deeply nested or very wide comb types are the usual way to hit it.

### F.5 Related limits (pointers)

- `max_allowed_global_constant_depth = 10_000` (`constants_repr.ml:55`) bounds
  the expansion depth of `constant`-primitive references during script
  reading; it is a *global-constants* concern. See
  [`./07-limits.md`](./07-limits.md) (limits) and the global-constants section
  of §8.
- A type nested more than 10000 levels deep is rejected with
  `Typechecking_too_many_recursive_calls` (`script_ir_translator.ml:571`-`572`),
  a bound on nesting depth independent of the type-size limit.
- `max_micheline_node_count = 50_000` and `max_micheline_bytes_limit = 50_000`
  (`constants_repr.ml:51`,`:53`) bound the *Micheline expression* as a whole,
  not the type. See [`./07-limits.md`](./07-limits.md).

---

## Source files

The following reference files (non-normative) back the citations above:

- `michelson_v1_primitives.ml` — type-primitive constructors and token spellings.
- `script_ir_translator.ml` — type parsing in each position, value parsing,
  instruction type-checking, packability, duplicability, branch merging, stack
  and type equality, memo-size parsing.
- `script_typed_ir.ml` / `.mli` — comparability, type-size measurement, type
  metadata.
- `script_comparable.ml` — the comparable total order.
- `script_ir_annot.ml` — annotation lexing and classification.
- `constants_repr.ml` — the type-size limit and the Micheline node/byte limits.
