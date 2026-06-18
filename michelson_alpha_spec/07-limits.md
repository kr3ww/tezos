# Limits

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document is an exhaustive catalogue of every **bound** enforced on
Michelson scripts, types, values and execution in protocol `alpha`. For each
limit we give its name, exact value, what it constrains, the enforcement site,
and the error raised when it is exceeded.

All source citations are given as `path:line`, relative to
`src/proto_alpha/lib_protocol` unless the path is absolute. Error identifiers
cross-link to [`./06-errors.md`](./06-errors.md); the type system is described
in [`./03-type-system.md`](./03-type-system.md); the gas model in
[`./05-gas-model.md`](./05-gas-model.md); protocol-level features (global
constants, sapling, timelock, BLS, tickets) in
[`./08-protocol-features.md`](./08-protocol-features.md).

A reimplementation that wants byte-for-byte compatibility must reproduce
**every** limit below, including the off-by-one details (e.g. `parse_uint10`
admits `0..1023`, not `0..1024`).

---

## 1. Type size

| Name | Value | File |
|------|-------|------|
| `michelson_maximum_type_size` | **2001** | `constants_repr.ml:63` |

### What it constrains

The maximum number of **nodes** in a Michelson type. The bound applies to every
type the typechecker constructs, including the implicit contract input type
`pair <parameter_type> <storage_type>`.

### How size is counted

Type size is tracked incrementally by the `Type_size` module
(`script_typed_ir.ml:263`). A leaf/atomic type (`unit`, `int`, `nat`, `bool`,
`key`, `string`, `address`, …) has size **1** (`Type_size.one`,
`script_typed_ir.ml:275`). A compound type adds **1** for its own node plus the
sizes of its parameters:

- one type parameter (`option`, `list`, `set`, `contract`, `ticket`, …):
  `compound1 loc size = of_int loc (1 + size)` — `script_typed_ir.ml:297`
- two type parameters (`pair`, `or`, `map`, `big_map`, `lambda`):
  `compound2 loc size1 size2 = of_int loc (1 + size1 + size2)` —
  `script_typed_ir.ml:299`

So size counts type **constructors** only; annotations, `memo_size` arguments
and the like do **not** add to it. The check is `size <= 2001`
(`script_typed_ir.ml:294`); note it is `<=`, so a type with exactly 2001 nodes
is accepted.

> The constant is named after a historical detail: an earlier limit of 1000
> was applied to `<parameter_type>` and `<storage_type>` separately but not to
> their pair, so the effective combined bound was `2 * 1000 + 1 = 2001`
> (`constants_repr.ml:57-62`). The single combined limit is now exactly 2001.

### Enforcement site & error

`Type_size.of_int` (`script_typed_ir.ml:291`) raises
`Script_tc_errors.Type_too_large (loc, 2001)` (declared
`script_tc_errors.ml:150`, registered with id
`michelson_v1.type_too_large` at `script_tc_errors_registration.ml:691`). See
[`./06-errors.md`](./06-errors.md).

The value `2001` is statically verified to fit in a saturated integer
(`script_typed_ir.ml:266-271`).

---

## 2. Micheline size bounds (`max_micheline_node_count`, `max_micheline_bytes_limit`)

| Name | Value | File |
|------|-------|------|
| `max_micheline_node_count` | **50_000** | `constants_repr.ml:51` |
| `max_micheline_bytes_limit` | **50_000** | `constants_repr.ml:53` |

### What they constrain

After **global-constant expansion**, the resulting Micheline expression must
satisfy:

- total **node count** ≤ 50_000, and
- `string_bytes + z_bytes` ≤ 50_000

where `string_bytes` is the cumulative length of all `String`/`Bytes` leaves and
of all annotation strings, and `z_bytes` is the cumulative byte-length of all
`Int` leaves (`(numbits + 7) / 8` per integer). Size is computed by
`Script_repr.Micheline_size` (`script_repr.ml:80-149`); annotations are counted
as if they were string leaves (`of_annots`, `script_repr.ml:120`).

### Enforcement site & error

