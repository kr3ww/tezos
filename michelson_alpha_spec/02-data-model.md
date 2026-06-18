# Data Model and Micheline Binary Encoding

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document describes the **Micheline** data model and its **binary**
serialization. The textual (concrete) Micheline syntax is **out of scope**.

Source pointers of the form `path:line` (relative to
`src/proto_alpha/lib_protocol` unless absolute) are **parenthetical and
non-normative**: they let a reader cross-check a claim against the pinned
reference commit, but the text never depends on them.

---

## A. The Micheline AST

Every Michelson **type**, **value** and **code** fragment is a single Micheline
expression. Micheline is a small generic tree language; Michelson is the
instantiation of Micheline where the primitive set is the Michelson primitive
set (Section B).

A Micheline node is one of exactly **five** kinds. Each kind carries the
observable payload below, and the binary format (Section C) assigns each its own
tag (`/home/cue/git/tezos/src/lib_micheline/micheline.ml`):

| Kind     | Payload                                                                 |
|----------|------------------------------------------------------------------------|
| `Int`    | an arbitrary-precision signed integer (any integer, positive, negative or zero) |
| `String` | a finite sequence of bytes (carried as-is; see the note on text below) |
| `Bytes`  | a finite sequence of bytes                                             |
| `Prim`   | a primitive application: a primitive name, an ordered list of argument nodes, and an ordered list of annotation strings |
| `Seq`    | an ordered list (sequence) of nodes                                    |

`Int`, `String` and `Bytes` are leaf (atomic) kinds; `Prim` and `Seq` are the
structural ones.

A node may carry a *location*, which is purely a parsing/error-reporting
artifact: the canonical (on-chain) form strips all locations
(`micheline_encoding.ml:244`), so locations are **not** observable in serialized
data and are ignored throughout this document.

The primitive name of a `Prim` is drawn from a **fixed enumerated set** of names
(Section B), not a free string. When a name is supplied as a textual string, it
is matched against that set (`michelson_v1_primitives.ml:420`, `:257`). A name
not in the set yields the error `Unknown_primitive_name`; a name whose casing is
neither all-uppercase, all-lowercase, nor capitalized (first letter uppercase,
remaining letters lowercase) yields `Invalid_case`
(`michelson_v1_primitives.ml:584-586`, `:245-255`).

---

## B. The Michelson primitive set and its numeric tags

### Namespaces

Every primitive belongs to a **namespace**, identified by a one-letter code
(`michelson_v1_primitives.ml:204-243`, `:861-866`). The namespace classifies the
primitive but is not itself written to the wire:

| Code | Namespace               | Examples                       |
|------|-------------------------|--------------------------------|
| `K`  | Keyword                 | `parameter`, `storage`, `code`, `view` |
| `D`  | Constant (data)         | `Pair`, `Left`, `True`, `Elt`, `Ticket` |
| `I`  | Instruction             | `ADD`, `PUSH`, `PACK`          |
| `T`  | Type                    | `int`, `pair`, `list`          |
| `H`  | Constant hash           | `constant`                     |

Each primitive has a single, fixed textual name
(`michelson_v1_primitives.ml:257-418`); the complete name set is the union of
the Name columns in the tag table below.

### How the tag is assigned

In the binary format, the primitive name in a `Prim` is replaced by a **numeric
tag**: the primitive's 0-based position in a single fixed ordering of all
primitive names (`michelson_v1_primitives.ml:620-820`). The first name in that
ordering has tag 0, the next tag 1, and so on.

The tag occupies **a single unsigned byte** whenever the number of primitives is
at most 255 (`/home/cue/git/tezos/data-encoding/src/binary_size.ml:108`,
`:73-75`). The current ordering has **161** entries (tags 0–160), so the
primitive tag is exactly **one byte**.

> **Critical:** the tag ordering is fixed and append-only. New primitives are
> always added at the end (`michelson_v1_primitives.ml:626`, `:818`), so existing
> tags never change.

