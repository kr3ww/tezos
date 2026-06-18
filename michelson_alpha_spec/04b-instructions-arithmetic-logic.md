# Michelson Instructions — Comparison, Boolean, Bitwise, Arithmetic, String/Bytes

*This is document §4b of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index and scope.*

Unless an absolute path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`.

This document covers the **comparison**, **boolean/bitwise**, **bit-shift**,
**arithmetic** and **string/bytes** instructions. The type system is in
[`./03-type-system.md`](./03-type-system.md); the gas model in
[`./05-gas-model.md`](./05-gas-model.md); errors in
[`./06-errors.md`](./06-errors.md); limits in [`./07-limits.md`](./07-limits.md).

Stacks are written **top-on-left**: `a : b : S` means `a` is on top, `b`
second, `S` is the rest. The typing line is `before ⟶ after`.

General facts used throughout:

- `int` and `nat` are **arbitrary-precision** integers. Operations on them
  **never overflow**; there is no upper bound except the gas paid (gas scales
  with the byte-size of the operands — see
  [`./05-gas-model.md`](./05-gas-model.md)).
- `mutez` is an integer constrained to `[0, 2^63-1]`
  (`tez_repr.ml:53`). `mutez` arithmetic **can overflow/underflow** and then
  raises an error.
- A value typed `nat` is the same arbitrary-precision integer as `int` but is
  guaranteed non-negative by typing; the interpreter never re-checks this.

Gas costs below are stated in **milligas** (`1 gas = 1000 milligas`). Where a
cost depends on operand size, the relevant size metric is the **byte-size** of
the operand: for an `int`/`nat` of value `v` it is `⌈(1 + bitlength of |v|) / 8⌉`
(i.e. the number of bytes needed to write the magnitude, `0` for value `0`); for
a `string`/`bytes` it is its byte length; for a `mutez` it is always `8`; for a
`timestamp` it is the byte-size of its seconds count. `>>` denotes
floor-division by a power of two (`x >> 1 = ⌊x/2⌋`). All gas arithmetic is on
non-negative integers (see [`./05-gas-model.md`](./05-gas-model.md) §A, §C).

---

## 1. Comparison

### 1.1 `COMPARE`

**Syntax:** `COMPARE`

**Typing** (`script_ir_translator.ml:4176`):

```
COMPARE :: a : a : S  ⟶  int : S        (a must be a comparable type)
```

Both operands must have **the same** type (`check_item_ty`, `:4178`) and that
type must be **comparable** (`check_comparable`, `:4179`); otherwise a
typechecking error is raised (see [`./03-type-system.md`](./03-type-system.md)
for the comparable-type set and
[`./06-errors.md`](./06-errors.md) §5.4 for the error).

**Semantics** (`script_interpreter.ml:1160`, `script_comparable.ml:43`): pushes
an `int` that is exactly **`-1`, `0` or `1`** — the raw comparison result is
clamped to this range (any strictly-positive result becomes `1`, any
strictly-negative result becomes `-1`). The pushed value is `-1` when the first
operand is strictly **less** than the second, `0` when equal, `1` when strictly
**greater**.

The **total order** per comparable type (`script_comparable.ml:47-79`):

| Type | Order |
|------|-------|
| `unit` | all `unit` values equal (`0`). |
| `never` | uninhabited; no values exist to compare. |
| `bool` | `false < true`. |
| `int`, `nat` | numeric order on the integer value. |
| `string` | **byte-wise lexicographic** on the raw bytes (unsigned per-byte comparison, shorter-is-smaller on a common prefix). |
| `bytes` | **byte-wise lexicographic** (unsigned per-byte, shorter-is-smaller on a common prefix). |
| `mutez` | numeric order on the integer value in `[0, 2^63-1]`. |
| `key_hash` | orders by **algorithm tag first** (Ed25519 < Secp256k1 < P256 < BLS), then by the hash bytes within a tag. |
| `key` (public key) | by algorithm tag, then by the serialized public key. |
| `signature` | byte-wise order over the serialized signature. |
| `timestamp` | numeric order (seconds since the epoch). |
| `chain_id` | byte comparison of the 4-byte chain id. |
| `address` | first compare the **destination**, and **only on a tie** compare the **entrypoint** (`script_comparable.ml:31`). Destinations are ordered by kind (implicit account < originated contract < rollups…) then by their address bytes. The default entrypoint sorts before named ones. |
| `option a` | `None < Some _`; two `Some x`, `Some y` compare by comparing `x` with `y` (`:75-79`). |
| `pair a b` | **lexicographic**: compare the left components; on a tie compare the right (`:63-68`). Right-combs of `pair` nest the same way. |
| `or a b` | `L _ < R _`; two `L x`, `L y` compare by `x`/`y`; two `R x`, `R y` compare by `x`/`y` (`:69-74`). |

> Note: `set`, `map`, `list`, `lambda`, `operation`, `contract`, `ticket`,
> `big_map`, `sapling_state`, `bls12_381_*` are **not** comparable and cannot
> appear under `COMPARE`.

**Errors:** typechecking only (non-comparable type, or type mismatch). No
runtime error.

**Gas:** `COMPARE` recurses over the comparable type, **summing** a per-leaf and
per-constructor cost. For two scalar leaf operands of byte-sizes `s1`, `s2`, let
`w = min(s1, s2) − 1`; the leaf cost is

> **`(w >> 6) + (w >> 7) + 35`** milligas

(this is the `cost_N_ICompare s1 s2` formula). The specific leaf/constructor
charges are:

| Leaf / constructor | Milligas |
|--------------------|----------|
| `unit` | 10 |
| `bool` | 35 (= leaf formula at sizes 1,1) |
| `mutez` | 35 (sizes 8,8) |
| `int`, `nat` | `(w>>6)+(w>>7)+35`, `w = min(byte-sizes)−1` |
| `string`, `bytes` | `(w>>6)+(w>>7)+35`, `w = min(byte-lengths)−1` |
| `timestamp` | `(w>>6)+(w>>7)+35`, `w = min(seconds byte-sizes)−1` |
| `key_hash` | leaf formula with both sizes = public-key-hash byte length |
| `key` (public key) | 92 |
| `signature` | 92 |
| `chain_id` | 30 |
| `address` | leaf formula with both sizes = (public-key-hash byte length + 31) |
| `pair a b` | 10 + cost(`a`) + cost(`b`) |
| `or a b` | 10 + cost of the present side |
| `option a` | 10 + cost(`a`) for `Some`, else 10 |

(see [§5](./05-gas-model.md) §C.5).

**Notes:** the order is a *total* order on each comparable type; this is what
`set`/`map` key ordering relies on. The result being clamped to `-1/0/1` (not
the raw `Z`/byte difference) is observable.

### 1.2 `EQ`, `NEQ`, `LT`, `GT`, `LE`, `GE`

**Syntax:** `EQ` | `NEQ` | `LT` | `GT` | `LE` | `GE`

**Typing** (`script_ir_translator.ml:4184`-`4213`): each consumes a single
`int` and pushes a `bool`:

```
EQ | NEQ | LT | GT | LE | GE :: int : S  ⟶  bool : S
```

**Semantics** (`script_interpreter.ml:1168`-`1197`): let `a` be the top `int`
and let `c` be its sign (`c < 0`, `= 0` or `> 0` according as `a` is negative,
zero or positive); push:

| Instr | Pushed `bool` |
|-------|---------------|
| `EQ`  | `c = 0` |
| `NEQ` | `c ≠ 0` |
| `LT`  | `c < 0` |
| `GT`  | `c > 0` |
| `LE`  | `c ≤ 0` |
| `GE`  | `c ≥ 0` |

These operate on an arbitrary `int`, not only on the `-1/0/1` produced by
`COMPARE`. The idiom is `COMPARE; <comparator>`, but `PUSH int 5; GT` is also
valid and tests `5 > 0`.

**Errors:** none at runtime.

**Gas:** **10 milligas** each (`EQ`, `NEQ`, `LT`, `GT`, `LE`, `GE` are all
constant-cost; see [§5](./05-gas-model.md) §C.1).

---

## 2. Boolean and bitwise instructions

`AND`, `OR`, `XOR`, `NOT` are overloaded over `bool`, and bitwise over
`nat`/`int`/`bytes`. The full overload sets follow.

### 2.1 `AND`

**Overloads** (`script_ir_translator.ml:3979`, `:4137`, `:4142`, `:4147`):

```
AND :: bool  : bool  : S  ⟶  bool  : S
AND :: nat   : nat   : S  ⟶  nat   : S
AND :: int   : nat   : S  ⟶  nat   : S     (note: int is on top, nat below)
AND :: bytes : bytes : S  ⟶  bytes : S
```

**Semantics:**

- `bool/bool` (`IAnd`, `script_interpreter.ml:1006`): logical `x && y`.
- `nat/nat` (`IAnd_nat`, `:1102`): bitwise AND of the two non-negative
  integers. Result `nat`.
- `int/nat` (`IAnd_int_nat`, `:1106`): the top operand is an `int` (possibly
  negative), treated as **two's-complement with infinite sign extension**, so a
  negative `int` ANDed with a `nat` produces a `nat` (e.g. `-1 AND n = n`, since
  `-1` is all-ones). The result type is `nat`.
- `bytes/bytes` (`IAnd_bytes`, `:955`): **the longer operand is left-truncated
  to the length of the shorter one**, then a per-byte AND is done. Result length
  = `min(len a, len b)`. Example: `0x1234 AND 0x30 = 0x34 AND 0x30 = 0x30`;
  `0x12f00f AND 0x0fff = 0xf00f AND 0x0fff = 0x000f`.

**Errors:** none at runtime.

**Gas:**

- `bool/bool`: **10 milligas** (constant).
- `nat/nat`, `int/nat`, `bytes/bytes`: **`(m >> 1) + 35`** milligas, where `m`
  is the **smaller** of the two operand byte-sizes (`min(s1, s2)`).

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 2.2 `OR`

**Overloads** (`script_ir_translator.ml:3974`, `:4128`, `:4132`):

```
OR :: bool  : bool  : S  ⟶  bool  : S
OR :: nat   : nat   : S  ⟶  nat   : S
OR :: bytes : bytes : S  ⟶  bytes : S
```

(There is **no** `int` overload for `OR`/`XOR`.)

**Semantics:**

- `bool/bool` (`IOr`, `:1002`): logical `x || y`.
- `nat/nat` (`IOr_nat`, `:1098`): bitwise OR.
- `bytes/bytes` (`IOr_bytes`, `:951`): **the shorter operand is 0-padded on the
  left** to the longer length, then per-byte OR. Result length =
  `max(len a, len b)`. Example: `0x1200 OR 0x34 = 0x1234`;
  `0x0012 OR 0xff = 0x00ff`.

**Gas:**

- `bool/bool`: **10 milligas** (constant).
- `nat/nat`, `bytes/bytes`: **`(M >> 1) + 35`** milligas, where `M` is the
  **larger** of the two operand byte-sizes (`max(s1, s2)`).

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 2.3 `XOR`

**Overloads** (`script_ir_translator.ml:3984`, `:4152`, `:4157`):

```
XOR :: bool  : bool  : S  ⟶  bool  : S
XOR :: nat   : nat   : S  ⟶  nat   : S
XOR :: bytes : bytes : S  ⟶  bytes : S
```

**Semantics:**

- `bool/bool` (`IXor`, `:1010`): logical XOR (`true` iff the operands differ).
- `nat/nat` (`IXor_nat`, `:1110`): bitwise XOR; result `nat`.
- `bytes/bytes` (`IXor_bytes`, `:959`): **shorter operand 0-padded on the
  left**, then per-byte XOR. Result length = `max(len a, len b)`. Example:
  `0x0012 XOR 0xff = 0x0012 XOR 0x00ff = 0x00ed`.

**Gas:**

- `bool/bool`: **15 milligas** (constant).
- `nat/nat`: **`(M >> 1) + 35`** milligas, `M = max(s1, s2)` (byte-sizes).
- `bytes/bytes`: **`(M >> 1) + 40`** milligas, `M = max(len a, len b)`.

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 2.4 `NOT`

**Overloads** (`script_ir_translator.ml:3989`, `:4162`, `:4166`, `:4171`):

```
NOT :: bool  : S  ⟶  bool : S
NOT :: nat   : S  ⟶  int  : S
NOT :: int   : S  ⟶  int  : S
NOT :: bytes : S  ⟶  bytes : S
```

**Semantics:**

- `bool` (`INot`, `:1015`): logical negation.
- `nat→int` and `int→int` (both `INot_int`, `:1114`): bitwise complement in
  **two's-complement** with infinite sign extension, i.e. `NOT x = −x − 1`
  (always negative-or-zero for `x ≥ 0`: `NOT 0 = −1`, `NOT 5 = −6`). The result
  type is always **`int`** even for the `nat` input.
- `bytes` (`INot_bytes`, `:963`): per-byte complement, **same length** as input.
  Example: `NOT 0xff00 = 0x00ff`.

**Gas:**

- `bool`: **10 milligas** (constant).
- `nat→int`, `int→int`: **`(s >> 1) + 25`** milligas, `s` = operand byte-size.
- `bytes`: **`(s >> 1) + 30`** milligas, `s` = operand byte length.

(see [§5](./05-gas-model.md) §C.1, §C.2).

---

## 3. Bit shifts

### 3.1 `LSL`

**Overloads** (`script_ir_translator.ml:4108`, `:4113`):

```
LSL :: nat   : nat : S  ⟶  nat   : S
LSL :: bytes : nat : S  ⟶  bytes : S
```

(Top operand is the value, second operand is the shift amount.)

**Semantics:**

- `nat/nat` (`ILsl_nat`, `script_interpreter.ml:389,1096`): if the shift amount
  `y > 256` raises `Overflow` (`:396`); otherwise computes `x << y`, an
  unbounded result. So the shift amount must be in `[0, 256]`.
- `bytes/nat` (`ILsl_bytes`, `:409,946`): the bound is **different** — if the
  shift amount `> 64000` raises `Overflow` (`:416`). Otherwise the bytes are
  shifted left, **growing** the byte string: the result is longer than the
  input for any non-zero shift. Example: `0x12 LSL 1 = 0x0024`;
  `0x0012 LSL 9 = 0x00002400`.

**Errors:** `Overflow (loc, trace)` — `nat` shift amount `> 256`, or `bytes`
shift amount `> 64000`. See [`./06-errors.md`](./06-errors.md) §2.

**Gas:**

- `nat/nat`: **`128 + (s >> 1)`** milligas, where `s` is the byte-size of the
  shifted value.
- `bytes/nat`: **`65 + (s >> 1) + (s >> 2) + (shift >> 4)`** milligas, where `s`
  is the byte length of the value and `shift` is the (numeric) shift amount.

(see [§5](./05-gas-model.md) §C.4).

### 3.2 `LSR`

**Overloads** (`script_ir_translator.ml:4118`, `:4123`):

```
LSR :: nat   : nat : S  ⟶  nat   : S
LSR :: bytes : nat : S  ⟶  bytes : S
```

**Semantics:**

- `nat/nat` (`ILsr_nat`, `:399,1097`): if the shift amount `y > 256` raises
  `Overflow` (`:406`). Otherwise `x >> y` (a logical right shift on the
  non-negative value).
- `bytes/nat` (`ILsr_bytes`, `:947`): **no upper bound** on the shift amount. If
  the shift amount is too large to fit a machine word the result is **empty
  bytes**. Otherwise the bytes are shifted right, dropping low bits and
  **shrinking** the result. Example: `0x1234 LSR 1 = 0x091a`;
  `0x1234 LSR 8 = 0x12`.

**Errors:** `Overflow (loc, trace)` for the **`nat`** overload only when shift
`> 256`. The `bytes` overload never errors.

**Gas:**

- `nat/nat`: **`(s >> 1) + 45`** milligas, where `s` is the byte-size of the
  shifted value.
- `bytes/nat`: let `w = s − (shift >> 3)` where `s` is the byte length of the
  input and `shift` is the (numeric) shift amount (defaulting to `s × 8` when no
  shift is supplied); cost is **`(w >> 1) + (w >> 2) + 55`** milligas.

(see [§5](./05-gas-model.md) §C.2).

---

## 4. Arithmetic

### 4.1 `NEG`

**Overloads** (`script_ir_translator.ml:4009,4013,4590,4594,4598`):

```
NEG :: int          : S  ⟶  int          : S
NEG :: nat          : S  ⟶  int          : S
NEG :: bls12_381_g1 : S  ⟶  bls12_381_g1 : S
NEG :: bls12_381_g2 : S  ⟶  bls12_381_g2 : S
NEG :: bls12_381_fr : S  ⟶  bls12_381_fr : S
```

**Semantics:**

- `int→int` and `nat→int` (both `INeg`, `script_interpreter.ml:1031`):
  arithmetic negation; the result is always typed `int`, so `NEG` on a `nat`
  returns a (possibly negative) `int`.
- `bls12_381_g1`/`g2` (`INeg_bls12_381_g1`/`g2`, `:1536,1540`): group negation
  (point negation).
- `bls12_381_fr` (`INeg_bls12_381_fr`, `:1544`): field negation.

**Gas:**

- `int`/`nat`: **`(s >> 1) + 25`** milligas, `s` = operand byte-size.
- `bls12_381_g1`: **50** milligas; `bls12_381_g2`: **70** milligas;
  `bls12_381_fr`: **30** milligas (all constant).

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 4.2 `ABS`

**Typing** (`script_ir_translator.ml:3994`):

```
ABS :: int : S  ⟶  nat : S
```

**Semantics** (`IAbs_int`, `script_interpreter.ml:1023`): absolute value,
returned as a `nat`. `ABS` on a non-negative `int` is the identity value-wise
(type changes to `nat`).

**Gas:** **`(s >> 1) + 20`** milligas, `s` = operand byte-size
(see [§5](./05-gas-model.md) §C.2).

### 4.3 `ISNAT`

**Typing** (`script_ir_translator.ml:3999`):

```
ISNAT :: int : S  ⟶  option nat : S
```

**Semantics** (`IIs_nat`, `script_interpreter.ml:1019`): if the `int` is `< 0`
pushes `None`; otherwise pushes `Some n` with the same value reinterpreted as
`nat`.

**Gas:** **10 milligas** (constant; see [§5](./05-gas-model.md) §C.1).

### 4.4 `INT`

**Overloads** (`script_ir_translator.ml:4004,3937,4585`):

```
INT :: nat          : S  ⟶  int : S
INT :: bytes        : S  ⟶  int : S
INT :: bls12_381_fr : S  ⟶  int : S
```

**Semantics:**

- `nat→int` (`IInt_nat`, `script_interpreter.ml:1027`): same numeric value,
  retyped as `int`.
- `bytes→int` (`IInt_bytes`, `:979`): **big-endian two's-complement** decoding.
  Empty bytes → `0`. If the top bit of the first byte is set, the value is
  negative. Examples: `0x00 → 0`, `0x01 → 1`, `0x7f → 127`, `0x80 → -128`,
  `0xff80 → -128`, `0xff8f → -129`. Leading `0x00`/`0xff` bytes do not change the
  value.
- `bls12_381_fr→int` (`IInt_bls12_381_fr`, `:1532`): the field element's
  canonical representative in `[0, r-1]` as an `int`.

**Gas:**

- `nat→int`: **10 milligas** (constant).
- `bytes→int`: **`(s >> 1) + (s × 2) + 20`** milligas, `s` = byte length.
- `bls12_381_fr→int`: **115 milligas** (constant).

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 4.5 `NAT`

**Typing** (`script_ir_translator.ml:3927`):

```
NAT :: bytes : S  ⟶  nat : S
```

(There is exactly **one** `NAT` overload: `bytes → nat`.)

**Semantics** (`INat_bytes`, `script_interpreter.ml:971`): **big-endian
unsigned** decoding (no sign bit, so the result is always `≥ 0`). Empty bytes
→ `0`; leading zero bytes are ignored. Examples: `0x00 → 0`, `0x01 → 1`,
`0x0001 → 1`, `0xff → 255`, `0x0100 → 256`.

**Gas:** **`(s >> 1) + (s × 2) + 45`** milligas, `s` = byte length
(see [§5](./05-gas-model.md) §C.2).

### 4.6 `BYTES`

**Overloads** (`script_ir_translator.ml:3922,3932`):

```
BYTES :: nat : S  ⟶  bytes : S
BYTES :: int : S  ⟶  bytes : S
```

**Semantics:**

- `nat→bytes` (`IBytes_nat`, `script_interpreter.ml:967`): **minimal-length
  big-endian unsigned** encoding (no sign extension, no leading zero byte).
  `0 → 0x` (empty bytes), `1 → 0x01`, `255 → 0xff`, `256 → 0x0100`. The byte
  length is `ceil(bitlength / 8)`.
- `int→bytes` (`IBytes_int`, `:975`): **minimal-length big-endian
  two's-complement** encoding such that the sign bit (top bit of the first byte)
  correctly represents the sign — i.e. an extra leading byte is added when the
  magnitude would otherwise set the sign bit incorrectly. `0 → 0x` (empty),
  `1 → 0x01`, `127 → 0x7f`, `-128 → 0x80`, **`128 → 0x0080`** (not `0x80`),
  **`-129 → 0xff7f`** (not `0x7f`), `0x8000 → 0x008000`.

**Round-tripping:** `n BYTES; NAT` is the identity on `nat`; `z BYTES; INT` is
the identity on `int`. (`NAT (BYTES n)` and `INT (BYTES z)` recover the value.)

**Gas:**

- `nat→bytes`: **`(s × 3) + 75`** milligas, `s` = operand byte-size.
- `int→bytes`: **`(s × 3) + 90`** milligas, `s` = operand byte-size.

(see [§5](./05-gas-model.md) §C.2).

### 4.7 `ADD`

**Overloads** (`script_ir_translator.ml`):

```
ADD :: nat          : nat          : S  ⟶  nat       : S   (:4033, IAdd_nat)
ADD :: int          : nat          : S  ⟶  int       : S   (:4023, IAdd_int)
ADD :: nat          : int          : S  ⟶  int       : S   (:4028, IAdd_int)
ADD :: int          : int          : S  ⟶  int       : S   (:4018, IAdd_int)
ADD :: timestamp    : int          : S  ⟶  timestamp : S   (:3859, IAdd_timestamp_to_seconds)
ADD :: int          : timestamp    : S  ⟶  timestamp : S   (:3863, IAdd_seconds_to_timestamp)
ADD :: mutez        : mutez        : S  ⟶  mutez     : S   (:3943, IAdd_tez)
ADD :: bls12_381_g1 : bls12_381_g1 : S  ⟶  bls12_381_g1 : S (:4531)
ADD :: bls12_381_g2 : bls12_381_g2 : S  ⟶  bls12_381_g2 : S (:4536)
ADD :: bls12_381_fr : bls12_381_fr : S  ⟶  bls12_381_fr : S (:4541)
```

**Semantics:**

- numeric overloads: exact sum, **never overflows**. `nat+nat→nat`; any
  combination involving an `int` returns `int`.
- `timestamp+int` / `int+timestamp` (`script_interpreter.ml:854,859`): add the
  `int` (seconds) to the timestamp (seconds since epoch); arbitrary-precision,
  no overflow.
- `mutez+mutez` (`tez_repr.ml:135`): if the sum exceeds `2^63-1` raises
  **`Addition_overflow`**; otherwise the `mutez` sum.
- `bls *_g1/g2/fr`: group/field addition.

**Errors:** `Addition_overflow (a,b)` for the `mutez` overload only (see
[`./06-errors.md`](./06-errors.md) §2.1).

**Gas:**

- `nat+nat`, `int+…`, `timestamp+int`, `int+timestamp`: **`(M >> 1) + 35`**
  milligas, where `M` is the **larger** of the two operand byte-sizes (a
  timestamp's byte-size is that of its seconds count).
- `mutez+mutez`: **20 milligas** (constant).
- `bls12_381_g1`: **900** milligas; `bls12_381_g2`: **2470** milligas;
  `bls12_381_fr`: **30** milligas (all constant).

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 4.8 `SUB`

**Overloads** (`script_ir_translator.ml`):

```
SUB :: int       : int       : S  ⟶  int       : S   (:4038, ISub_int)
SUB :: int       : nat       : S  ⟶  int       : S   (:4043, ISub_int)
SUB :: nat       : int       : S  ⟶  int       : S   (:4048, ISub_int)
SUB :: nat       : nat       : S  ⟶  int       : S   (:4053, ISub_int)
SUB :: timestamp : int       : S  ⟶  timestamp : S   (:3868, ISub_timestamp_seconds)
SUB :: timestamp : timestamp : S  ⟶  int       : S   (:3873, IDiff_timestamps)
```

**Semantics:**

- numeric overloads (all `ISub_int`): exact difference, **never overflows**,
  result is always **`int`** (even `nat - nat` can be negative, so it returns
  `int`, not `nat`).
- `timestamp - int` (`script_interpreter.ml:864`): subtract seconds; result
  `timestamp`.
- `timestamp - timestamp` (`:869`): difference in seconds as an `int`.

**`SUB` on `mutez` is REMOVED.** A `mutez/mutez` `SUB` is accepted **only in
legacy mode** (`script_ir_translator.ml:3948-3954`): in legacy mode it computes
the `mutez` difference and raises `Subtraction_underflow` when `y > x`;
**in non-legacy typechecking it is rejected** with
`Deprecated_instruction I_SUB`. New contracts must use `SUB_MUTEZ`. (Legacy
mode is used only for re-reading already-stored code, not for new
originations.)

**Errors:** `Deprecated_instruction I_SUB` (typechecking, non-legacy `mutez`
`SUB`); `Subtraction_underflow` (runtime, only the legacy `mutez` overload).
See [`./06-errors.md`](./06-errors.md) §2.1, §5.4.

**Gas:**

- numeric overloads, `timestamp − int`, `timestamp − timestamp`:
  **`(M >> 1) + 35`** milligas, `M` = larger of the two operand byte-sizes (a
  timestamp's byte-size is that of its seconds count).
- legacy `mutez − mutez`: **20 milligas** (constant).

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 4.9 `SUB_MUTEZ`

**Typing** (`script_ir_translator.ml:3955`):

```
SUB_MUTEZ :: mutez : mutez : S  ⟶  option mutez : S
```

**Semantics** (`ISub_tez`, `script_interpreter.ml:989`): total function. If
`x ≥ y` pushes `Some (x - y)`; if `x < y` pushes `None`. **Never raises.**

**Errors:** none.

**Gas:** **15 milligas** (constant; see [§5](./05-gas-model.md) §C.1).

### 4.10 `MUL`

**Overloads** (`script_ir_translator.ml`):

```
MUL :: int          : int          : S  ⟶  int   : S   (:4058, IMul_int)
MUL :: int          : nat          : S  ⟶  int   : S   (:4063, IMul_int)
MUL :: nat          : int          : S  ⟶  int   : S   (:4068, IMul_nat)
MUL :: nat          : nat          : S  ⟶  nat   : S   (:4073, IMul_nat)
MUL :: mutez        : nat          : S  ⟶  mutez : S   (:3961, IMul_teznat)
MUL :: nat          : mutez        : S  ⟶  mutez : S   (:3967, IMul_nattez)
MUL :: bls12_381_g1 : bls12_381_fr : S  ⟶  bls12_381_g1 : S (:4546, IMul_bls12_381_g1)
MUL :: bls12_381_g2 : bls12_381_fr : S  ⟶  bls12_381_g2 : S (:4552, IMul_bls12_381_g2)
MUL :: bls12_381_fr : bls12_381_fr : S  ⟶  bls12_381_fr : S (:4558, IMul_bls12_381_fr)
MUL :: nat          : bls12_381_fr : S  ⟶  bls12_381_fr : S (:4563, IMul_bls12_381_fr_z)
MUL :: int          : bls12_381_fr : S  ⟶  bls12_381_fr : S (:4568, IMul_bls12_381_fr_z)
MUL :: bls12_381_fr : int          : S  ⟶  bls12_381_fr : S (:4573, IMul_bls12_381_z_fr)
MUL :: bls12_381_fr : nat          : S  ⟶  bls12_381_fr : S (:4579, IMul_bls12_381_z_fr)
```

**Semantics:**

- numeric: exact product, **never overflows**. `nat*nat→nat`; any `int` operand
  makes it `int`.
- `mutez*nat` (`IMul_teznat`, `script_interpreter.ml:363,999`) and `nat*mutez`
  (`IMul_nattez`, `:376,1000`): if the `nat` factor does **not fit** in the
  `[0, 2^63-1]` range raises **`Overflow`** (`:371,384`); otherwise the product
  is computed, and if it exceeds `2^63-1` raises **`Multiplication_overflow`**.
- bls overloads:
  - `g1*fr`, `g2*fr` (`:1510,1514`): scalar multiplication of a group point by a
    field element.
  - `fr*fr` (`:1518`): field multiplication.
  - `nat*fr`, `int*fr` (`IMul_bls12_381_fr_z`, `:1522`) and `fr*nat`, `fr*int`
    (`IMul_bls12_381_z_fr`, `:1527`): the `nat`/`int` is reduced modulo the field
    order into a field element and multiplied. The integer side may be negative.

**Errors:** `Overflow` (the `nat` factor of a `mutez` MUL does not fit the mutez
range) and `Multiplication_overflow` (the `mutez` product overflows) — both for
the `mutez` overloads only. See [`./06-errors.md`](./06-errors.md) §2, §2.1.

**Gas:**

- `int*…`, `nat*nat`: let `w = s1 + s2` (sum of the two operand byte-sizes) and
  `t = log2(w + 1) × w` (where `log2 x = 1 + numbits(x)`, so `log2 0 = 1`); cost
  is **`(t >> 1) + (t >> 2) + (t >> 4) + 55`** milligas.
- `mutez*nat`, `nat*mutez`: **50 milligas** (constant).
- `bls12_381_g1 * fr`: **103000** milligas; `bls12_381_g2 * fr`: **220000**
  milligas; `fr * fr`: **45** milligas (all constant).
- `nat/int * fr` and `fr * nat/int`: **`(s >> 4) + s + 265`** milligas, where
  `s` is the byte-size of the integer operand.

(see [§5](./05-gas-model.md) §C.1, §C.2).

### 4.11 `EDIV`

Euclidean division. Returns `None` on division by zero; otherwise
`Some (quotient, remainder)`.

**Overloads** (`script_ir_translator.ml`):

```
EDIV :: nat   : nat   : S  ⟶  option (pair nat   nat)   : S  (:4103, IEdiv_nat)
EDIV :: nat   : int   : S  ⟶  option (pair int   nat)   : S  (:4098, IEdiv_nat)
EDIV :: int   : nat   : S  ⟶  option (pair int   nat)   : S  (:4093, IEdiv_int)
EDIV :: int   : int   : S  ⟶  option (pair int   nat)   : S  (:4088, IEdiv_int)
EDIV :: mutez : nat   : S  ⟶  option (pair mutez mutez) : S  (:4078, IEdiv_teznat)
EDIV :: mutez : mutez : S  ⟶  option (pair nat   mutez) : S  (:4083, IEdiv_tez)
```

**Euclidean rounding**: for dividend `n` and non-zero divisor `d`, the result
`(q, r)` satisfies `n = d*q + r` with **`0 ≤ r < |d|`** — the remainder is
**always non-negative** (this is the key property: it is *Euclidean*, not
truncating, division). Consequences:

| `n` | `d` | `q` | `r` |
|-----|-----|-----|-----|
| `7`  | `2`  | `3`  | `1` |
| `-7` | `2`  | `-4` | `1` |
| `7`  | `-2` | `-3` | `1` |
| `-7` | `-2` | `4`  | `1` |

The remainder is **always** a `nat` (it is `≥ 0`); the quotient is `int` unless
both operands are `nat` (then `nat`), per the overload table above.

**`mutez` overloads:**

- `mutez / nat` (`IEdiv_teznat`, `script_interpreter.ml:1055`): the mutez is
  divided by the `nat`. On non-zero divisor pushes
  `Some (quotient_mutez, remainder_mutez)` — both components are `mutez` (they
  always fit, `:1066`). Division by zero → `None`.
- `mutez / mutez` (`IEdiv_tez`, `:1072`): pushes
  `Some (quotient_nat, remainder_mutez)` — quotient is a **`nat`** (how many
  times the divisor fits), remainder is **`mutez`**. Division by zero → `None`.

**Division by zero:** in all overloads, `EDIV` by `0` yields **`None`**. It
never raises.

**Errors:** none at runtime.

**Gas:**

- `nat/…`, `int/…`: let `w = s1 − s2` (difference of dividend and divisor
  byte-sizes, floored at 0); cost is
  **`(w × 12) + (((w >> 10) + (w >> 13)) × s2) + (s1 >> 2) + s1 + 150`** milligas.
- `mutez / nat`: **70 milligas** (constant).
- `mutez / mutez`: **80 milligas** (constant).

(see [§5](./05-gas-model.md) §C.1, §C.2).

---

## 5. Strings and bytes

### 5.1 `CONCAT`

**Overloads** (`script_ir_translator.ml`):

```
CONCAT :: string      : string      : S  ⟶  string : S  (:3880, IConcat_string_pair)
CONCAT :: list string : S            ⟶  string : S       (:3885, IConcat_string)
CONCAT :: bytes       : bytes        : S  ⟶  bytes  : S  (:3901, IConcat_bytes_pair)
CONCAT :: list bytes  : S            ⟶  bytes  : S        (:3906, IConcat_bytes)
```

**Semantics:**

- `string/string` (`IConcat_string_pair`, `script_interpreter.ml:875`): the two
  strings concatenated (top operand first / on the left of the result).
- `list string` (`IConcat_string`, `:880`): concatenation of all list elements
  **in list order**, no separator. Empty list → empty string.
- `bytes/bytes` (`IConcat_bytes_pair`, `:912`): top operand first.
- `list bytes` (`IConcat_bytes`, `:917`): all elements concatenated in order;
  empty list → empty bytes.

The result of `string` concatenation is still a valid printable Michelson
string (concatenation of printable strings is printable; see
[`./02-data-model.md`](./02-data-model.md) for the string character set).

**Errors:** none at runtime.

**Gas:**

- `string/string`, `bytes/bytes`: **`((s1 + s2) >> 1) + 45`** milligas, where
  `s1`, `s2` are the byte lengths of the two operands.
- `list string`, `list bytes` (charged in two parts): an upfront precheck of
  **`length × 10`** milligas (`length` = number of list elements), then
  **`100 + (T >> 1)`** milligas, where `T` is the total byte length of all
  elements concatenated.

(see [§5](./05-gas-model.md) §C.2, §C.4).

### 5.2 `SIZE`

**Overloads** (`script_ir_translator.ml`):

```
SIZE :: string  : S  ⟶  nat : S   (:3895, IString_size)
SIZE :: bytes   : S  ⟶  nat : S   (:3917, IBytes_size)
SIZE :: list a  : S  ⟶  nat : S   (:3238, IList_size)
SIZE :: set a   : S  ⟶  nat : S   (:3363, ISet_size)
SIZE :: map k v : S  ⟶  nat : S   (:3483, IMap_size)
```

**Semantics** — pushes a `nat`:

- `string` (`IString_size`, `script_interpreter.ml:907`): **byte length** of
  the string (since strings are printable ASCII, byte length = character count).
- `bytes` (`IBytes_size`, `:942`): number of bytes.
- `list` (`IList_size`, `:763`): number of elements.
- `set` (`ISet_size`, `:784`): number of elements.
- `map` (`IMap_size`, `:814`): number of bindings.

**Errors:** none.

**Gas:** all constant — `string`: **15 milligas**; `bytes`, `list`, `set`,
`map`: **10 milligas** each (see [§5](./05-gas-model.md) §C.1).

### 5.3 `SLICE`

**Overloads** (`script_ir_translator.ml`):

```
SLICE :: nat : nat : string : S  ⟶  option string : S  (:3889, ISlice_string)
SLICE :: nat : nat : bytes  : S  ⟶  option bytes  : S  (:3911, ISlice_bytes)
```

Stack: `offset : length : value : S` (offset on top, then length, then the
string/bytes).

**Semantics** (`ISlice_string` `script_interpreter.ml:894`; `ISlice_bytes`
`:931`): let `len` be the size of the value. Compute on arbitrary-precision
`Z`. The slice is returned **iff**

```
offset < len   AND   offset + length ≤ len
```

(`script_interpreter.ml:899-900,936-937`). When the condition holds, pushes
`Some (sub value offset length)` — the substring/sub-bytes of `length` bytes
starting at `offset` (0-based). Otherwise pushes **`None`**.

Edge cases implied by the strict `offset < len`:

- `offset = len` always gives `None`, **even when `length = 0`** (the test is
  strictly `offset < len`; you cannot slice the empty tail at the very end). In
  particular `SLICE` on an **empty** string/bytes (`len = 0`) always returns
  `None`, because no `nat` offset satisfies `offset < 0`.
- `length = 0` with `offset < len` returns `Some ""` / `Some 0x` (empty).

**Errors:** none at runtime (out-of-range is `None`, not an error).

**Gas:** **`(s >> 1) + 25`** milligas for both overloads, where `s` is the byte
length of the sliced value (see [§5](./05-gas-model.md) §C.2).

---

## 6. Cross-references

- Comparable-type set and type properties:
  [`./03-type-system.md`](./03-type-system.md).
- `Overflow`, `Addition_overflow`, `Subtraction_underflow`,
  `Multiplication_overflow`, `Deprecated_instruction`:
  [`./06-errors.md`](./06-errors.md).
- Exact gas constants/formulas for every cost entry named above:
  [`./05-gas-model.md`](./05-gas-model.md).
- Numeric/`mutez`/`bytes` value limits:
  [`./07-limits.md`](./07-limits.md).