`node_too_large` (`global_constants_storage.ml:160-167`) checks
`nodes > 50_000 || string_bytes + z_bytes > 50_000`. It is invoked from
`expand_node` **only when an expansion actually occurred**
(`global_constants_storage.ml:227-233`); failure raises `Expression_too_large`
(declared `global_constants_storage.ml:71`, id `Expression_too_large`,
registered `global_constants_storage.ml:132`). See
[`./08-protocol-features.md`](./08-protocol-features.md) and
[`./06-errors.md`](./06-errors.md).

> Note: these two limits are **only** applied to the output of global-constant
> expansion. A script that uses no `constant` primitive is bounded instead by
> the operation/storage byte size (Section 4) and by gas. There is no general
> "max nodes per Micheline expression" check during ordinary script parsing.

---

## 3. Global-constant expansion depth

| Name | Value | File |
|------|-------|------|
| `max_allowed_global_constant_depth` | **10_000** | `constants_repr.ml:55` |

### What it constrains

The maximum **depth** of a Micheline expression after all global constants in it
have been expanded. Depth is the longest root-to-leaf path; each `Int`,
`String`, `Bytes`, empty `Prim`/`Seq` counts as one level, and nesting adds one
(`check_depth`, `global_constants_storage.ml:243-261`).

### Enforcement site & error

`check_depth` (`global_constants_storage.ml:243`) fails with
`Expression_too_deep` (declared `global_constants_storage.ml:63`, id
`Expression_too_deep`, registered `global_constants_storage.ml:80`) as soon as
`depth > 10_000`. Invoked when registering a global constant. See
[`./08-protocol-features.md`](./08-protocol-features.md) and
[`./06-errors.md`](./06-errors.md).

---

## 4. Operation / script / storage byte size

| Name | Value | File |
|------|-------|------|
| `max_operation_data_length` | **32 * 1024 = 32_768** bytes (32 kB) | `constants_repr.ml:49` |

### What it constrains

The binary serialization of a single L1 operation may not exceed 32 kB. Because
an origination carries the script (`code` + initial `storage`) and a transaction
carries call parameters, this is the **effective upper bound** on the on-chain
binary size of a Michelson script and of the data passed to a contract.

This is a shell/validation bound on the *whole operation*, not a Michelson
type-checker bound: there is no separate "max script size" constant. The 32 kB
limit, the gas limit (Section 5) and the Micheline size limits (Section 2, only
after constant expansion) together bound script size.

**Confirmed:** the over-size rejection happens at the **shell/validation layer**,
not inside `lib_protocol`. The protocol defines the constant
`max_operation_data_length = 32 * 1024` (`constants_repr.ml:49`) and exposes it
as `Main.max_operation_data_length` (`main.ml:69`-`70`). The shell rejects an
operation whose serialized size exceeds it with the error
`Validation_errors.Oversized_operation {size; max}` — in the mempool path
(`src/lib_shell/shell_operation.ml:63`-`66`) and in block validation
(`Block_validator_errors.Oversized_operation`,
`src/lib_validation/block_validation.ml:486`-`490`, `:1068`-`1069`). There is no
separate per-expression "max script size" guard inside the protocol: script size
is bounded only by this 32 kB operation limit together with gas (Section 5) and
the post-expansion Micheline size limits (Section 2).

### Micheline binary-decoding recursion

The Micheline binary encoding (`mu` recursion node,
`/home/cue/git/tezos/src/lib_micheline/micheline_encoding.ml:142-243`) has **no
explicit max-depth or max-node guard** in `data-encoding`'s binary reader
(`/home/cue/git/tezos/data-encoding/src/binary_reader.ml` has no recursion-depth
counter). Decoding is bounded only by the available input bytes (hence by
`max_operation_data_length`). The only structural guards in the encoding are:

- each annotation string is bounded to **255** bytes
  (`Bounded.string 255` / `well_formed_annotation`,
  `micheline_encoding.ml:106,125`), and oversize annotations fail decoding with
  `"Oversized annotation"` (`micheline_encoding.ml:97`).