> **Forward-looking note (confirmed):** the tag occupies one byte for up to 255
> primitives, two bytes (a big-endian `Uint16`) for 256–65535, and four bytes
> otherwise (`binary_size.ml:108`, `:75`). Were the list ever to reach 256
> entries the width would grow to two bytes, changing the encoding of *all*
> `Prim` nodes. At this pin the list has 161 entries, firmly in the one-byte
> regime. **Sequences are unaffected by this:** a `Seq` is always length-prefixed
> by a 4-byte byte-length (see "Seq (sequence)" below), independent of element
> count.

### Complete tag table (decimal tag → name)

The byte written for a primitive equals the decimal tag below
(`michelson_v1_primitives.ml:627-817`).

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

The binary codec accepts *all* 161 names in any expression; deprecation and
availability are enforced **later**, during typechecking/parsing, not in the
Micheline (de)serialization layer. For example `TICKET_DEPRECATED` (tag 136),
`sapling_transaction_deprecated` (tag 132) and a number of names that are
*never* valid Michelson (e.g. `STEPS_TO_QUOTA` tag 74, `CREATE_ACCOUNT` tag 28,
`CAST` tag 87, `RENAME` tag 88, `tx_rollup_l2_address` tag 148) are still part of
the encoding for backward compatibility, but are rejected by the typechecker.
The acceptance/deprecation rules are part of the type system and are documented
elsewhere; the binary codec itself is agnostic to them.

---

## C. Micheline binary format

The on-chain expression encoding used by the protocol serializes a
location-stripped Micheline tree (the *canonical* form) where each `Prim` name is
written as its one-byte tag from Section B (`script_repr.ml:41-44`). At this pin
the protocol uses semantics **V2** of the generic Micheline encoding
(`/home/cue/git/tezos/src/lib_protocol_environment/environment_V17.ml:1189-1190`;
`/home/cue/git/tezos/src/lib_micheline/micheline_encoding.ml:45-247`); the
annotation-handling differences between V2 and earlier semantics are noted under
"Annotations" below.

### Node tag byte

Every node begins with **one unsigned byte** selecting its shape
(`micheline_encoding.ml:157-242`):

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

The encoding **chooses the most specific** shape that fits a `Prim`. A `Prim`
with no annotations and 0, 1 or 2 arguments uses tags 3, 5, 7 respectively; the
same arities *with* at least one annotation use tags 4, 6, 8; everything else (3
or more arguments, with or without annotations) uses tag 9
(`micheline_encoding.ml:170,182,191,204,218,234,239`). A parser must accept any
of these shapes and reconstruct the `Prim` accordingly.

### Int

After tag byte `0x00`, the integer (any signed value) is written as a
variable-length, sign-and-magnitude encoding emitting magnitude bits in groups,
lowest bits first (`data-encoding/src/binary_writer.ml:164-187`):

- **Zero** is encoded as the single byte `0x00`.
- For non-zero `v`, let `m = |v|` be its magnitude. The bits of `m` are emitted
  low-to-high:
  - **First byte**:
    - bit 7 (`0x80`) = **continuation**: set iff `m` needs more than 6 bits
      (i.e. `m ≥ 64`);
    - bit 6 (`0x40`) = **sign**: set iff `v < 0`;
    - bits 5..0 = the **lowest 6 bits** of `m`.
  - **Subsequent bytes**:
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

> Note: this is the **signed** integer scheme (6 magnitude bits in the first
> byte, 7 thereafter, with an explicit sign bit). It must not be confused with
> the unsigned natural-number scheme used elsewhere by the encoding library
> (`binary_writer.ml:146-162`), which has no sign bit and puts 7 magnitude bits
> in *every* byte. Micheline `Int` always uses the signed scheme above.

### String

After tag byte `0x01`: a **4-byte big-endian unsigned length** giving the number
of payload bytes, followed by exactly that many raw bytes
(`micheline_encoding.ml:48`). The length is a big-endian 4-byte integer
(`data-encoding/src/tzEndian.ml:28`); its maximum value is `2³⁰ − 1`
(`binary_size.ml:92`), so a string payload is at most `2³⁰ − 1` bytes.

