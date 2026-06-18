# Data Model and Micheline Binary Encoding

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document describes the **Micheline** data model and its **binary**
serialization. The textual (concrete) Micheline syntax is **out of scope**.

All source citations are given as `path:line`, relative to
`src/proto_alpha/lib_protocol` unless the path is absolute.

---

## A. The Micheline AST

Every Michelson **type**, **value** and **code** fragment is a single Micheline
expression. Micheline is a small generic tree language; Michelson is the
instantiation of Micheline where the primitive set is the Michelson primitive
set (Section B).

A Micheline node is one of exactly **four** kinds
(`/home/cue/git/tezos/src/lib_micheline/micheline.ml`, type `node`):

| Kind     | Payload                                                                 |
|----------|------------------------------------------------------------------------|
| `Int`    | an arbitrary-precision signed integer (OCaml `Z.t`)                     |
| `String` | a sequence of bytes interpreted as text (an OCaml `string`)            |
| `Bytes`  | a raw byte sequence                                                     |
| `Prim`   | a primitive: a primitive name, an ordered list of argument nodes, and an ordered list of annotation strings |
| `Seq`    | an ordered list (sequence) of nodes                                    |

(That is four *atomic/aggregate* kinds where `Prim` and `Seq` are the structural
ones; the binary format below assigns each its own tag.)

Each node also carries a *location*, which is purely a parsing/error-reporting
artifact: the canonical (on-chain) form strips locations
(`micheline_encoding.ml:244`, `conv root (fun node -> strip_locations node)`),
so locations are **not** observable in serialized data and are ignored here.

Within the protocol, the primitive name of a `Prim` is a value of the
enumerated type `prim` (Section B), not a free string. Parsing a free string to
a `prim` and back is done by `prim_of_string` / `string_of_prim`
(`michelson_v1_primitives.ml:420`, `:257`). An unknown name yields
`Unknown_primitive_name`; a name that is not all-uppercase, all-lowercase or
capitalized yields `Invalid_case` (`michelson_v1_primitives.ml:584-586`,
`:245-255`).

---

## B. The Michelson primitive set and its numeric tags

### Namespaces

Every primitive belongs to a **namespace**, identified by the first letter of
its constructor and by a one-letter code (`michelson_v1_primitives.ml:204-243`,
`:861-866`):

| Code | Namespace               | Constructor prefix | Examples                       |
|------|-------------------------|--------------------|--------------------------------|
| `K`  | Keyword                 | `K_`               | `parameter`, `storage`, `code`, `view` |
| `D`  | Constant (data)         | `D_`               | `Pair`, `Left`, `True`, `Elt`, `Ticket` |
| `I`  | Instruction             | `I_`               | `ADD`, `PUSH`, `PACK`          |
| `T`  | Type                    | `T_`               | `int`, `pair`, `list`          |
| `H`  | Constant hash           | `H_`               | `constant`                     |

The string name of a primitive is fixed by `string_of_prim`
(`michelson_v1_primitives.ml:257-418`); e.g. `K_parameter -> "parameter"`,
`I_ADD -> "ADD"`, `T_int -> "int"`, `D_Pair -> "Pair"`, `H_constant ->
"constant"`.

### How the tag is assigned

The primitive name in a `Prim` is serialized by `prim_encoding`
(`michelson_v1_primitives.ml:620-820`), defined as
`Data_encoding.string_enum [ (name, constructor); … ]`.

`string_enum` numbers cases by their **position in the list**, starting at 0
(`/home/cue/git/tezos/data-encoding/src/encoding.ml:633-643`: it builds an array
`arr` from the case list and records `(str, ind)` with `ind` the 0-based index).

The on-wire width is chosen by `enum_size = unsigned_range_to_size (Array.length
arr)` (`/home/cue/git/tezos/data-encoding/src/binary_size.ml:108`,
`:73-75`): with `length ≤ 255` the width is **`Uint8`** (one byte). The current
list has **161** entries (indices 0–160), so the primitive tag is **a single
unsigned byte** (`binary_writer.ml:198-205` writes `uint8`).

> **Critical:** the tag order is the order of `prim_encoding`'s list, **not**
> the declaration order of the `type prim` variant. New primitives are always
> appended (`michelson_v1_primitives.ml:626`, `:818`), so existing tags never
> change.

