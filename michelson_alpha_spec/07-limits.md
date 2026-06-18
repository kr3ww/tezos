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

Type size is the count of type nodes (`script_typed_ir.ml:263`). A leaf/atomic
type (`unit`, `int`, `nat`, `bool`, `key`, `string`, `address`, …) has size
**1** (`script_typed_ir.ml:275`). A compound type contributes **1** for its own
node plus the sizes of its parameters:

- a type with one parameter (`option`, `list`, `set`, `contract`, `ticket`, …)
  has size `1 + size(parameter)` (`script_typed_ir.ml:297`);
- a type with two parameters (`pair`, `or`, `map`, `big_map`, `lambda`) has
  size `1 + size(parameter1) + size(parameter2)` (`script_typed_ir.ml:299`).

So size counts type nodes only; annotations, `memo_size` arguments and the like
do **not** add to it. The bound is *inclusive*: a type whose node count is
exactly 2001 is accepted, and only one of 2002 or more is rejected
(`script_typed_ir.ml:294`).

> The constant is named after a historical detail: an earlier limit of 1000
> was applied to `<parameter_type>` and `<storage_type>` separately but not to
> their pair, so the effective combined bound was `2 * 1000 + 1 = 2001`
> (`constants_repr.ml:57-62`). The single combined limit is now exactly 2001.

### Enforcement site & error

A type whose node count exceeds 2001 is rejected with the error
`michelson_v1.type_too_large`, carrying the location and the maximum (2001)
(`script_typed_ir.ml:291`, `script_tc_errors.ml:150`,
`script_tc_errors_registration.ml:691`). See
[`./06-errors.md`](./06-errors.md).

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

The expanded expression is rejected when `nodes > 50_000` or
`string_bytes + z_bytes > 50_000` (`global_constants_storage.ml:160-167`). This
check runs **only when an expansion actually occurred**
(`global_constants_storage.ml:227-233`); on failure the error is
`Expression_too_large` (`global_constants_storage.ml:71,132`). See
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

When registering a global constant, an expanded expression whose depth exceeds
10_000 is rejected with `Expression_too_deep`
(`global_constants_storage.ml:63,80,243`). See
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

**Confirmed:** the over-size rejection happens at the **shell/validation
layer**, not inside the protocol. The protocol defines and exposes the constant
`max_operation_data_length = 32 * 1024` (`constants_repr.ml:49`,
`main.ml:69-70`). An operation whose serialized size exceeds this value is
rejected with an *oversized operation* error carrying the offending `size` and
the `max`, both in the mempool path (`src/lib_shell/shell_operation.ml:63-66`)
and in block validation
(`src/lib_validation/block_validation.ml:486-490,1068-1069`). There is no
separate per-expression "max script size" guard inside the protocol: script size
is bounded only by this 32 kB operation limit together with gas (Section 5) and
the post-expansion Micheline size limits (Section 2).

### Micheline binary-decoding recursion

The Micheline binary decoder
(`/home/cue/git/tezos/src/lib_micheline/micheline_encoding.ml:142-243`) imposes
**no explicit max-depth or max-node guard**: the underlying binary reader has no
recursion-depth counter
(`/home/cue/git/tezos/data-encoding/src/binary_reader.ml`). Decoding is bounded
only by the available input bytes (hence by `max_operation_data_length`). The
only structural guard in the encoding is:

- each annotation string is bounded to **255** bytes
  (`micheline_encoding.ml:106,125`); an oversize annotation fails decoding with
  the message "Oversized annotation" (`micheline_encoding.ml:97`).

**Confirmed:** a pathologically deep binary Micheline term **can** exhaust the
native execution stack during decoding, *before* any protocol size or gas check
applies. The Micheline recursion node has no depth guard
(`micheline_encoding.ml:142-244`), and the binary reader propagates a native
stack overflow rather than converting it into a structured read error
(`binary_reader.ml:450-451`). The protocol's own depth guard (depth > 10000,
`script_ir_translator.ml:571`) runs only *after* deserialization, so it cannot
prevent this. In practice the 32 kB operation limit bounds the achievable depth,
but within that budget a crafted term can still overflow the native stack during
decode. (Per the project's error conventions, native stack-overflow and
out-of-memory conditions are non-deterministic runtime conditions and are never
reported as protocol errors.)

---

## 5. Gas limits

Gas limits are protocol **parameters** (changeable by governance), not fixed
constants. Each is a non-negative integral gas amount
(`constants_parametric_repr.ml:297-298`):