**Confirmed:** a pathologically deep binary Micheline term **can** trigger a
native OCaml `Stack_overflow` during decoding, *before* any protocol size or
gas check applies. The `mu` recursion node has no depth guard
(`micheline_encoding.ml:142`-`244`), and `data-encoding`'s binary reader
explicitly re-raises `Stack_overflow` rather than converting it to a structured
read error (`binary_reader.ml:450`-`451`,
`(Out_of_memory | Stack_overflow) as exc -> raise exc`). The protocol's own
depth guard (`stack_depth > 10000`, `script_ir_translator.ml:571`) runs only
*after* deserialization, so it cannot prevent this. In practice the 32 kB
operation limit bounds the achievable depth, but within that budget a crafted
term can still overflow the native stack during decode. (Per the project's error
conventions, `Stack_overflow`/`Out_of_memory` denote non-deterministic runtime
conditions and are never caught as protocol errors.)

---

## 5. Gas limits

Gas limits are protocol **parameters** (changeable by governance), not fixed
constants. They are declared in `Constants_parametric_repr`:

| Parameter | Type | Declaration | Mainnet default |
|-----------|------|-------------|-----------------|
| `hard_gas_limit_per_operation` | `Gas.Arith.integral` | `constants_parametric_repr.ml:297` | **1_040_000** (`/home/cue/git/tezos/src/proto_alpha/lib_parameters/default_parameters.ml:322`) |
| `hard_gas_limit_per_block` | `Gas.Arith.integral` | `constants_parametric_repr.ml:298` | **1_040_000** (`default_parameters.ml:323`) |

### Enforcement & errors

- Per-operation: `check_gas_limit` requires
  `0 <= gas_limit <= hard_gas_limit_per_operation`
  (`gas_limit_repr.ml:235-239`), else `Gas_limit_too_high`.
- During execution, consuming beyond the remaining block/operation gas raises
  `Gas.Operation_quota_exceeded` / `Block_quota_exceeded`. See
  [`./05-gas-model.md`](./05-gas-model.md) and [`./06-errors.md`](./06-errors.md).

### Saturation bound

Gas is computed with **saturated arithmetic** (`Saturation_repr`). The saturation
ceiling is `saturated = max_int` (`saturation_repr.ml:58`), i.e. on a 64-bit
runtime **2^62 − 1 = 4_611_686_018_427_387_903**. Costs never overflow; they
clamp to this ceiling. Valid saturated integers are `0 <= x < saturated`
(`of_int_opt`, `saturation_repr.ml:62`). This bound is platform-defined (OCaml
`max_int`), but mainnet nodes run 64-bit.

---

## 6. Entrypoint names

| Limit | Value | File |
|-------|-------|------|
| Max entrypoint name length | **31** characters | `entrypoint_repr.ml:35` |
| Allowed charset | `a-z A-Z 0-9 _ . % @` | `script_ir_annot.ml:55-57` |

### What they constrain

An entrypoint name is a non-empty string of length `1..31` (the
`Pre_entrypoint` invariant, `entrypoint_repr.ml:26-36`). The empty string is
treated as the `default` entrypoint (`entrypoint_repr.ml:96-100`). The exact
string `"default"` is reserved and rejected where an explicit entrypoint is
expected (`Unexpected_default`, `entrypoint_repr.ml:60`).

Entrypoint names derive from `%` field annotations, so they also obey the
annotation charset: characters must satisfy `is_allowed_char`
(`a-z`, `A-Z`, `0-9`, `_`, `.`, `%`, `@`) and the first character must be one of
`a-z A-Z _ 0-9` (`script_ir_annot.ml:82-87`).

### Enforcement & error

`Pre_entrypoint.of_non_empty_string` rejects length > 31
(`entrypoint_repr.ml:34-35`); strict parsers raise `Name_too_long`
(declared `entrypoint_repr.ml:46`, id `michelson_v1.entrypoint_name_too_long`,
registered `entrypoint_repr.ml:48`). The binary encoding bounds the named case
to `Bounded.string Plain 31` (`entrypoint_repr.ml:232`). Invalid charset raises
`Unexpected_annotation` (Section 7). See [`./06-errors.md`](./06-errors.md).