> **Forward-looking note (confirmed):** the tag width is computed by
> `enum_size arr = unsigned_range_to_size (Array.length arr)`
> (`binary_size.ml:108`, `:75`), which returns `Uint8` for a count ≤ 255,
> `Uint16` for ≤ 65535, and `Uint30` otherwise. Were the primitive list ever
> to reach 256 entries the width would become a 2-byte big-endian `Uint16`,
> changing the encoding of *all* `Prim` nodes. At this pin the list has 161
> entries, firmly in the one-byte (`Uint8`) regime. **Sequences are unaffected
> by this:** a `Seq` is always length-prefixed by a 4-byte `Uint30`
> *byte-length* (see "Seq (sequence)" below), independent of element count.

### Complete tag table (decimal tag → name)

Extracted verbatim from `prim_encoding` (`michelson_v1_primitives.ml:627-817`).
The byte written for the primitive equals the decimal value below.

| Tag | Name | Tag | Name | Tag | Name | Tag | Name |
|----:|------|----:|------|----:|------|----:|------|
| 0  | `parameter` | 1  | `storage` | 2  | `code` | 3  | `False` |
| 4  | `Elt` | 5  | `Left` | 6  | `None` | 7  | `Pair` |
| 8  | `Right` | 9  | `Some` | 10 | `True` | 11 | `Unit` |
| 12 | `PACK` | 13 | `UNPACK` | 14 | `BLAKE2B` | 15 | `SHA256` |
| 16 | `SHA512` | 17 | `ABS` | 18 | `ADD` | 19 | `AMOUNT` |
| 20 | `AND` | 21 | `BALANCE` | 22 | `CAR` | 23 | `CDR` |
| 24 | `CHECK_SIGNATURE` | 25 | `COMPARE` | 26 | `CONCAT` | 27 | `CONS` |
| 28 | `CREATE_ACCOUNT` | 29 | `CREATE_CONTRACT` | 30 | `IMPLICIT_ACCOUNT` | 31 | `DIP` |
| 32 | `DROP` | 33 | `DUP` | 34 | `EDIV` | 35 | `EMPTY_MAP` |
| 36 | `EMPTY_SET` | 37 | `EQ` | 38 | `EXEC` | 39 | `FAILWITH` |
| 40 | `GE` | 41 | `GET` | 42 | `GT` | 43 | `HASH_KEY` |
| 44 | `IF` | 45 | `IF_CONS` | 46 | `IF_LEFT` | 47 | `IF_NONE` |
| 48 | `INT` | 49 | `LAMBDA` | 50 | `LE` | 51 | `LEFT` |
| 52 | `LOOP` | 53 | `LSL` | 54 | `LSR` | 55 | `LT` |
| 56 | `MAP` | 57 | `MEM` | 58 | `MUL` | 59 | `NEG` |
| 60 | `NEQ` | 61 | `NIL` | 62 | `NONE` | 63 | `NOT` |
| 64 | `NOW` | 65 | `OR` | 66 | `PAIR` | 67 | `PUSH` |
| 68 | `RIGHT` | 69 | `SIZE` | 70 | `SOME` | 71 | `SOURCE` |
| 72 | `SENDER` | 73 | `SELF` | 74 | `STEPS_TO_QUOTA` | 75 | `SUB` |
| 76 | `SWAP` | 77 | `TRANSFER_TOKENS` | 78 | `SET_DELEGATE` | 79 | `UNIT` |
| 80 | `UPDATE` | 81 | `XOR` | 82 | `ITER` | 83 | `LOOP_LEFT` |
| 84 | `ADDRESS` | 85 | `CONTRACT` | 86 | `ISNAT` | 87 | `CAST` |
| 88 | `RENAME` | 89 | `bool` | 90 | `contract` | 91 | `int` |
| 92 | `key` | 93 | `key_hash` | 94 | `lambda` | 95 | `list` |
| 96 | `map` | 97 | `big_map` | 98 | `nat` | 99 | `option` |
| 100 | `or` | 101 | `pair` | 102 | `set` | 103 | `signature` |
| 104 | `string` | 105 | `bytes` | 106 | `mutez` | 107 | `timestamp` |
| 108 | `unit` | 109 | `operation` | 110 | `address` | 111 | `SLICE` |
| 112 | `DIG` | 113 | `DUG` | 114 | `EMPTY_BIG_MAP` | 115 | `APPLY` |
| 116 | `chain_id` | 117 | `CHAIN_ID` | 118 | `LEVEL` | 119 | `SELF_ADDRESS` |
| 120 | `never` | 121 | `NEVER` | 122 | `UNPAIR` | 123 | `VOTING_POWER` |
| 124 | `TOTAL_VOTING_POWER` | 125 | `KECCAK` | 126 | `SHA3` | 127 | `PAIRING_CHECK` |
| 128 | `bls12_381_g1` | 129 | `bls12_381_g2` | 130 | `bls12_381_fr` | 131 | `sapling_state` |
| 132 | `sapling_transaction_deprecated` | 133 | `SAPLING_EMPTY_STATE` | 134 | `SAPLING_VERIFY_UPDATE` | 135 | `ticket` |
| 136 | `TICKET_DEPRECATED` | 137 | `READ_TICKET` | 138 | `SPLIT_TICKET` | 139 | `JOIN_TICKETS` |
| 140 | `GET_AND_UPDATE` | 141 | `chest` | 142 | `chest_key` | 143 | `OPEN_CHEST` |
| 144 | `VIEW` | 145 | `view` | 146 | `constant` | 147 | `SUB_MUTEZ` |
| 148 | `tx_rollup_l2_address` | 149 | `MIN_BLOCK_TIME` | 150 | `sapling_transaction` | 151 | `EMIT` |
| 152 | `Lambda_rec` | 153 | `LAMBDA_REC` | 154 | `TICKET` | 155 | `BYTES` |
| 156 | `NAT` | 157 | `Ticket` | 158 | `IS_IMPLICIT_ACCOUNT` | 159 | `INDEX_ADDRESS` |
| 160 | `GET_ADDRESS_INDEX` | | | | | | |

