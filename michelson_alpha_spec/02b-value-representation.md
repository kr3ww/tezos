# Representation of Typed Values as Micheline

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document specifies how each Michelson **type** writes its **values** as
Micheline trees — the bridge between the typed value language
([§3 type system](./03-type-system.md)) and the Micheline data model
([§2 Micheline](./02-micheline.md)). Producing a Micheline tree from a typed
value is called **unparsing**; the reverse — checking a Micheline tree against a
type to obtain a typed value — is part of [elaboration](./01-overview.md) and is
specified in [§3](./03-type-system.md).

This mapping is what `PACK` serializes and what on-chain storage stores, so
reproducing it exactly is required for byte-identical output. The byte-level
serialization of the resulting Micheline tree is in [§2](./02-micheline.md); the
`PACK`/`UNPACK` instructions are in
[§4c](./04c-instructions-collections-crypto.md).

Source pointers `path:line` are non-normative. In the table below, a bare
`:NNN` is relative to `script_ir_unparser.ml`.

---

## Unparsing modes

A typed value can be unparsed in one of three modes. They differ only in how a
few types are written; for most types all three coincide.

| Mode | Used for | Leaf form for keys/addresses/etc. |
|------|----------|-----------------------------------|
| **Optimized** | on-chain storage and most serialization | compact binary `Bytes` |
| **Optimized_legacy** | `PACK` | like Optimized, but combs are always fully right-nested `Pair`s |
| **Readable** | human-facing output only (not used for on-chain data) | b58check `String` |

Only **Optimized** and **Optimized_legacy** appear in on-chain data
(`script_ir_unparser.ml:32`). The two differ **only** for comb pairs (see
"Combs" below); for every other type they produce the same tree. **Readable** is
never used for on-chain data and is shown only for completeness, in the
"Readable difference" column.

---

## Per-type representation

The table gives, per Michelson type, the unparsed Micheline node. Node shapes use
the AST notation of [§2 A](./02-micheline.md): `Int n` is an `Int` node holding
integer `n`; `String s` / `Bytes b` are leaf nodes holding the given text/bytes;
`Prim(name, [args], [])` is a primitive application; `Seq [e1; …; en]` is a
sequence. Where a cell says a leaf carries a specific byte content, that content
is the protocol's canonical binary form of the underlying value (e.g. a
b58check-decoded key, or a curve point's compressed bytes); the Readable column
shows the alternative shape (typically a b58check `String`) for completeness.

| Michelson type | Optimized Micheline node | Readable difference | Source |
|----------------|---------------------------|---------------------|--------|
| `unit` | `Prim(D_Unit, [], [])` | — | `:189` |
| `int`, `nat` | `Int n` (the integer value) | — | `:191`, `:193` |
| `mutez` | `Int n`, where `n` is the amount in mutez (a non-negative integer in `[0, 2⁶³−1]`) | — | `:251` |
| `bool` | `Prim(D_True,[],[])` / `Prim(D_False,[],[])` | — | `:200-201` |
| `string` | `String s` (the text bytes) | — | `:195-196` |
| `bytes` | `Bytes b` (the raw bytes) | — | `:198` |
| `timestamp` | `Int n`, where `n` is seconds since `1970-01-01T00:00:00Z` (may be negative) | `String` RFC3339 if representable | `:204-212` |
| `address`, `contract` | `Bytes` = (canonical destination bytes) ‖ (entrypoint bytes) | `String` b58check + entrypoint suffix | `:214-237` |
| `key` | `Bytes` = canonical public-key bytes | `String` b58check | `:253-264` |
| `key_hash` | `Bytes` = canonical public-key-hash bytes | `String` b58check | `:266-277` |
| `signature` | `Bytes` = canonical signature bytes | `String` b58check | `:239-249` |
| `chain_id` | `Bytes` = the 4-byte chain identifier | `String` b58check | `:292-303` |
| `bls12_381_g1` | `Bytes` = compressed G1 point bytes | — | `:305-309` |
| `bls12_381_g2` | `Bytes` = compressed G2 point bytes | — | `:311-315` |
| `bls12_381_fr` | `Bytes` = field-element bytes | — | `:317-321` |
| `pair` | nested `Prim(D_Pair, [l; r], [])` (see combs below) | flattened `Prim(D_Pair, [x1;…;xn], [])` | `:335-372` |
| `or` | `Prim(D_Left,[l],[])` / `Prim(D_Right,[r],[])` | — | `:374-382` |
| `option` | `Prim(D_Some,[v],[])` / `Prim(D_None,[],[])` | — | `:384-390` |
| `list` | `Seq [e1; …; en]` (in order) | — | `:552-563` |
| `set` | `Seq [e1; …; en]` (ascending compare order) | — | `:575-586` |
| `map` | `Seq [Prim(D_Elt,[k;v],[]); …]` (ascending key order) | — | `:587-598`, `:728-747` |
| `big_map` (id only) | `Int id` (the big-map identifier) | — | `:599-601` |
| `lambda` | `Seq [instr; …]` (the instruction sequence) | — | `:658-663`, `:749-…` |
| `lambda` (recursive) | `Prim(D_Lambda_rec,[Seq …],[])` | — | `:664-672` |
| `ticket` | `Prim(D_Pair,[addr; Prim(D_Pair,[contents; amount],[])],[])` (legacy comb) | — | `:564-574` |
| `sapling_transaction(_deprecated)` | `Bytes` = canonical Sapling-transaction bytes | — | `:674-689` |
| `sapling_state` | `Int id` (empty) or `Bytes`/`Pair` (with diff) | — | `:690-711` |
| `chest_key` | `Bytes` = canonical chest-key bytes | — | `:712-718` |
| `chest` | `Bytes` = canonical chest bytes | — | `:719-726` |
| `operation` | `Bytes` = canonical internal-operation bytes (trace only) | — | `:279-290` |