---

## 7. Annotations

| Limit | Value | File |
|-------|-------|------|
| Max annotation length | **255** characters | `script_ir_annot.ml:65`, `micheline_encoding.ml:97,106,125` |
| Allowed charset | `a-z A-Z 0-9 _ . % @` | `script_ir_annot.ml:55-57` |
| First character (after the `:`/`@`/`%` sigil) | `a-z A-Z _ 0-9` | `script_ir_annot.ml:82-83` |

### What they constrain

Each annotation token has length `1..255` and starts with a sigil: `:` (type),
`@` (variable) or `%` (field) (`parse_annot`, `script_ir_annot.ml:74-108`). An
annotation of just the sigil (e.g. `@`, `:`, `%`) is an empty/wildcard
annotation. The number of annotations attached to a primitive is constrained by
*kind* (e.g. a type position accepts at most one type annotation; constructors
accept up to two field annotations) via `classify_annot` /
`get_one_annot` / `get_two_annot` (`script_ir_annot.ml:125-163`).

### Enforcement & errors

- Length 0 or > 255: `Unexpected_annotation` (`script_ir_annot.ml:90-91`).
- Invalid character: `Unexpected_annotation` (`check_char`,
  `script_ir_annot.ml:60-62`).
- Wrong sigil / mis-grouped / too many: `Unexpected_annotation` or
  `Ungrouped_annotations` (`script_ir_annot.ml:108,148`).
- At the binary-decoding layer, an annotation token > 255 bytes fails decoding
  ("Oversized annotation", `micheline_encoding.ml:97`; bounded encoding
  `Bounded.string 255`, `micheline_encoding.ml:106,125`).

`Unexpected_annotation` / `Ungrouped_annotations` are declared in
`script_tc_errors.ml`. See [`./06-errors.md`](./06-errors.md).

---

## 8. Numeric instruction arguments (`PAIR n`, `DUP n`, `GET n`, …)

Two generic decoders bound the integer argument `n` of variadic instructions:

| Decoder | Bit width | Accepted range | File |
|---------|-----------|----------------|------|
| `parse_uint10` | 10 | **0 .. 1023** | `script_ir_translator.ml:1453` |
| `parse_uint11` | 11 | **0 .. 2047** | `script_ir_translator.ml:1455` |

Both are instances of `parse_uint ~nb_bits` with `max_int = (1 lsl nb_bits) - 1`
(`script_ir_translator.ml:1436-1451`). An argument outside the range (or not a
non-negative `Int` literal) raises
`Invalid_syntactic_constant (loc, _, "a positive <nb_bits>-bit integer (between
0 and <max>)")` (`script_ir_translator.ml:1446`). See
[`./06-errors.md`](./06-errors.md).

Per-instruction usage and any additional minimum:

| Instruction | Decoder (max) | Extra constraint | Site | Error on extra constraint |
|-------------|---------------|------------------|------|---------------------------|
| `DROP n` | `parse_uint10` (1023) | — | `script_ir_translator.ml:2855` | — |
| `DUP n` | `parse_uint10` (1023) | `n > 0` | `2910,2913` | `Dup_n_bad_argument` |
| `DIG n` | `parse_uint10` (1023) | — | `2944` | (`Bad_stack` if too deep) |
| `DUG n` | `parse_uint10` (1023) | — | `2953` | (`Bad_stack` if too deep) |
| `DIP n` | `parse_uint10` (1023) | — | `3808` | — |
| `PAIR n` | `parse_uint10` (1023) | `n > 1` | `3084,3086` | `Pair_bad_argument` |
| `UNPAIR n` | `parse_uint10` (1023) | `n > 1` | `3110,3113` | `Unpair_bad_argument` |
| `GET n` | `parse_uint11` (2047) | — | `3122` | (`Bad_stack` if no such field) |
| `UPDATE n` | `parse_uint11` (2047) | — | `3135` | — |

`Dup_n_bad_argument`, `Pair_bad_argument`, `Unpair_bad_argument`,
`Bad_stack` are declared in `script_tc_errors.ml`. See
[`./06-errors.md`](./06-errors.md).