| Parameter | Value domain | Mainnet default |
|-----------|--------------|-----------------|
| `hard_gas_limit_per_operation` | non-negative integral gas | **1_040_000** (`/home/cue/git/tezos/src/proto_alpha/lib_parameters/default_parameters.ml:322`) |
| `hard_gas_limit_per_block` | non-negative integral gas | **1_040_000** (`default_parameters.ml:323`) |

### Enforcement & errors

- Per-operation: a declared `gas_limit` must satisfy
  `0 <= gas_limit <= hard_gas_limit_per_operation`
  (`gas_limit_repr.ml:235-239`); otherwise the operation is rejected with
  `gas_limit_too_high`.
- During execution, consuming beyond the remaining operation or block gas yields
  `gas_exhausted.operation` / `gas_exhausted.block`. See
  [`./05-gas-model.md`](./05-gas-model.md) and [`./06-errors.md`](./06-errors.md).

### Saturation bound

Gas is computed with **saturated arithmetic**: costs never overflow but clamp to
a ceiling. The ceiling equals the largest representable machine integer
(`saturation_repr.ml:58`), i.e. on a 64-bit runtime
**2^62 − 1 = 4_611_686_018_427_387_903**. Valid saturated integers lie in
`[0, ceiling)` (`saturation_repr.ml:62`). This bound is platform-defined (the
runtime's maximum integer), but mainnet nodes run 64-bit.

---

## 6. Entrypoint names

| Limit | Value | File |
|-------|-------|------|
| Max entrypoint name length | **31** characters | `entrypoint_repr.ml:35` |
| Allowed charset | `a-z A-Z 0-9 _ . % @` | `script_ir_annot.ml:55-57` |

### What they constrain

An entrypoint name is a non-empty string of length `1..31`
(`entrypoint_repr.ml:26-36`). The empty string is treated as the `default`
entrypoint (`entrypoint_repr.ml:96-100`). The exact string `"default"` is
reserved and rejected where an explicit entrypoint is expected
(`michelson_v1.unexpected_default_entrypoint`, `entrypoint_repr.ml:60`).

Entrypoint names derive from `%` field annotations, so they also obey the
annotation charset: every character must be one of `a-z A-Z 0-9 _ . % @`, and
the first character must be one of `a-z A-Z _ 0-9` (`script_ir_annot.ml:82-87`).

### Enforcement & error

A name longer than 31 characters is rejected
(`entrypoint_repr.ml:34-35`); strict parsers report
`michelson_v1.entrypoint_name_too_long` (`entrypoint_repr.ml:46,48`). The binary
encoding likewise bounds the named case to 31 bytes (`entrypoint_repr.ml:232`).
An invalid charset is reported as `michelson_v1.unexpected_annotation`
(Section 7). See [`./06-errors.md`](./06-errors.md).

---

## 7. Annotations

| Limit | Value | File |
|-------|-------|------|
| Max annotation length | **255** characters | `script_ir_annot.ml:65`, `micheline_encoding.ml:97,106,125` |
| Allowed charset | `a-z A-Z 0-9 _ . % @` | `script_ir_annot.ml:55-57` |
| First character (after the `:`/`@`/`%` sigil) | `a-z A-Z _ 0-9` | `script_ir_annot.ml:82-83` |

### What they constrain

Each annotation token has length `1..255` and starts with a sigil: `:` (type),
`@` (variable) or `%` (field) (`script_ir_annot.ml:74-108`). An annotation of
just the sigil (e.g. `@`, `:`, `%`) is an empty/wildcard annotation. The number
of annotations attached to a primitive is constrained by *kind* (e.g. a type
position accepts at most one type annotation; constructors accept up to two
field annotations) (`script_ir_annot.ml:125-163`).

### Enforcement & errors

- Length 0 or > 255: `michelson_v1.unexpected_annotation`
  (`script_ir_annot.ml:90-91`).
- Invalid character: `michelson_v1.unexpected_annotation`
  (`script_ir_annot.ml:60-62`).
- Wrong sigil / mis-grouped / too many: `michelson_v1.unexpected_annotation` or
  `michelson_v1.ungrouped_annotations` (`script_ir_annot.ml:108,148`).
- At the binary-decoding layer, an annotation token longer than 255 bytes fails
  decoding ("Oversized annotation", `micheline_encoding.ml:97,106,125`).

See [`./06-errors.md`](./06-errors.md).

---

## 8. Numeric instruction arguments (`PAIR n`, `DUP n`, `GET n`, …)

Two generic decoders bound the integer argument `n` of variadic instructions:

| Decoder | Bit width | Accepted range | File |
|---------|-----------|----------------|------|
| `parse_uint10` | 10 | **0 .. 1023** | `script_ir_translator.ml:1453` |
| `parse_uint11` | 11 | **0 .. 2047** | `script_ir_translator.ml:1455` |

Each decoder accepts a non-negative integer whose maximum is `2^width − 1`
(`script_ir_translator.ml:1436-1451`). An argument outside the range, or one
that is not a non-negative integer literal, is rejected with
`michelson_v1.invalid_syntactic_constant`, whose `expected_form` reads
"a positive *width*-bit integer (between 0 and *max*)"
(`script_ir_translator.ml:1446`). See [`./06-errors.md`](./06-errors.md).

Per-instruction usage and any additional minimum:

| Instruction | Decoder (max) | Extra constraint | Site | Error on extra constraint |
|-------------|---------------|------------------|------|---------------------------|
| `DROP n` | `parse_uint10` (1023) | — | `script_ir_translator.ml:2855` | — |
| `DUP n` | `parse_uint10` (1023) | `n > 0` | `2910,2913` | `michelson_v1.bad_dupn_argument` |
| `DIG n` | `parse_uint10` (1023) | — | `2944` | (`michelson_v1.bad_stack` if too deep) |
| `DUG n` | `parse_uint10` (1023) | — | `2953` | (`michelson_v1.bad_stack` if too deep) |
| `DIP n` | `parse_uint10` (1023) | — | `3808` | — |
| `PAIR n` | `parse_uint10` (1023) | `n > 1` | `3084,3086` | `michelson_v1.bad_pair_argument` |
| `UNPAIR n` | `parse_uint10` (1023) | `n > 1` | `3110,3113` | `michelson_v1.bad_unpair_argument` |
| `GET n` | `parse_uint11` (2047) | — | `3122` | (`michelson_v1.bad_stack` if no such field) |
| `UPDATE n` | `parse_uint11` (2047) | — | `3135` | — |

See [`./06-errors.md`](./06-errors.md) for these error ids.

> There is no separate "max comb/tuple arity" constant: the practical comb
> arity is bounded by `parse_uint10`/`parse_uint11` above **and** by
> `michelson_maximum_type_size` (Section 1), since a comb of arity `n` produces
> a right-nested `pair` type of size ≈ `2n − 1`.

---

## 9. Scalar value ranges

| Michelson type | Lower bound | Upper bound | File |
|----------------|-------------|-------------|------|
| `mutez` | 0 | **2^63 − 1 = 9_223_372_036_854_775_807** | `tez_repr.ml:53` |
| `nat` | 0 | **unbounded** (arbitrary precision) | `script_int.ml` |
| `int` | unbounded | **unbounded** (arbitrary precision) | `script_int.ml` |
| `timestamp` | unbounded | **unbounded** (arbitrary precision) | `script_timestamp.ml:27` |
| `bool`, `unit` | — | — | finite by construction |

- **`mutez`** is a non-negative integer bounded above by `2^63 − 1`
  (`tez_repr.ml:31,35,53`). Arithmetic exceeding this bound is rejected with
  `tez.addition_overflow` / `tez.multiplication_overflow`
  (`tez_repr.ml:40-43`). See [`./06-errors.md`](./06-errors.md).
- **`nat` / `int`** are arbitrary-precision integers (`script_int.ml`) with no
  protocol-imposed magnitude limit. In practice they are bounded by the encoded
  byte size (Section 4) and by the gas charged in proportion to their
  bit-length.
- **`timestamp`** is an arbitrary-precision integer (`script_timestamp.ml:27`)
  with no range check. (Its human-readable RFC-3339 notation is used only for
  display and falls back to the raw integer when it would fall outside the
  64-bit range, `script_timestamp.ml:40-46`.)

---

## 10. Tickets

| Limit | Value | File |
|-------|-------|------|
| Ticket amount | `> 0` (strictly positive), **no upper bound** | `ticket_amount.ml:30-31` |

A ticket amount is a `nat` (arbitrary precision) that is *strictly positive*:
amounts `<= 0` are rejected (`ticket_amount.ml:30-31`), and a subtraction that
would reach `0` yields the empty optional result (`ticket_amount.ml:41`). There
is no maximum amount. The JSON/binary encoding rejects non-positive values with
the message "expecting positive number" (`ticket_amount.ml:47-49`). See
[`./08-protocol-features.md`](./08-protocol-features.md).

**Confirmed: no aggregate ticket-balance maximum.** A per-owner ticket balance
is an arbitrary-precision integer (`ticket_storage.ml:45`) with only a
**non-negativity** invariant: a balance update that would go below zero fails
with `Negative_ticket_balance` carrying the offending key and balance
(`ticket_storage.ml:27,68-72`). Both an individual ticket amount and the
aggregate balance are arbitrary-precision with no upper bound; only strict
positivity (for amounts) and non-negativity (for balances) are enforced
(`ticket_amount.mli:29`).

---

## 11. Sapling

| Limit | Value | File |
|-------|-------|------|
| `memo_size` | **0 .. 65535** (`uint16`, `max_uint16 = 0xffff`) | `sapling_repr.ml:66-85` |

The `memo_size` of a `sapling_state`/`sapling_transaction` type is a 16-bit
unsigned integer (`sapling_repr.ml:66`): only values `0 <= n <= 65535` are
accepted (`sapling_repr.ml:82-85`); otherwise parsing fails with the message
"a positive 16-bit integer (between 0 and 65535)" (`sapling_repr.ml:77-80`).
All ciphertexts in a transaction must share the same memo size
(`sapling_repr.ml:51-57`). See
[`./08-protocol-features.md`](./08-protocol-features.md).

**Confirmed: per-transaction input/output caps.** A Sapling transaction is
bounded at deserialization to **inputs ≤ 5208** and **outputs ≤ 2019**
(`src/lib_sapling/core.ml:806-807` for the current encoding; `:856-857` for the
legacy encoding). These caps are enforced when the transaction is decoded. (The
`max_inputs`/`max_outputs = 100` values in the benchmark code are benchmark
parameters, **not** protocol limits.) Beyond these caps, cost is bounded by gas
and operation size.

---

## 12. Timelock (chest / `OPEN_CHEST`)

No Michelson-level **size** limit is imposed on a `chest` or `chest_key`. A
chest value is either decoded from its bytes or rejected, and its plaintext size
is exposed to charge gas in `OPEN_CHEST` (`script_typed_ir.ml:215`,
`script_interpreter.ml:1697`). The effective bound is therefore the operation
byte size (Section 4) and gas. See
[`./08-protocol-features.md`](./08-protocol-features.md).

**Confirmed: the RSA modulus is fixed, and `time` is bounded by gas + an integer
conversion.** The timelock group modulus is a **hardcoded 2048-bit constant**,
not user-supplied (`src/lib_crypto/timelock.ml:84-89`); a chest's
locked value, unlocked value and VDF proof must each lie in `[0, modulus)`
(`timelock.ml:120-153`). The `time` argument to `OPEN_CHEST` has no explicit
numeric cap, but it is first converted to a bounded machine integer
(`script_interpreter.ml:1696-1699`): if it does not fit, the opening is treated
as bogus and the instruction yields the empty optional result. Verification is a
single modular exponentiation (not a loop whose length depends on `time`), so
`time` is effectively bounded only by gas and by that integer conversion.

---

## 13. BLS12-381

`bls12_381_g1`, `bls12_381_g2`, `bls12_381_fr` values are parsed from a `bytes`
literal (and `Fr` also from an `int` literal) via fixed-length decoders
(`script_ir_translator.ml:1728-1768`). There is no Michelson-level numeric
limit: the byte string must decode to a valid curve point / field element,
otherwise the value is rejected with `michelson_v1.invalid_syntactic_constant`
whose `expected_form` reads "a valid BLS12-381 … element". The serialized
lengths are fixed by the curve (G1 = 48 bytes, G2 = 96 bytes, Fr = 32 bytes).
`PAIRING_CHECK` accepts a list of pairs of arbitrary length, bounded only by gas
and operation size (`script_ir_translator.ml:4606`). See
[`./06-errors.md`](./06-errors.md).

**Confirmed: the compressed byte lengths are G1 = 48, G2 = 96, Fr = 32.** These
are enforced by the BLS decoders invoked at `script_ir_translator.ml:1731`,
`:1745`, `:1759`: G1 points (BLS public keys) are 48 bytes and G2 points (BLS
signatures) are 96 bytes (min-pk instantiation, `bls12_381_signature.mli:42-49`),
and `Fr` field elements are 32 bytes. A byte string of the wrong length fails to
decode and yields `michelson_v1.invalid_syntactic_constant`.

---

## 14. Internal operations, big-maps, events

| Limit | Value | File |
|-------|-------|------|
| Internal operations per top-level operation | **65 535** | `raw_context.ml:539`-`545` |

There **is** a hard numeric cap on internal operations: each internal operation
consumes one internal-operation nonce, and once the nonce counter reaches
**65 535** the next allocation fails with `Too_many_internal_operations`
(`raw_context.ml:539-545`). This matches the 16-bit unsigned width of the nonce.
Each `TRANSFER_TOKENS` / `CREATE_CONTRACT` / `SET_DELEGATE` / `EMIT` consumes one
nonce, so the cumulative fan-out of internal operations across a whole top-level
operation is bounded by this constant (and, below it, by gas). This is
observable from a contract that emits many internal operations.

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

## 16. Contract cache size

| Limit | Mainnet default | File |
|-------|----------------:|------|
| `cache_script_size` (total contract-cache size) | **100_000_000** | `default_parameters.ml:401` |

The contract cache (which holds already-deserialized and already-elaborated
scripts; see [§5 gas model](./05-gas-model.md)) is a least-recently-used
structure bounded by a **total size** of `cache_script_size`, a protocol
parameter whose mainnet default is `100_000_000`. The unit is the in-memory
script-size metric (a node-count measure), not serialized bytes. When inserting a
script would exceed the bound, least-recently-used scripts are evicted until it
fits. This limit is observable only through gas: it determines, as a function of
chain history, which calls pay full deserialization/elaboration gas (cache miss)
and which skip it (cache hit).

---

## Summary table

| Limit | Value | Enforced at | Error |
|-------|-------|-------------|-------|
| `michelson_maximum_type_size` | 2001 nodes | `script_typed_ir.ml:294` | `michelson_v1.type_too_large` |
| `max_micheline_node_count` | 50_000 nodes | `global_constants_storage.ml:166` | `Expression_too_large` |
| `max_micheline_bytes_limit` | 50_000 bytes | `global_constants_storage.ml:167` | `Expression_too_large` |
| `max_allowed_global_constant_depth` | 10_000 | `global_constants_storage.ml:245` | `Expression_too_deep` |
| `max_operation_data_length` | 32_768 bytes | shell (constant `constants_repr.ml:49`) | (operation rejected) |
| annotation length | 255 | `script_ir_annot.ml:90`, `micheline_encoding.ml:97` | `michelson_v1.unexpected_annotation` |
| entrypoint name length | 31 | `entrypoint_repr.ml:35` | `michelson_v1.entrypoint_name_too_long` |
| `cache_script_size` (contract cache total) | 100_000_000 (mainnet default) | `default_parameters.ml:401` | (LRU eviction; gas-only) |
| `parse_uint10` (`DROP/DUP/DIG/DUG/DIP/PAIR/UNPAIR n`) | 0..1023 | `script_ir_translator.ml:1453` | `michelson_v1.invalid_syntactic_constant` |
| `parse_uint11` (`GET/UPDATE n`) | 0..2047 | `script_ir_translator.ml:1455` | `michelson_v1.invalid_syntactic_constant` |
| `PAIR n` / `UNPAIR n` minimum | n > 1 | `script_ir_translator.ml:3086,3113` | `michelson_v1.bad_pair_argument` / `michelson_v1.bad_unpair_argument` |
| `DUP n` minimum | n > 0 | `script_ir_translator.ml:2913` | `michelson_v1.bad_dupn_argument` |
| `mutez` | 0 .. 2^63 − 1 | `tez_repr.ml:53` | `tez.addition_overflow` / `tez.multiplication_overflow` |
| `nat` / `int` / `timestamp` | unbounded (arbitrary precision) | — | — |
| ticket amount | > 0, unbounded above | `ticket_amount.ml:30` | (no error; empty result) |
| sapling `memo_size` | 0 .. 65535 | `sapling_repr.ml:82` | (decode error) |
| gas (saturation ceiling) | 2^62 − 1 (machine max integer) | `saturation_repr.ml:58` | (clamps, no error) |
| `hard_gas_limit_per_operation` | parameter (default 1_040_000) | `gas_limit_repr.ml:237` | `gas_limit_too_high` |
| `hard_gas_limit_per_block` | parameter (default 1_040_000) | block validation | `gas_exhausted.block` |
| Sapling inputs per transaction | 5208 | `lib_sapling/core.ml:806` | (decode error) |
| Sapling outputs per transaction | 2019 | `lib_sapling/core.ml:807` | (decode error) |
| BLS byte lengths (compressed) | G1 = 48, G2 = 96, Fr = 32 | `script_ir_translator.ml:1731,1745,1759` | `michelson_v1.invalid_syntactic_constant` |
| internal operations per top-level operation | 65 535 | `raw_context.ml:539` | `Too_many_internal_operations` |
