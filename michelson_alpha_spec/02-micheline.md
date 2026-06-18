# Micheline — Data Model and Binary Encoding

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document describes the **Micheline** data model and its **binary**
serialization. The textual (concrete) Micheline syntax is **out of scope**.

Source pointers of the form `path:line` (relative to
`src/proto_alpha/lib_protocol` unless absolute) are **parenthetical and
non-normative**: they let a reader cross-check a claim against the pinned
reference commit, but the text never depends on them.

**Micheline is not Michelson.** Micheline is a generic data-description
language — comparable to JSON, XML or S-expressions — for writing trees of
integers, strings, byte sequences and primitive applications. It carries no
types and assigns no meaning to those primitives. Michelson is the interpreted,
statically typed, stack-based programming language *written in* Micheline: a
Michelson script, type or value is a Micheline tree that, once
[elaborated](./01-overview.md) against the Michelson type system
([§3](./03-type-system.md)), is known to be well-typed. This document specifies
only the Micheline layer — the tree shapes and their bytes. How each Michelson
*type* writes its values as Micheline trees is specified separately in
[§2b value representation](./02b-value-representation.md).

---

## A. The Micheline AST

Every Michelson **type**, **value** and **code** fragment is written as a single
Micheline expression drawn from the Michelson primitive set (Section B).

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

A node may carry a *location*. A location is a value that identifies a node's
position within its Micheline tree, used to point at the offending node in error
messages. Locations are **not** part of the on-chain data: the canonical form
written to the chain carries no locations (`micheline_encoding.ml:244`), and a
canonical location — a node's position in the tree — is enough to locate any
node without them. The only place a location surfaces observably is inside error
messages ([§6](./06-errors.md)); a contract can never read a location, and two
trees that differ only in their locations are indistinguishable on chain. This
document otherwise ignores locations.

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

Every primitive belongs to one of five **namespaces**. The namespace is purely a
classification used in this document to group related primitives; it is **not
observable** — it is not written to the wire, and the one-letter code the
reference implementation attaches to it
(`michelson_v1_primitives.ml:204-243`, `:861-866`) never appears in any
serialized form. What *is* observable is that each namespace corresponds to the
contexts where its primitives are legal (a type primitive may stand only where a
type is expected, an instruction only in code, and so on), and that constraint
is enforced during elaboration ([§3](./03-type-system.md)).

| Namespace | Examples |
|-----------|----------|
| Keyword (toplevel) | `parameter`, `storage`, `code`, `view` |
| Data constructor   | `Pair`, `Left`, `True`, `Elt`, `Ticket` |
| Instruction        | `ADD`, `PUSH`, `PACK` |
| Type               | `int`, `pair`, `list` |
| Constant hash      | `constant` |

Each primitive has a single, fixed textual name
(`michelson_v1_primitives.ml:257-418`); the complete name set is the union of
the Name columns in the tag table below.

### How the tag is assigned

In the binary format, the primitive name in a `Prim` is replaced by a **numeric
tag**: the primitive's 0-based position in a fixed ordering of all primitive
names (`michelson_v1_primitives.ml:620-820`). The first name in that ordering has
tag 0, the next tag 1, and so on.

At this pinned version there are exactly **161** primitives (tags 0–160). The
tag is written as **a single unsigned byte**: the binary encoding uses a
one-byte tag whenever there are at most 255 primitives
(`/home/cue/git/tezos/data-encoding/src/binary_size.ml:108`, `:73-75`), which is
the case here. The full ordering is the tag table below.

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

## Cross-references

- How each Michelson type's **values** are written as Micheline trees (the
  unparsed forms that this binary format then serializes):
  [§2b value representation](./02b-value-representation.md).
- The `PACK` / `UNPACK` instructions, which build on the `0x05`-prefixed form of
  this encoding: [§4c](./04c-instructions-collections-crypto.md).
- Primitive *typing* and deprecation rules: [§3 type system](./03-type-system.md).
- Gas charged by Micheline (de)serialization: [§5 gas model](./05-gas-model.md).
- Overview and conventions: [§1](./01-overview.md), [`README.md`](./README.md).