> There is no separate "max comb/tuple arity" constant: the practical comb
> arity is bounded by `parse_uint10`/`parse_uint11` above **and** by
> `michelson_maximum_type_size` (Section 1), since a comb of arity `n` produces
> a right-nested `pair` type of size ≈ `2n − 1`.

---

## 9. Scalar value ranges

| Michelson type | Lower bound | Upper bound | File |
|----------------|-------------|-------------|------|
| `mutez` | 0 | **2^63 − 1 = 9_223_372_036_854_775_807** (`Int64.max_int`) | `tez_repr.ml:53` |
| `nat` | 0 | **unbounded** (`Z.t`) | `script_int.ml` (arbitrary precision) |
| `int` | unbounded | **unbounded** (`Z.t`) | `script_int.ml` (arbitrary precision) |
| `timestamp` | unbounded | **unbounded** (`Z.t`) | `script_timestamp.ml:27` |
| `bool`, `unit` | — | — | finite by construction |

- **`mutez`** is an unboxed `Int64` with the invariant *positive*
  (`tez_repr.ml:31,35`); `max_mutez = Int64.max_int = 2^63 − 1`
  (`tez_repr.ml:53`). Arithmetic overflowing this raises `Addition_overflow` /
  `Multiplication_overflow` (`tez_repr.ml:40-43`). See
  [`./06-errors.md`](./06-errors.md).
- **`nat` / `int`** use `Z.t` (`script_int.ml`); they have no protocol-imposed
  magnitude limit. In practice they are bounded by the encoded byte size
  (Section 4) and by the gas charged proportionally to bit-length.
- **`timestamp`** is `Z.t` (`script_timestamp.ml:27`); arbitrary precision, no
  range check. (Human-readable RFC-3339 notation is only used for display and
  falls back to the raw integer when out of `Int64` range,
  `script_timestamp.ml:40-46`.)

---

## 10. Tickets

| Limit | Value | File |
|-------|-------|------|
| Ticket amount | `> 0` (strictly positive), **no upper bound** | `ticket_amount.ml:30-31` |

A ticket amount is a `nat` (`Script_int.n num`, arbitrary precision) with the
invariant *strictly positive*. `Ticket_amount.of_n` returns `None` for amounts
`<= 0` (`ticket_amount.ml:30-31`); subtraction that would reach `0` returns
`None` (`ticket_amount.ml:41`). There is no maximum amount. The JSON/binary
encoding rejects non-positive values with `"expecting positive number"`
(`ticket_amount.ml:47-49`). See [`./08-protocol-features.md`](./08-protocol-features.md).

**Confirmed: no aggregate ticket-balance maximum.** A per-owner ticket balance
is stored as an unbounded `Data_encoding.z` (`ticket_storage.ml:45`) with only a
**non-negativity** invariant — a balance update that would go below zero fails
with `Negative_ticket_balance {key; balance}` (`ticket_storage.ml:27`, `:68`-`72`)
— and `Ticket_amount.t` is `private n num` (arbitrary-precision, positivity-only;
`ticket_amount.mli:29`, `of_n`/`of_z` enforce strict positivity). There is no
upper bound on either an individual ticket amount or the aggregate balance.

---

## 11. Sapling

| Limit | Value | File |
|-------|-------|------|
| `memo_size` | **0 .. 65535** (`uint16`, `max_uint16 = 0xffff`) | `sapling_repr.ml:66-85` |

The `memo_size` of a `sapling_state`/`sapling_transaction` type is a 16-bit
unsigned integer (`Memo_size`, `sapling_repr.ml:66`). `parse_z` accepts only
`0 <= z <= 65535` (`sapling_repr.ml:82-85`), else the error string
`"a positive 16-bit integer (between 0 and 65535)"` (`sapling_repr.ml:77-80`).
All ciphertexts in a transaction must share the same memo size (invariant
enforced in `sapling_repr.ml:51-57`). See
[`./08-protocol-features.md`](./08-protocol-features.md).