### Combs (pairs)

A right-nested chain of pairs (a *comb* of arity `n`) has three possible
unparsed forms (`script_ir_unparser.ml:335-372`). The chosen form depends on the
mode and arity:

- **`Readable`**: always flat — `Prim(D_Pair, [x1; x2; …; xn], [])`
  (`:361-363`, `:364-370` for n=2).
- **`Optimized`**: shortest serialization —
  - n=2 → `Prim(D_Pair,[x1;x2],[])`;
  - n=3 → `Prim(D_Pair,[x1; Prim(D_Pair,[x2;x3],[])],[])`;
  - n≥4 → `Seq [x1; x2; …; xn]` (`:353-360`).
- **`Optimized_legacy`** (the mode used by **`PACK`**): always fully right-nested
  binary pairs — `Prim(D_Pair,[x1; Prim(D_Pair,[x2; …],[])…],[])` for any n
  (`:364-370`, the catch-all branch).

This comb difference is the **only** way Optimized and Optimized_legacy diverge:
to reproduce `PACK` bytes exactly, unparse combs as right-nested `Pair`s, not as
the shorter `Optimized` form.

### Ticket detail

Although there is a `Ticket` data constructor (tag 157), a ticket value is
**unparsed as a comb pair**, not as a `Ticket` node: a ticket with fields
*ticketer*, *contents* and *amount* is emitted as the right-nested comb
`Prim(D_Pair, [ticketer; Prim(D_Pair, [contents; amount], [])], [])`
(`script_ir_unparser.ml:564-574`). On the elaboration (input) side, when forged
tickets are allowed, the 4-argument form
`Prim(D_Ticket, [ticketer; contents_type; contents; amount], _)` is also
accepted, as is the `D_Pair` comb (`script_ir_translator.ml:2369-2389`). So
`Ticket` is an input-accepted shape, not the unparsed output shape.

### Map / set / big_map ordering

`map` and `set` elements are emitted in **ascending Michelson comparison order**
of their keys/elements (`script_ir_unparser.ml:584,588,612-614,644-646`).
Comparison order is the Michelson `COMPARE` total order (defined in
[§4b](./04b-instructions-arithmetic-logic.md)); reproducing it exactly is
required for byte-identical output. A `big_map` with a known id and empty diff is
emitted as just `Int id` (`:599-601`); with a diff it becomes either a `Seq` of
`Prim(D_Elt, …)` nodes or `Prim(D_Pair, [Int id; Seq …], [])` (`:602-657`). See
big maps / lazy storage in [§8](./08-protocol-features.md).

---

## Cross-references

- The Micheline binary encoding of the resulting tree: [§2](./02-micheline.md).
- `PACK` / `UNPACK`: [§4c](./04c-instructions-collections-crypto.md).
- Type properties and value elaboration: [§3](./03-type-system.md).
- Gas charged by unparsing and serialization: [§5](./05-gas-model.md).