**161 primitives total (tags 0–160).**

### Deprecation / availability

`prim_encoding` accepts *all* 161 names in any expression; deprecation and
availability are enforced **later**, during typechecking/parsing, not in the
Micheline (de)serialization layer. For example `I_TICKET_DEPRECATED` (tag 136),
`T_sapling_transaction_deprecated` (tag 132) and a number of names that are
*never* valid Michelson (e.g. `I_STEPS_TO_QUOTA` tag 74, `I_CREATE_ACCOUNT` tag
28, `I_CAST` tag 87, `I_RENAME` tag 88, `T_tx_rollup_l2_address` tag 148) are
still part of the encoding for backward compatibility, but are rejected by the
typechecker. The acceptance/deprecation rules are part of the type system and
are documented elsewhere; the binary codec itself is agnostic to them.

---

## C. Micheline binary format

The on-chain expression encoding used by the protocol is
`Script.expr_encoding` (`script_repr.ml:41-44`):

```ocaml
Micheline.canonical_encoding ~variant:"michelson_v1" Michelson_v1_primitives.prim_encoding
```

Inside the protocol environment, `Micheline.canonical_encoding` is
`canonical_encoding_v2` (`/home/cue/git/tezos/src/lib_protocol_environment/environment_V17.ml:1189-1190`),
i.e. semantics **V2** of the generic Micheline encoding defined in
`/home/cue/git/tezos/src/lib_micheline/micheline_encoding.ml:45-247`. All
byte-level facts below come from that file and from the underlying
`data-encoding` library (paths under
`/home/cue/git/tezos/data-encoding/src/`).

### Node tag byte