**Confirmed: per-transaction input/output caps.** A Sapling transaction is
bounded by data-encoding `~max_length` constraints applied at deserialization:
**inputs ≤ 5208** and **outputs ≤ 2019** (`src/lib_sapling/core.ml:806`-`807`
for the current encoding; `:856`-`857` for the legacy encoding). These are
protocol-relevant limits enforced when the transaction is decoded. (The
`max_inputs`/`max_outputs = 100` values in `lib_benchmarks_proto` are benchmark
parameters, **not** protocol limits.) Beyond these caps, cost is bounded by gas
and operation size.

---

## 12. Timelock (chest / `OPEN_CHEST`)

No Michelson-level **size** limit is imposed on a `chest` or `chest_key`. A
chest value is parsed with the timelock library's `of_bytes_opt` (decode-or-fail),
and its plaintext size is exposed via `get_plaintext_size`
(`script_typed_ir.ml:215`, used to charge gas in `OPEN_CHEST`,
`script_interpreter.ml:1697`). The effective bound is therefore the operation
byte size (Section 4) and gas. See [`./08-protocol-features.md`](./08-protocol-features.md).

**Confirmed: the RSA modulus is fixed, and `time` is bounded by gas + an int
conversion.** The timelock group modulus is a **hardcoded 2048-bit constant**
`rsa2048` (`src/lib_crypto/timelock.ml:84`-`89`), not user-supplied; a chest's
`locked_value`/`unlocked_value`/`vdf_proof` must each lie in `[0, rsa2048)`
(`timelock.ml:120`-`153`). The `time` argument to `OPEN_CHEST` has no explicit
numeric cap, but `IOpen_chest` first converts it with `Script_int.to_int`
(`script_interpreter.ml:1696`-`1699`): if it does not fit an OCaml `int` the
opening is treated as bogus and the instruction pushes `None`. Verification is a
single modular exponentiation `Z.powm` (not a `time`-length loop), so `time` is
effectively bounded only by gas and by the int conversion.

---

## 13. BLS12-381

`bls12_381_g1`, `bls12_381_g2`, `bls12_381_fr` values are parsed from `Bytes`
(and `Fr` also from `Int`) via fixed-length decoders
(`parse_bls12_381_g1/g2/fr`, `script_ir_translator.ml:1728-1768`). There is no
Michelson-level numeric limit: the byte string must decode to a valid curve
point / field element, else `Invalid_syntactic_constant (..., "a valid BLS12-381
… element")`. The serialized lengths are fixed by the curve (G1 = 48 bytes,
G2 = 96 bytes, Fr = 32 bytes) and enforced by the underlying `Script_bls`
decoders. `PAIRING_CHECK` accepts a list of pairs of arbitrary length, bounded
only by gas and operation size (`script_ir_translator.ml:4606`). See
[`./06-errors.md`](./06-errors.md).

**Confirmed: the compressed byte lengths are G1 = 48, G2 = 96, Fr = 32.** These
are enforced by the environment's `Script_bls.{G1,G2,Fr}.of_bytes_opt` decoders
(invoked at `script_ir_translator.ml:1731`, `:1745`, `:1759`): BLS public keys /
G1 points are 48 bytes and signatures / G2 points are 96 bytes (min-pk
instantiation, `bls12_381_signature.mli:42`-`49`), and `Fr` field elements are
32 bytes. A byte string of the wrong length fails to decode and yields
`Invalid_syntactic_constant`.

---

## 14. Internal operations, big-maps, events

| Limit | Value | File |
|-------|-------|------|
| Internal operations per top-level operation | **65 535** | `raw_context.ml:539`-`545` |

There **is** a hard numeric cap on internal operations: the internal-operation
nonce is allocated by `fresh_internal_nonce`, which fails with
`Too_many_internal_operations` once the counter reaches **65 535**
(`raw_context.ml:539`-`545`). This matches the `uint16` width of the nonce in
`apply_internal_results.ml`. Each `TRANSFER_TOKENS` / `CREATE_CONTRACT` /
`SET_DELEGATE` / `EMIT` consumes one nonce, so the cumulative fan-out of internal
operations across a whole top-level operation is bounded by this constant (and,
below it, by gas). This is observable from a contract that emits many internal
operations.

