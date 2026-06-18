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
The byte-level form of each value literal is specified in
[`./02-data-model.md`](./02-data-model.md); the per-instruction typing rules
are in [`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md); gas in
[`./05-gas-model.md`](./05-gas-model.md); errors in
[`./06-errors.md`](./06-errors.md); limits in [`./07-limits.md`](./07-limits.md).

---

## A. Type primitives

A Michelson **type** is a Micheline expression whose head primitive belongs to
the *type namespace*. There are exactly **34** type primitives (the `T_*`
constructors at `michelson_v1_primitives.ml:166`-`199`, token spellings at
`:384`-`417`). Their fixed argument **arity** is enforced by the type parser
`parse_ty` (`script_ir_translator.ml:548`); the arity-error arms are at
`script_ir_translator.ml:877`-`892`.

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

> Note on the count: the source has exactly 34 distinct `T_*` type constructors
> (`michelson_v1_primitives.ml:166`-`199`). Row 28
> (`sapling_transaction_deprecated`) is itself one of them, accepted only in
> `legacy` mode; row 34 (`tx_rollup_l2_address`) is always rejected. The 34
> constructors are: `bool, contract, int, key, key_hash, lambda, list, map,
> big_map, nat, option, or, pair, set, signature, string, bytes, mutez,
> timestamp, unit, operation, address, tx_rollup_l2_address,
> sapling_transaction, sapling_transaction_deprecated, sapling_state, chain_id,
> never, bls12_381_g1, bls12_381_g2, bls12_381_fr, ticket, chest_key, chest`.

### A.1 `pair` comb form and sequence sugar

`pair` accepts **two or more** arguments. `parse_ty` parses the first argument
as the left component and, if more than one argument remains, **re-folds the
tail** into a nested right-associated `pair`: `pair t1 t2 … tn` is unfolded as
`pair t1 (pair t2 (… (pair t(n-1) tn)))`
(`script_ir_translator.ml:670`-`705`, comment at `:689`). Thus an *n*-ary
`pair` denotes a right-nested *comb* of binary pairs. A `pair` with fewer than
2 arguments is rejected with `Invalid_arity (loc, T_pair, 2, …)`
(`script_ir_translator.ml:891`).

The same comb encoding governs comb values (`Pair a b c …` data) and the comb
instructions (`PAIR n`, `UNPAIR n`, `GET n`, `UPDATE n`); see
[`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md).

### A.2 `sapling_state` / `sapling_transaction` memo size `{ms}`

The single argument of the three SAPLING types is a **non-negative integer
literal** giving the *memo size*. It is parsed by `parse_memo_size`
(`script_ir_translator.ml:513`-`522`): the argument must be an `Int` node whose
value is accepted by `Sapling.Memo_size.parse_z`; otherwise the errors
`Invalid_syntactic_constant` (bad value) or `Invalid_kind (…, [Int_kind], …)`
(not an `Int`) are raised. Two sapling types of the same kind are equal **iff
their memo sizes are equal** (`script_ir_translator.ml:421`-`433`); the memo
size is *not* counted in type size (see §F).

### A.3 Deprecated primitives

- `tx_rollup_l2_address`: always rejected by `parse_ty` with
  `Deprecated_instruction T_tx_rollup_l2_address`
  (`script_ir_translator.ml:893`-`894`), regardless of the `legacy` flag.
- `sapling_transaction_deprecated`: accepted **only** when the `legacy` flag is
  set; otherwise `Deprecated_instruction T_sapling_transaction_deprecated`
  (`script_ir_translator.ml:847`-`852`). The non-deprecated
  `sapling_transaction` is always accepted (`:843`-`846`).

The `legacy` flag is set to `true` only when re-reading already-stored on-chain
data (so that contracts originated under older protocols keep type-checking);
freshly submitted scripts are parsed with `legacy = false`.

---

## B. Type properties (master table)

The protocol does not parse "a type" uniformly; it parses a type **in a
position** that allows or forbids certain features. This is implemented by the
single recursive parser `parse_ty` (`script_ir_translator.ml:548`) parameterised
by four boolean flags:

| Flag | Controls |
|------|----------|
| `allow_lazy_storage` | whether `big_map` / `sapling_state` may appear |
| `allow_operation` | whether `operation` may appear |
| `allow_contract` | whether `contract a` may appear |
| `allow_ticket` | whether `ticket a` may appear |