The payload bytes are stored and reproduced **verbatim**. The codec does **not**
validate the payload as UTF-8 or any other text encoding; any byte sequence
round-trips unchanged.

### Bytes

After tag byte `0x0A`: identical framing to String — a **4-byte big-endian
length** (maximum `2³⁰ − 1`) followed by that many raw bytes, stored verbatim
(`micheline_encoding.ml:49`, `:241`).

### Seq (sequence)

After tag byte `0x02`: a **4-byte big-endian length in *bytes*** (the total byte
length of the concatenated child encodings, **not** the element count), followed
by the children encoded back-to-back with no separators
(`micheline_encoding.ml:77`). The byte-length field is the same 4-byte big-endian
form as String/Bytes (maximum `2³⁰ − 1`). To parse a `Seq`, read the byte
length, then read complete child nodes until exactly that many bytes have been
consumed.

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
(`micheline_encoding.ml:128-141`). Note that tags 5–8 inline their arguments with
**no** length prefix (the arity is implied by the tag); only tag 9
length-prefixes the argument list.

`annots` is present in tags 4, 6, 8, 9 and absent in 3, 5, 7.

### Annotations

When present, the annotation list of a `Prim` is serialized as **a single
string**: the annotations joined with a single ASCII space (`0x20`) between
consecutive entries, length-prefixed exactly like a String payload (4-byte
big-endian length followed by the bytes) but with **no** node tag of its own
(`micheline_encoding.ml:82-127`).

- **Encoding:** the annotation strings are concatenated with one space between
  consecutive entries (`micheline_encoding.ml:126`).
- **Decoding (V2):** the string is split on spaces; the **empty string decodes
  to the empty list** (no annotations) (`micheline_encoding.ml:117-118`). Each
  resulting annotation must satisfy a well-formedness guard; a malformed
  annotation makes binary **decoding fail** (`micheline_encoding.ml:113-126`).
  (The 255-byte-per-annotation bound applies on the JSON path; the binary path
  relies on the guard instead, `:124-126`.)

> Historical note (not applicable at this pin but relevant if you must read old
> data): under semantics **V0** the empty annotation string decoded to a
> one-element list containing the empty string, rather than the empty list; and
> **V1** lacked the malformed-annotation guard (`micheline_encoding.ml:84-107`).
> The protocol at this pin uses **V2** only.

---

## D. PACK / UNPACK byte format

### PACK

`PACK` produces a byte sequence from a typed value
(`script_interpreter.ml:1199-1205`, `script_ir_translator.ml:5602-5613`). The
result is:

```
0x05  ‖  <Micheline binary encoding of the unparsed value>
```

i.e. the single **magic byte `0x05`** followed by the Micheline binary encoding
(Section C) of the value first **unparsed** to a Micheline node in
**`Optimized_legacy`** mode (`script_ir_translator.ml:157-163`).

The unparsing mode is `Optimized_legacy`, **not** plain `Optimized`. The two
differ only for **comb pairs**: `Optimized` collapses ≥4-element combs to a `Seq`
and 3-element combs to nested `Pair`s, whereas `Optimized_legacy` always emits
fully right-nested binary `Pair`s (`script_ir_unparser.ml:340-370`). For all
other types the two modes coincide (Section E).

> Implication for reimplementers: to reproduce PACK bytes exactly, unparse combs
> as **right-nested `Pair`** (legacy), not as the shortest `Optimized` form.

### UNPACK

`UNPACK ty` takes a byte sequence and a target type `ty` and pushes a value of
type `option ty` (`script_interpreter.ml:1206-1212`,
`script_interpreter_defs.ml:771-802`). Observably, it proceeds in this order:

1. **Consumes deserialization gas** as a function of the input byte length. This
   is charged *before* the prefix check (`script_interpreter_defs.ml:773-777`).
   See [`./05-gas-model.md`](./05-gas-model.md).