The following are **not** bounded by a fixed protocol constant (only by gas /
operation size):

- the **number of big-map allocations** per script;
- the **number / size of events** (`EMIT`) per call (also subject, with all
  other internal operations, to the 65 535 nonce cap above).

---

## 15. Smart-rollup constants (not Michelson)

For completeness, the following appear near the Michelson limits but are **not**
Michelson constraints — they bound smart-rollup proofs/messages, not script
type-checking or execution:

| Name | Value | File | Scope |
|------|-------|------|-------|
| `sc_max_wrapped_proof_binary_size` | 30_000 | `constants_repr.ml:98` | Smart-rollup refutation proof size — **rollup-only** |
| `sc_rollup_message_size_limit` | 4_096 | `constants_repr.ml:106` | Rollup inbox message size — rollup-only |
| `sc_rollup_max_number_of_messages_per_level` | 1_000_000 | `constants_repr.ml:113` | Rollup inbox messages per level — rollup-only |

A Michelson reimplementation can ignore Section 15 entirely.

---

## Summary table

| Limit | Value | Enforced at | Error |
|-------|-------|-------------|-------|
| `michelson_maximum_type_size` | 2001 nodes | `script_typed_ir.ml:294` | `Type_too_large` |
| `max_micheline_node_count` | 50_000 nodes | `global_constants_storage.ml:166` | `Expression_too_large` |
| `max_micheline_bytes_limit` | 50_000 bytes | `global_constants_storage.ml:167` | `Expression_too_large` |
| `max_allowed_global_constant_depth` | 10_000 | `global_constants_storage.ml:245` | `Expression_too_deep` |
| `max_operation_data_length` | 32_768 bytes | shell (constant `constants_repr.ml:49`) | (operation rejected) |
| annotation length | 255 | `script_ir_annot.ml:90`, `micheline_encoding.ml:97` | `Unexpected_annotation` |
| entrypoint name length | 31 | `entrypoint_repr.ml:35` | `Name_too_long` |
| `parse_uint10` (`DROP/DUP/DIG/DUG/DIP/PAIR/UNPAIR n`) | 0..1023 | `script_ir_translator.ml:1453` | `Invalid_syntactic_constant` |
| `parse_uint11` (`GET/UPDATE n`) | 0..2047 | `script_ir_translator.ml:1455` | `Invalid_syntactic_constant` |
| `PAIR n` / `UNPAIR n` minimum | n > 1 | `script_ir_translator.ml:3086,3113` | `Pair_bad_argument` / `Unpair_bad_argument` |
| `DUP n` minimum | n > 0 | `script_ir_translator.ml:2913` | `Dup_n_bad_argument` |
| `mutez` | 0 .. 2^63 − 1 | `tez_repr.ml:53` | `Addition_overflow` / `Multiplication_overflow` |
| `nat` / `int` / `timestamp` | unbounded (`Z.t`) | — | — |
| ticket amount | > 0, unbounded above | `ticket_amount.ml:30` | (`of_n` → None) |
| sapling `memo_size` | 0 .. 65535 | `sapling_repr.ml:82` | (decode error) |
| gas (saturation ceiling) | 2^62 − 1 (= `max_int`) | `saturation_repr.ml:58` | (clamps, no error) |
| `hard_gas_limit_per_operation` | parameter (default 1_040_000) | `gas_limit_repr.ml:237` | `Gas_limit_too_high` |
| `hard_gas_limit_per_block` | parameter (default 1_040_000) | block validation | `Block_quota_exceeded` |
| Sapling inputs per transaction | 5208 | `lib_sapling/core.ml:806` | (decode error) |
| Sapling outputs per transaction | 2019 | `lib_sapling/core.ml:807` | (decode error) |
| BLS byte lengths (compressed) | G1 = 48, G2 = 96, Fr = 32 | `script_ir_translator.ml:1731,1745,1759` | `Invalid_syntactic_constant` |
| internal operations per top-level operation | 65 535 | `raw_context.ml:539` | `Too_many_internal_operations` |