These flags are **propagated unchanged** into the arguments of every *generic*
container (`pair`, `or`, `option`, `list`, `map` value), so a forbidden feature
is forbidden **anywhere** inside the type, not just at the top
(`script_ir_translator.ml:670`-`842`). Some containers *reset* the flags for
their arguments (e.g. `ticket a` parses `a` as a *comparable* type; `big_map k
v` parses `v` with `allow_lazy_storage:false`). The named entry points and the
flag values they pass are:

| Entry point | lazy_storage | operation | contract | ticket | Source |
|-------------|:---:|:---:|:---:|:---:|--------|
| `parse_passable_ty` (parameter, `contract a` arg) | ✓ | ✗ | ✓ | ✓ | `:956`-`971` |
| `parse_storage_ty` (storage) | ✓ | ✗ | ✗ | ✓ | `:1060`-`1070` |
| `parse_any_ty` (lambda arg/ret, etc.) | ✓ | ✓ | ✓ | ✓ | `:973`-`988` |
| `parse_big_map_value_ty` (big_map value) | ✗ | ✗ | ✗ | ✓ | `:1010`-`1020` |
| `parse_packable_ty` (`UNPACK` target type) | ✗ | ✗ | ✗ | ✗ | `:1022`-`1034` |
| `parse_view_input_ty` / `parse_view_output_ty` | ✗ | ✗ | ✓ | ✗ | `:1036`-`1058` |
| `parse_comparable_ty` (set/map/big_map key, ticket content) | ✗ | ✗ | ✗ | ✗ | `:930`-`954` |

`PUSH`'s type argument is parsed with `parse_packable_ty`
(`script_ir_translator.ml:2977`); `PACK`/packability of *values* additionally
goes through `check_packable` (`:1072`-`1117`).

The following table summarises, **for each type primitive**, the seven
observable properties (defined and sourced in §B.1–§B.7 below). "✓" = allowed,
"✗" = forbidden, "↑" = "iff all components have the property". `big_map` (`bm`)
denotes the big-map-containment property.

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

Notes:
- `set a`, `map k v` keys are comparable, hence always duplicable/packable;
  only `map`'s **value** can carry restrictions, written `↑(v)`.
- (*) `contract a` is forbidden in `UNPACK` but **is** packable as a *value*
  via `PACK` (`check_packable ~allow_contract:true`, see §B.5).
- `big_map` and `sapling_state` are lazy storage; both are *passable* and
  *storable* (allowed in both parameter and storage positions, since both use
  `allow_lazy_storage:true`) but **not** allowed as a `big_map` value (no
  nesting) and **not** pushable/packable.

### B.1 Comparable

The comparable-type predicate is `is_comparable`
(`script_typed_ir.ml:1871`-`1904`). The **base** comparable types are exactly:
`never, unit, int, nat, signature, string, bytes, mutez, bool, key_hash, key,
timestamp, chain_id, address` (`:1872`-`1885`). Compound rules:

- `option a` is comparable **iff** `a` is comparable (`:1888`).
- `pair a b` is comparable **iff** both `a` and `b` are comparable (`:1886`,
  via the conjunction `dand` stored as the pair's comparability witness).
- `or a b` is comparable **iff** both `a` and `b` are comparable (`:1887`).
- Every other type (`lambda, list, set, map, big_map, ticket, contract,
  sapling_*, operation, bls12_381_*, chest, chest_key`) is **not** comparable
  (`:1889`-`1904`).

Comparability is required as the *element* type of `set`, the *key* type of
`map`/`big_map`, and the *content* type of `ticket`: the parser calls
`parse_comparable_ty` (`script_ir_translator.ml:930`-`954`), which parses the
node as an ordinary type with **all four flags false** (`:937`-`947`) and then
checks `is_comparable`, raising `Comparable_type_expected` on failure
(`:951`-`954`). The total order on comparable values is defined by
`compare_comparable` (`script_comparable.ml:43`-`89`); see
[`./04b-instructions-arithmetic-logic.md`](./04b-instructions-arithmetic-logic.md) for `COMPARE`.

### B.2 Passable

A type is *passable* if it may be a contract **parameter** type (and,
equivalently, the argument of `contract a`). Passability is enforced by
`parse_passable_ty` (`script_ir_translator.ml:956`-`971`), i.e. `parse_ty` with
`allow_lazy_storage:true, allow_operation:false, allow_contract:true,
allow_ticket:true`. Consequently a parameter type may contain `big_map`,
`sapling_state`, `contract`, `ticket`, but **not** `operation` (rejected with
`Unexpected_operation`, `script_ir_translator.ml:636`-`640`).

The top-level `parameter` type is parsed through
`parse_parameter_ty_and_entrypoints` (`:1411`-`1432`), which wraps
`parse_passable_ty` and additionally checks entrypoint well-formedness
(non-`legacy`) via `well_formed_entrypoints` (`:1427`-`1429`).

### B.3 Storable

A type is *storable* if it may be a contract **storage** type. Enforced by
`parse_storage_ty` (`script_ir_translator.ml:1060`-`1070`): `allow_lazy_storage:
true, allow_operation:false, allow_contract:false, allow_ticket:true`. Hence
storage may contain `big_map`, `sapling_state`, `ticket`, but **not**
`operation` and **not** `contract a` (the latter rejected with
`Unexpected_contract`, `:656`-`669`). This is the key difference from passable:
`contract a` is passable but **not** storable.

### B.4 Pushable

A type is *pushable* if it can be the type argument of `PUSH`. `PUSH` parses its
type with `parse_packable_ty` (`script_ir_translator.ml:2977`), i.e. all four
flags false. Therefore the following are **not** pushable:
`operation, contract, ticket, big_map, sapling_state` (and any type containing
one of them). All other types are pushable. In addition to the type check,
`PUSH` parses the value with `allow_forged_tickets:false` and
`allow_forged_lazy_storage_id:false` (see §C and the comment at
`script_ir_translator.ml:2069`-`2082`).

> Pushability is **identical** to UNPACK-packability of the *type* (both use
> `parse_packable_ty`). The two differ only for `contract`, which is rejected by
> both as a *type*, yet whose *values* are accepted by `PACK` (§B.5).

### B.5 Packable

Two distinct, related checks exist:

1. **Type-level (UNPACK / PUSH).** `parse_packable_ty`
   (`script_ir_translator.ml:1022`-`1034`) parses the post-`UNPACK` type with
   all flags false, and explicitly forbids `contract a` even though `contract`
   values pack: the comment (`:1030`-`1031`) cites issue tezos/tezos#301.

2. **Value-level (PACK).** `check_packable ~allow_contract loc root`
   (`script_ir_translator.ml:1072`-`1117`) walks a *typed* type and fails on:
   `big_map`/`sapling_state` → `Unexpected_lazy_storage` (`:1078`-`1079`);
   `operation` → `Unexpected_operation` (`:1080`); `ticket` →
   `Unexpected_ticket` (`:1096`); `contract` → `Unexpected_contract` **unless**
   `allow_contract` (`:1110`-`1111`). All other base types, and the generic
   containers recursing on their arguments, are accepted. The whole failure is
   wrapped as `Unpackable_type loc` (`:1117`).

The net effect: `PACK` accepts a type **iff** it contains no `big_map`,
`sapling_state`, `operation`, or `ticket`; `contract` is allowed inside a
`PACK`ed value (`~allow_contract:true`) but never inside the type produced by
`UNPACK`.

### B.6 Big-map-value-able / lazy storage

The protocol calls `big_map` and `sapling_state` **lazy storage** (comment
`script_ir_translator.ml:853`-`858`). Their placement rules:

- `big_map k v` and `sapling_state {ms}` are accepted **only** where
  `allow_lazy_storage` is true (`script_ir_translator.ml:859`-`874`); otherwise
  `Unexpected_lazy_storage` (`:875`-`876`). The only entry points with
  `allow_lazy_storage:true` are `parse_passable_ty`, `parse_storage_ty`, and
  `parse_any_ty` (lambda arguments/results) — see the table in §B.
- The **value** type of a `big_map` is parsed by `parse_big_map_value_ty` with
  `allow_lazy_storage:false` (`:1010`-`1020`). Hence **a `big_map` cannot be
  nested inside another `big_map` (or `sapling_state`)**, but may contain
  `ticket` (`allow_ticket:true`). A `big_map` *may*, however, appear inside an
  arbitrary generic container (`pair`, `or`, `option`, `list`, `map` value)
  that itself sits in a passable/storable/any position, because the
  `allow_lazy_storage` flag is propagated unchanged through those containers.
- A `big_map`/`sapling_state` is **not packable** and **not pushable** (it would
  let a contract steal another contract's lazy-storage id; comment
  `:853`-`858`).

### B.7 Duplicable

A type is *non-duplicable* iff it **is or contains** a `ticket`. The check is
`check_dupable_ty` (`script_ir_translator.ml:194`-`256`): every base type and
container returns success **except** `Ticket_t`, which fails with
`Unexpected_ticket loc` (`:225`); the generic containers recurse on their
arguments (`:226`-`252`). `lambda` is treated as duplicable regardless of body
(comment `:232`-`241`). All *comparable* types are duplicable
(`check_dupable_comparable_ty`, `:188`-`192`), so `set` elements and `map`/
`big_map` keys never affect duplicability.

`check_dupable_ty` is invoked exactly by:
- `DUP` (1-ary) — `script_ir_translator.ml:2888`-`2889`, error
  `Non_dupable_type (loc, t)`.
- `DUP n` (n ≥ 1) — `:2913`-`2925`; `DUP 0` is rejected with
  `Dup_n_bad_argument` (`:2913`), `Dup_n_bad_stack` if the stack is too short
  (`:2916`), and `Non_dupable_type` if the duplicated element contains a ticket
  (`:2922`-`2923`).

There is **no other** way to implicitly copy a stack element, so a ticket can
only be moved, split (`SPLIT_TICKET`), or joined (`JOIN_TICKETS`), never
duplicated. Non-duplicable should imply non-packable (comment
`:236`-`239`), which holds since `ticket` is rejected by `check_packable`.

---

## C. Typing of values (`parse_data`)

`parse_data` (`script_ir_translator.ml:2084`-`…`) checks a Micheline expression
**against a target type** and returns the typed value. The judgement is:

```
parse_data : ctxt × ty × node  ⟶  value × ctxt          (may fail)
```

Discipline:

- It is **type-directed**: the *expected type* drives which literal forms are
  accepted; the same Micheline node may be valid at one type and invalid at
  another. On mismatch the error is
  `Invalid_constant (loc, stripped_node, serialized_ty)`
  (`script_ir_translator.ml:2118`-`2122`).
- It consumes `Typecheck_costs.parse_data_cycle` gas per node
  (`:2103`) and bounds recursion at depth `10_000`, failing with
  `Typechecking_too_many_recursive_calls` (`:2104`-`2107`).
- It takes two "forge" permissions: `allow_forged_tickets` and
  `allow_forged_lazy_storage_id`. Both are **false** for `PUSH`, `UNPACK`, and
  storage at origination; **true** for internal-call parameters and
  post-origination storage; for user script parameters,
  `allow_forged_lazy_storage_id` is false but `allow_forged_tickets` is true
  (comment `:2069`-`2082`). A forged `big_map` id appears as a positive `Int`
  (`Big_map_t`, `:2446`-`2472`); a forged `sapling_state` likewise as an `Int`
  id (`:2529`).

Per-type accepted literal forms (the byte-level encodings are specified in
[`./02-data-model.md`](./02-data-model.md)):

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
| `never` | no valid value — `parse_never` always fails | `:2510` |
| `bls12_381_g1` / `g2` / `fr` | `Bytes` | `:2512`-`2521` |
| `sapling_transaction[_deprecated] {ms}` | `Bytes` (binary tx), memo-size checked | `:2523`-`2528` |
| `sapling_state {ms}` | `Int` id, or empty `Seq []` | `:2529`-`2544` |
| `chest_key` | `Bytes` | `:2550` |
| `chest` | `Bytes` | `:2552` |

`legacy`-flag effects observable in `parse_data` include:
- `map`/`big_map`/`set` element `Prim D_Elt` annotations are rejected unless
  `legacy` (`:2134`-`2138`, `:2189`-`2193`);
- duplicate or unordered keys are always rejected (`Duplicate_map_keys`,
  `Unordered_map_keys`, e.g. `:2156`-`2160`, `:2212`-`2227`);
- `parse_unit`/`parse_bool` etc. accept extra annotations only under `legacy`
  (e.g. `parse_unit`, `script_ir_translator.ml:1464`-`1470`).

---

## D. Typing of instructions (`parse_instr`)

An instruction (or instruction sequence) is type-checked against an **input
stack type** and produces an **output stack type**. A *stack type* is a (right-
nested) list of value types: `Bot_t` is the empty stack, `Item_t (ty, rest)`
pushes `ty` on top of `rest` (`script_ir_translator.ml:456`-`457`). Per-
instruction rules in [`./04a-instructions-stack-control.md`](./04a-instructions-stack-control.md) use the
notation:

```
INSTR :  before-stack  ⟶  after-stack
```

read top-of-stack leftmost, e.g. `ADD : int : int : S  ⟶  int : S`.

### D.1 The two-valued judgement (`Typed` vs `Failed`)

Type-checking yields a value of type `judgement`
(`script_ir_translator.ml:469`-`474`):

- `Typed descr` — the code is well typed and `descr.aft` is its concrete output
  stack type;
- `Failed {descr}` — the code **always** ends with a stack-clearing failure
  (`FAILWITH`, or `FAIL`-like). `descr` is **polymorphic in the output stack**:
  it can be instantiated to *any* output stack type. This is how the "bottom"
  stack is modelled: a `FAILWITH` terminates the current sequence and is
  compatible with whatever the surrounding context demands.

`FAILWITH` consumes the top stack element, which must be packable: it is
checked with `check_packable ~allow_contract:false`
(`script_ir_translator.ml:3845`-`3848`), so the top type must contain no
`big_map`, `sapling_state`, `operation`, `ticket`, **or `contract`**. It then
produces a `Failed` judgement. After a `Failed`, no further instruction in the
sequence is reachable.

### D.2 Branch unification

Branching instructions (`IF`, `IF_NONE`, `IF_LEFT`, `IF_CONS`, `LOOP`,
`LOOP_LEFT`, `MAP`, `ITER`, `DIP`, …) type-check each branch independently and
then **merge** the two resulting judgements with `merge_branches`
(`script_ir_translator.ml:485`-`511`):

| Left branch | Right branch | Result |
|-------------|--------------|--------|
| `Typed` | `Typed` | output stacks must be **equal** (`stack_eq`, `:503`); else `Unmatched_branches (loc, …)` (`:496`-`499`) |
| `Failed` | `Failed` | `Failed` (output still polymorphic) (`:505`-`507`) |
| `Typed` | `Failed` | `Typed`; the failing branch is instantiated to the typed branch's output (`:508`-`509`) |
| `Failed` | `Typed` | symmetric (`:510`-`511`) |

`stack_eq` (`:446`-`464`) compares two stack types element-wise using `ty_eq`
(`:289`-`441`), which is a *structural* equality up to type-size metadata and
sapling memo sizes. Type/variable/field **annotations are ignored** by `ty_eq`
(see §E). For `LOOP`/`LOOP_LEFT`, the body's output stack must equal the loop's
input stack so the loop is well typed for any number of iterations.

Stack-underflow (an instruction expecting more elements than present) is
reported with a `Bad_stack`-family error; the exact errors are catalogued in
[`./06-errors.md`](./06-errors.md).

---

## E. Annotations

Annotations are the trailing strings of a `Prim` node (the third Micheline
field). They are parsed by `script_ir_annot.ml`. There are **three** kinds,
distinguished by the **first character** (`script_ir_annot.ml:94`-`108`):

| Kind | Leading char | Constructor |
|------|:---:|-------------|
| type annotation | `:` | `Type_annot` (`script_ir_annot.ml:33`, `:95`-`100`) |
| variable annotation | `@` | `Var_annot` (`:31`, `:101`-`106`) |
| field annotation | `%` | `Field_annot` (`:35`, `:107`) |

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
  kind, checked per-instruction via `check_type_annot`, `check_var_annot`,
  `check_two_var_annot`, `check_constr_annot`, `check_destr_annot`,
  `check_unpair_annot`, `check_var_type_annot` (`:165`-`315`). Excess
  annotations raise `Unexpected_annotation`; a type position rejects any
  variable or field annotation (`check_type_annot`, `:165`-`174`).
- Special tokens `@%`, `@%%` (special var) and `%@` (special field) are accepted
  only when the corresponding `allow_special_*` flag is set
  (`parse_annots`, `:110`-`119`).

### E.2 Semantic effect

In the current protocol annotations are **almost entirely non-semantic**:

- **Type annotations (`:`)** and **variable annotations (`@`)** have **no
  observable effect**. They are syntactically validated (well-formedness only)
  and then discarded; they do **not** participate in type equality (`ty_eq`,
  §D, never inspects them) and are not stored in the typed representation.
- **Field annotations (`%`)** are **meaningful in exactly one place**: on the
  components of the `or`/`pair` structure of a contract's **parameter** type,
  where they define **entrypoint names**. A `%`-annotation on an `or`/`pair`
  arm of the parameter type is extracted (`extract_field_annot`,
  `extract_entrypoint_annot`, `script_ir_annot.ml:191`-`224`) and turned into
  an `Entrypoint.t` by `parse_ty` when called with `ret:Parse_entrypoints`
  (`script_ir_translator.ml:706`-`765`). Field annotations elsewhere are
  removed by `remove_field_annot` before the type is built
  (`script_ir_translator.ml:672`, `:687`, `:711`-`712`) and have no effect.

Entrypoint semantics (default entrypoint, `%default`, well-formedness, lookup by
name) are specified in [`./01-overview.md`](./01-overview.md).

**Confirmed:** type annotations (`:`) and variable annotations (`@`) are parsed
and well-formedness-checked, then semantically **discarded**. The parser maps
them to the nullary tokens `Type_annot`/`Var_annot` (`script_ir_annot.ml:31`-`35`)
that carry no payload; the type/value/instruction translators bind the result
of `check_type_annot`/`check_var_annot` to a throwaway and never read it back
(`script_ir_annot.ml:173`, `:219`-`224`). Only `%`-field annotations are
semantically significant — they alone carry a string (`Field_annot` of a
non-empty string, `:234`, `:281`-`315`) and feed entrypoint derivation. Any
re-derivation of `:`/`@` on output (e.g. by `octez-client` during unparsing) is
a client concern outside the protocol and out of scope here.

---

## F. Type size and related limits

### F.1 The limit

`michelson_maximum_type_size = 2001` (`constants_repr.ml:63`). The accompanying
comment (`constants_repr.ml:57`-`62`) explains the historical value: it was 1000
in older protocols where the **input** type `pair <parameter> <storage>` was not
checked as a whole (only the two components were), so an effective size of ~2001
was reachable; the constant was raised to 2001 to match.

### F.2 How type size is measured

The size of a type is **the number of `ty` nodes** it contains: a base type has
size 1, and a compound type has size `1 + Σ(sizes of its type arguments)`. This
is computed incrementally in the `Type_size` module
(`script_typed_ir.ml:263`-`300`) carried inside each type's `ty_metadata`
(`script_typed_ir.ml:306`):

- `Type_size.one = 1` (`:275`) — every base type.
- `compound1 loc s = of_int loc (1 + s)` (`:297`) — `option`, `list`, `set`,
  `contract`.
- `compound2 loc s1 s2 = of_int loc (1 + s1 + s2)` (`:299`) — `pair`, `or`,
  `lambda`, `map`, `big_map`.

What **counts**: only type-AST nodes. What **does not count**:

- **Annotations** (`:`, `@`, `%`) — not part of `ty_metadata`.
- The **memo-size argument** of `sapling_state` / `sapling_transaction[_deprecated]`
  — these are base types (size 1; `sapling_*_metadata = meta_basic`,
  `script_typed_ir.ml:1757`-`1763`); the `{ms}` integer is not a `ty` node.

### F.3 Where the check is enforced

`of_int loc size` (`script_typed_ir.ml:291`-`295`) raises
`Type_too_large (loc, michelson_maximum_type_size)` whenever `size > 2001`. It
is called by `compound1`/`compound2`, i.e. **every time a compound type is
constructed during parsing**. Because the metadata is built bottom-up by the
`*_t` smart constructors (`pair_t`, `or_t`, `option_t`, …) invoked from
`parse_ty`, the limit is effectively checked at each nesting level; a type
exceeding 2001 nodes is rejected as soon as the offending sub-tree is built.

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
- The type-parser recursion guard `stack_depth > 10000` →
  `Typechecking_too_many_recursive_calls` (`script_ir_translator.ml:571`-`572`)
  bounds parser recursion independently of the type-size limit.
- `max_micheline_node_count = 50_000` and `max_micheline_bytes_limit = 50_000`
  (`constants_repr.ml:51`,`:53`) bound the *Micheline expression* as a whole,
  not the type. See [`./07-limits.md`](./07-limits.md).

---

## Source files

- `michelson_v1_primitives.ml` — type-primitive constructors and token spellings.
- `script_ir_translator.ml` — `parse_ty` and its flag-based variants,
  `parse_data`, `parse_instr`/judgement, `check_packable`, `check_dupable_ty`,
  `merge_branches`, `stack_eq`, `ty_eq`, `parse_memo_size`.
- `script_typed_ir.ml` / `.mli` — `is_comparable`, `ty_metadata`, the
  `Type_size` module, smart type constructors.
- `script_comparable.ml` — the comparable total order.
- `script_ir_annot.ml` — annotation lexing and classification.
- `constants_repr.ml` — `michelson_maximum_type_size`,
  `max_allowed_global_constant_depth`, Micheline node/byte limits.