2. Checks that the input is non-empty and that its **first byte is `0x05`**
   (`script_interpreter_defs.ml:778-780`). If not, the result is the **None**
   value, with no further gas charged (`:802`).
3. Strips the first byte and decodes the remainder as a Micheline expression
   (Section C) (`script_interpreter_defs.ml:782-783`). If decoding fails
   (malformed Micheline), an additional failure cost is charged and the result is
   **None** (`:784-786`).
4. Parses and type-checks the decoded expression against `ty`, in a mode that
   **disallows** forged tickets and forged lazy-storage identifiers and is **not**
   in legacy mode (`script_interpreter_defs.ml:787-795`).
   - On success, the result is **Some value** (`:797-798`).
   - On **any** parse/type-check error, the error is discarded, the additional
     failure cost is charged, and the result is **None** (`:799-801`).

So `UNPACK` never propagates a typing error to the caller: every structural,
typing or forge-related failure yields the **None** value. The **only** way
`UNPACK` aborts the interpreter rather than producing a result is by running out
of gas — in step 1, in the decode/parse failure costs, or during parsing itself
(parsing consumes gas, and gas exhaustion is a hard error). Gas accounting is
specified in [`./05-gas-model.md`](./05-gas-model.md).

---

## E. Optimized Micheline representation of typed values

When a typed value is serialized (e.g. for PACK, or for on-chain storage), it is
first **unparsed** to a Micheline node. The canonical/on-chain form uses the
**Optimized** (or, for PACK, **Optimized_legacy**) mode; a third mode,
**Readable**, is *not* used for on-chain data (`script_ir_unparser.ml:32`).

The table below gives, per Michelson type, the shape of the unparsed Optimized
Micheline node. Node shapes are written in the AST notation of Section A:
`Int n` is an `Int` node holding integer `n`; `String s`/`Bytes b` are leaf
nodes holding the given text/bytes; `Prim(name, [args], [])` is a `Prim`
application; `Seq [e1; …; en]` is a sequence. Where a cell says a leaf carries a
specific byte content, that content is the protocol's canonical binary form of
the underlying value (e.g. a b58check-decoded key, or a curve point's compressed
bytes); the **Readable** column shows the alternative shape (typically a
b58check `String`) for completeness only.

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

#### Combs (pairs)

A right-nested chain of pairs (a *comb* of arity `n`) has three possible
unparsed forms (`script_ir_unparser.ml:335-372`). The chosen form depends on the
mode and arity:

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

Although there is a `D_Ticket` primitive (tag 157, name `Ticket`), a ticket is
**unparsed as a comb pair**, not as a `D_Ticket` node: a ticket with fields
*ticketer*, *contents* and *amount* is emitted as the right-nested comb
`Prim(D_Pair, [ticketer; Prim(D_Pair, [contents; amount], [])], [])`
(`script_ir_unparser.ml:564-574`). On the **parse** side, when forged tickets
are allowed, the 4-argument form
`Prim(D_Ticket, [ticketer; contents_type; contents; amount], _)` is also
accepted, as is the `D_Pair` comb (`script_ir_translator.ml:2369-2389`). So
`D_Ticket` is an input-accepted shape, not the optimized output shape.

#### Map / set / big_map ordering

`map` and `set` elements are emitted in **ascending Michelson comparison order**
of their keys/elements (`script_ir_unparser.ml:584,588,612-614,644-646`).
Comparison order is the Michelson `COMPARE` total order; reproducing it exactly
is required for byte-identical output. A `big_map` with a known id and empty diff
is emitted as just `Int id` (`:599-601`); with a diff it becomes either a `Seq`
of `Prim(D_Elt, …)` nodes or `Prim(D_Pair, [Int id; Seq …], [])` (`:602-657`).

---

## Cross-references

- Primitive *typing* and deprecation rules: see the type-system document.
- Gas charged by PACK/UNPACK and by Micheline (de)serialization:
  [`./05-gas-model.md`](./05-gas-model.md).
- Overview and conventions: [`./01-overview.md`](./01-overview.md),
  [`README.md`](./README.md).