Every node begins with **one unsigned byte** selecting its shape
(`micheline_encoding.ml:157-242`, a `union ~tag_size:` Uint8`):

| Tag (dec / hex) | Node shape |
|----:|------------|
| 0  / 0x00 | `Int` |
| 1  / 0x01 | `String` |
| 2  / 0x02 | `Seq` (sequence) |
| 3  / 0x03 | `Prim`, 0 args, no annots |
| 4  / 0x04 | `Prim`, 0 args, with annots |
| 5  / 0x05 | `Prim`, 1 arg, no annots |
| 6  / 0x06 | `Prim`, 1 arg, with annots |
| 7  / 0x07 | `Prim`, 2 args, no annots |
| 8  / 0x08 | `Prim`, 2 args, with annots |
| 9  / 0x09 | `Prim`, general case (any arg count, with annots) |
| 10 / 0x0A | `Bytes` |

Citations: Int `Tag 0` (`:161`), String `Tag 1` (`:162`), Seq `Tag 2` (`:163`),
Prim 0-args/no-annots `Tag 3` (`:165-171`), Prim 0-args/annots `Tag 4`
(`:172-183`), Prim 1-arg/no-annots `Tag 5` (`:184-192`), Prim 1-arg/annots `Tag
6` (`:193-206`), Prim 2-args/no-annots `Tag 7` (`:207-221`), Prim
2-args/annots `Tag 8` (`:222-238`), Prim general `Tag 9` (`:239-240`), Bytes
`Tag 10` (`:241`).

The serializer/parser **chooses the most specific** shape: a `Prim` with the
exact pattern `(prim, [], [])`, `(prim, [], annots)`, `(prim, [arg], [])`,
`(prim, [arg], annots)`, `(prim, [a;b], [])`, `(prim, [a;b], annots)` uses tags
3–8 respectively; everything else (≥ 3 args, or an unusual shape) uses tag 9
(`micheline_encoding.ml:170,182,191,204,218,234,239`).

### Int (`Z`)

After tag byte `0x00`, the integer is a variable-length, sign-and-magnitude,
little-endian-by-group encoding (`data-encoding/src/binary_writer.ml:164-187`,
function `z`):

- **Zero** is encoded as the single byte `0x00`
  (`binary_writer.ml:167`: `if Z.equal v Z.zero then uint8 state 0x00`).
- For non-zero `v`, let `m = |v|`. Bits of `m` are emitted in groups, low bits
  first:
  - **First byte** (`binary_writer.ml:174-179`):
    - bit 7 (`0x80`) = **continuation**: set iff `m` needs more than 6 bits
      (`numbits(m) > 6`);
    - bit 6 (`0x40`) = **sign**: set iff `v < 0`;
    - bits 5..0 = the **lowest 6 bits** of `m`.
  - **Subsequent bytes** (`binary_writer.ml:180-187`):
    - bit 7 (`0x80`) = continuation: set on every byte except the last;
    - bits 6..0 = the **next 7 bits** of `m`.
  - The last byte clears bit 7.

So the first byte holds 6 magnitude bits, each further byte holds 7. There is no
zig-zag; the sign is an explicit bit in the first byte only.

Worked examples:
- `0` → `00`.
- `1` → `01` (sign 0, cont 0, magnitude `000001`).
- `-1` → `41` (sign bit `0x40` set).
- `63` (`0b111111`, fits in 6 bits) → `3F`.
- `64` (`0b1000000`, 7 bits → needs continuation) → first byte `0x80 | 0x00 =
  0x80`, second byte `0x01` → `80 01`.

> Note: this is the **`Z` (signed)** scheme. The unrelated **`N` (natural)**
> scheme used elsewhere by `data-encoding` (`binary_writer.ml:146-162`) has no
> sign bit and puts 7 magnitude bits in *every* byte. Micheline `Int` always
> uses the signed `Z` scheme above.

### String

After tag byte `0x01`: a **4-byte big-endian unsigned length** (number of
bytes), followed by exactly that many raw bytes of the string payload.

The encoding is `Data_encoding.string` (`micheline_encoding.ml:48`), i.e.
`dynamic_size ?kind=`Uint30` (Variable.string …)`
(`data-encoding/src/encoding.ml:616-619`). `Dynamic_size` with the default
`Uint30` writes a placeholder 4-byte length, then patches it with
`state.offset - initial_offset - 4` (`binary_writer.ml:343-365`); the integer
width `Uint30` is 4 bytes (`binary_size.ml:38` `let uint30 = 4`) written big-endian
(`TzEndian.default_endianness = Big_endian`,
`data-encoding/src/tzEndian.ml:28`). The maximum length is `2^30 − 1`
(`binary_size.ml:92`).

The payload bytes are written verbatim (`binary_writer.ml:259-261`,
`fixed_kind_string`). String content is **not** validated as UTF-8 by this codec
(any byte sequence round-trips).

### Bytes

After tag byte `0x0A`: identical framing to String — a **4-byte big-endian
length** then that many raw bytes. The encoding is `Data_encoding.bytes`
(`micheline_encoding.ml:49`, `:241`), `dynamic_size ?kind=`Uint30`
(Variable.bytes …)` (`encoding.ml:621-624`). Payload written by
`fixed_kind_bytes` (`binary_writer.ml:255-257`).

### Seq (sequence)

After tag byte `0x02`: a **4-byte big-endian length in *bytes*** (not element
count) of the concatenated child encodings, followed by the children encoded
back-to-back. The encoding is `list expr_encoding` (`micheline_encoding.ml:77`),
which is `dynamic_size (Variable.list e)` (`encoding.ml:631`): the same
`Uint30` byte-length prefix as String/Bytes, then each element encoded in order
with no separators (`binary_writer.ml:343-365` for the size,
`Variable.list` for the elements). To parse, read the byte length, then read
nodes until those bytes are exhausted.

### Prim

Layout per shape (all start with the node tag byte, then the **1-byte primitive
tag** from Section B):

| Node tag | Layout after node tag |
|---------:|------------------------|
| `0x03` | `prim_tag(1)` |
| `0x04` | `prim_tag(1)` · `annots` |
| `0x05` | `prim_tag(1)` · `arg` |
| `0x06` | `prim_tag(1)` · `arg` · `annots` |
| `0x07` | `prim_tag(1)` · `arg1` · `arg2` |
| `0x08` | `prim_tag(1)` · `arg1` · `arg2` · `annots` |
| `0x09` | `prim_tag(1)` · `args` · `annots` |

Where each `arg`/`argN` is a complete node encoding (recursive). For the general
case (`0x09`), `args` is a Seq-style list: a **4-byte big-endian byte-length**
prefix followed by the concatenated argument nodes
(`micheline_encoding.ml:128-141`, `dft "args" (list expr_encoding) []`). Note
that tags 5–8 inline their arguments with **no** length prefix (the arity is
implied by the tag); only tag 9 length-prefixes the argument list.

`annots` is always present in tags 4, 6, 8, 9 and absent in 3, 5, 7.

### Annotations

Annotations are serialized as **a single string** containing the annotations
separated by single ASCII spaces, length-prefixed exactly like a String
(4-byte big-endian length + bytes) but written *without* its own node tag (it is
a bare `Data_encoding.string` field) (`micheline_encoding.ml:82-127`,
`:106-107`/`:126`).

- Encoding direction (V2): the annotation list is joined with `String.concat " "`
  (`micheline_encoding.ml:126`).
- Decoding direction (V2): the string is split on space; the empty string
  decodes to the empty list `[]` (`micheline_encoding.ml:117-118`). A
  well-formedness guard (`Micheline_parser.check_annot`) is applied to each
  annotation; a malformed annotation makes binary decoding fail
  (`micheline_encoding.ml:113-126`). Each annotation is bounded to **255 bytes**
  in JSON; the binary path uses the guard rather than the bound
  (`:124-126`).

> Historical note (not applicable at this pin but relevant if you must read old
> data): semantics **V0** decoded the empty annot string as `[""]` (a one-element
> list) instead of `[]`, and **V1** lacked the malformed-annotation guard
> (`micheline_encoding.ml:84-107`). The protocol at this pin uses **V2** only.

---

## D. PACK / UNPACK byte format

### PACK

`PACK` (`script_interpreter.ml:1199-1205`) calls
`Script_ir_translator.pack_data`, which unparses the value in
**`Optimized_legacy`** mode and then `pack_node`s it
(`script_ir_translator.ml:5602-5613`).

`pack_node` (`script_ir_translator.ml:157-163`) produces:

```
0x05  ‖  <expr_encoding of the unparsed value>
```

i.e. the single **magic byte `0x05`** followed by the Micheline binary encoding
of the (optimized-legacy) value
(`script_ir_translator.ml:159-161`: `tup2 (Fixed.string Plain 1)
expr_encoding` applied to `("\x05", unparsed)`).

The unparsing mode is `Optimized_legacy`, **not** plain `Optimized`. The two
differ only for **comb pairs**: `Optimized` collapses ≥4-element combs to a `Seq`
and 3-element combs to nested `Pair`s, whereas `Optimized_legacy` always emits
fully right-nested binary `Pair`s (`script_ir_unparser.ml:340-370`). For all
other types the two modes coincide (Section E).

> Implication for reimplementers: to reproduce PACK bytes exactly, unparse combs
> as **right-nested `Pair`** (legacy), not as the shortest `Optimized` form.

### UNPACK

`UNPACK ty` (`script_interpreter.ml:1206-1212`) calls `unpack`
(`script_interpreter_defs.ml:771-802`), which:

1. **Consumes gas** for deserialization
   (`deserialization_cost_estimated_from_bytes (Bytes.length bytes)`),
   `script_interpreter_defs.ml:773-777`. This is charged *before* the prefix
   check. See [`./05-gas-model.md`](./05-gas-model.md).
2. Checks the input is non-empty and its **first byte is `0x05`**
   (`script_interpreter_defs.ml:778-780`). If not, returns **`None`** with no
   further gas charged (`:802`).
3. Strips the first byte and decodes the remainder with
   `Data_encoding.Binary.of_string_opt Script.expr_encoding`
   (`script_interpreter_defs.ml:782-783`). If decoding fails (malformed
   Micheline), charges `Interp_costs.unpack_failed` gas and returns **`None`**
   (`:784-786`).
4. Parses + typechecks the decoded expression against `ty` via `parse_data`
   with `legacy:false`, `allow_forged_tickets:false`,
   `allow_forged_lazy_storage_id:false` (`script_interpreter_defs.ml:787-795`).
   - On success, returns **`Some value`** (`:797-798`).
   - On **any** parse/typecheck error, the error is discarded, additional
     `unpack_failed` gas is charged, and **`None`** is returned
     (`:799-801`).

So `UNPACK` never propagates a typing error to the caller: every structural,
typing or forge-related failure yields `option`-`None`. The **only** way
`UNPACK` aborts the interpreter rather than returning `None` is by running out
of gas during step 1, step 3's failure cost, or step 4 (parsing itself consumes
gas, and gas exhaustion is a hard error). Gas accounting is specified in
[`./05-gas-model.md`](./05-gas-model.md).

The result type pushed on the stack is `option ty`
(`script_interpreter.ml:1212`).

---

## E. Optimized Micheline representation of typed values

When a typed value is serialized (e.g. for PACK, or for on-chain storage), it is
first **unparsed** to a Micheline node. The canonical/on-chain form uses the
`Optimized`/`Optimized_legacy` mode (`script_ir_unparser.ml:32`, the three modes
are `Optimized | Readable | Optimized_legacy`). The table below gives the
optimized form per type; the **Readable** column is shown only where it differs
(Readable is *not* used for on-chain data and is listed for completeness).

| Michelson type | Optimized Micheline node | Readable difference | Source |
|----------------|---------------------------|---------------------|--------|
| `unit` | `Prim(D_Unit, [], [])` | — | `:189` |
| `int`, `nat` | `Int z` | — | `:191`, `:193` |
| `mutez` | `Int (mutez as int64)` | — | `:251` |
| `bool` | `Prim(D_True,[],[])` / `Prim(D_False,[],[])` | — | `:200-201` |
| `string` | `String s` | — | `:195-196` |
| `bytes` | `Bytes b` | — | `:198` |
| `timestamp` | `Int (seconds since epoch)` | `String` RFC3339 if representable | `:204-212` |
| `address`, `contract` | `Bytes (Destination.encoding · entrypoint)` | `String` b58check + entrypoint suffix | `:214-237` |
| `key` | `Bytes (Public_key.encoding)` | `String` b58check | `:253-264` |
| `key_hash` | `Bytes (Public_key_hash.encoding)` | `String` b58check | `:266-277` |
| `signature` | `Bytes (Signature.encoding)` | `String` b58check | `:239-249` |
| `chain_id` | `Bytes (Script_chain_id.encoding)` | `String` b58check | `:292-303` |
| `bls12_381_g1` | `Bytes (G1.to_bytes)` | — | `:305-309` |
| `bls12_381_g2` | `Bytes (G2.to_bytes)` | — | `:311-315` |
| `bls12_381_fr` | `Bytes (Fr.to_bytes)` | — | `:317-321` |
| `pair` | nested `Prim(D_Pair, [l; r], [])` (see combs below) | flattened `Prim(D_Pair, [x1;…;xn], [])` | `:335-372` |
| `or` | `Prim(D_Left,[l],[])` / `Prim(D_Right,[r],[])` | — | `:374-382` |
| `option` | `Prim(D_Some,[v],[])` / `Prim(D_None,[],[])` | — | `:384-390` |
| `list` | `Seq [e1; …; en]` (in order) | — | `:552-563` |
| `set` | `Seq [e1; …; en]` (ascending compare order) | — | `:575-586` |
| `map` | `Seq [Prim(D_Elt,[k;v],[]); …]` (ascending key order) | — | `:587-598`, `:728-747` |
| `big_map` (id only) | `Int id` | — | `:599-601` |
| `lambda` | `Seq [instr; …]` (the instruction sequence) | — | `:658-663`, `:749-…` |
| `lambda` (recursive) | `Prim(D_Lambda_rec,[Seq …],[])` | — | `:664-672` |
| `ticket` | `Prim(D_Pair,[addr; Prim(D_Pair,[contents; amount],[])],[])` (legacy comb) | — | `:564-574` |
| `sapling_transaction(_deprecated)` | `Bytes (…transaction_encoding)` | — | `:674-689` |
| `sapling_state` | `Int id` (empty) or `Bytes`/`Pair` (with diff) | — | `:690-711` |
| `chest_key` | `Bytes (chest_key_encoding)` | — | `:712-718` |
| `chest` | `Bytes (chest_encoding)` | — | `:719-726` |
| `operation` | `Bytes (internal_operation_encoding)` (trace only) | — | `:279-290` |

#### Combs (pairs)

`unparse_pair` (`script_ir_unparser.ml:335-372`) supports three comb notations.
The chosen form depends on the mode and arity:

- **`Readable`**: always flat — `Prim(D_Pair, [x1; x2; …; xn], [])`
  (`:361-363`, `:364-370` for n=2).
- **`Optimized`**: shortest serialization —
  - n=2 → `Prim(D_Pair,[x1;x2],[])`;
  - n=3 → `Prim(D_Pair,[x1; Prim(D_Pair,[x2;x3],[])],[])`;
  - n≥4 → `Seq [x1; x2; …; xn]` (`:353-360`).
- **`Optimized_legacy`** (the mode used by **PACK**): always fully right-nested
  binary pairs — `Prim(D_Pair,[x1; Prim(D_Pair,[x2; …],[])…],[])` for any n
  (`:364-370`, the catch-all branch).

#### Ticket detail

Although there is a `D_Ticket` primitive (tag 157, `"Ticket"`), the **unparser
emits a ticket as a comb pair**, not a `D_Ticket` node: a ticket
`{ticketer; contents; amount}` is unparsed via the *opened* ticket type as
`(address, (contents, amount))`, i.e. `Pair ticketer (Pair contents amount)`
(`script_ir_unparser.ml:564-574`). The `D_Ticket` 4-argument form
`Prim(D_Ticket, [ticketer; contents_type; contents; amount], _)` is accepted on
the **parse** side when forged tickets are allowed
(`script_ir_translator.ml:2369-2389`); the `D_Pair` form is also accepted there.
So `D_Ticket` is an input-accepted shape, not the optimized output shape.

#### Map / set / big_map ordering

`map` and `set` elements are emitted in **ascending Michelson comparison order**
of their keys/elements (the folds and sorts in
`script_ir_unparser.ml:584,588,612-614,644-646`). Comparison order is the
Michelson `COMPARE` total order; reproducing it exactly is required for
byte-identical output. A `big_map` with a known id and empty diff is emitted as
just `Int id` (`:599-601`); with a diff it becomes either a `Seq` of `D_Elt`s
or a `Pair (Int id) (Seq …)` (`:602-657`).

---

## Cross-references

- Primitive *typing* and deprecation rules: see the type-system document.
- Gas charged by PACK/UNPACK and by Micheline (de)serialization:
  [`./05-gas-model.md`](./05-gas-model.md).
- Overview and conventions: [`./01-overview.md`](./01-overview.md),
  [`README.md`](./README.md).
