# Michelson Instructions — Collections, Crypto/Hashing, Serialization (Tezos protocol `alpha`)

*This is document §4c of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index and scope.*

Unless an absolute path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`.

This document specifies the observable behaviour of the **collection**
instructions (`CONS`, `NIL`, `EMPTY_SET`, `EMPTY_MAP`, `EMPTY_BIG_MAP`, `MEM`,
`GET`, `GET n`, `UPDATE`, `UPDATE n`, `GET_AND_UPDATE`), the **crypto / hashing**
instructions (`HASH_KEY`, `CHECK_SIGNATURE`, `BLAKE2B`, `SHA256`, `SHA512`,
`KECCAK`, `SHA3`, `PAIRING_CHECK`, `OPEN_CHEST`) and the **serialization**
instructions (`PACK`, `UNPACK`).

Conventions: stacks are written top-on-left, `S` is the rest of the stack. Type
notation and properties are defined in [`./03-type-system.md`](./03-type-system.md);
the byte-level value format used by `PACK`/`UNPACK` is in
[`./02-data-model.md`](./02-data-model.md); gas in
[`./05-gas-model.md`](./05-gas-model.md); errors in
[`./06-errors.md`](./06-errors.md); big maps and tickets in
[`./08-protocol-features.md`](./08-protocol-features.md).

Each instruction's cost is charged **before** the step executes, unless the
instruction additionally consumes gas from inside the context (noted where
relevant, e.g. the on-chain reads of `big_map` operations). All gas formulas
below are reproduced in milligas (`1 gas = 1000 milligas`); the cost-function
names in parentheses are non-normative pointers into [§5](./05-gas-model.md).

---

## A. Collections

### Ordering model (sets and maps)

`set` and `map` are immutable, ordered collections with no duplicate keys. The
ordering used for every set/map operation (membership, insertion, removal,
lookup, and iteration order) is the **total order on the comparable key type**
(`script_set.ml:42`, `script_map.ml:57`). This is the same order documented for
`COMPARE` in
[`./03-type-system.md`](./03-type-system.md). There are no duplicate keys; an
update with an already-present key replaces it.

`big_map` is **lazy storage**: its contents live partly on-chain and partly in
an in-memory **overlay** (`diff`) of pending changes. Operations are keyed by the
**Blake2b script-expr hash** of the (packed) key, not by the comparable order;
see [§A.13](#a13-big_map-mem--get--update--get_and_update-lazy) and
[`./08-protocol-features.md`](./08-protocol-features.md).

---

### A.1 `CONS`

**Syntax** `CONS`

**Typing**

```
CONS :: a : list a : S  ⟶  list a : S
```

The element type must equal the list's element type
(`script_ir_translator.ml:3208`).

**Semantics** Prepends the element to the front of the list
(`script_interpreter.ml:734`-`736`); the list's length grows by 1. No re-ordering
occurs (lists are sequences, not sets).

**Errors** Element/list type mismatch is a typechecking error
(`Bad_stack_item` / type-equality failure; [`./06-errors.md`](./06-errors.md)).

**Gas** Constant **10 milligas** (`cost_N_ICons_list`; see [§5](./05-gas-model.md)).

---

### A.2 `NIL ty`

**Syntax** `NIL ty`

**Typing**

```
NIL ty :: S  ⟶  list ty : S
```

`ty` is parsed with `parse_any_ty` — any well-formed type, **including**
non-pushable types, is accepted (`script_ir_translator.ml:3200`-`3206`).

**Semantics** Pushes the empty list `Script_list.empty` (length 0)
(`script_interpreter.ml:738`-`740`).

**Gas** Constant **10 milligas** (`cost_N_INil`; see [§5](./05-gas-model.md)).

---

### A.3 `EMPTY_SET cty`

**Syntax** `EMPTY_SET cty`

**Typing**

```
EMPTY_SET cty :: S  ⟶  set cty : S
```

`cty` must be a **comparable** type (`parse_comparable_ty`,
`script_ir_translator.ml:3312`-`3318`).

**Semantics** Pushes an empty set whose comparison function is fixed to
`compare_comparable cty` (`script_set.ml:34`-`54`). Size 0.

**Gas** Constant **300 milligas** (`cost_N_IEmpty_set`; see [§5](./05-gas-model.md)).

---

### A.4 `EMPTY_MAP kty vty`

**Syntax** `EMPTY_MAP kty vty`

**Typing**

```
EMPTY_MAP kty vty :: S  ⟶  map kty vty : S
```

`kty` must be **comparable**; `vty` is any well-formed type (`parse_any_ty`)
(`script_ir_translator.ml:3368`-`3380`).

**Semantics** Pushes an empty map ordered by `compare_comparable kty`
(`script_map.ml:49`-`71`). Size 0.

**Gas** Constant **300 milligas** (`cost_N_IEmpty_map`; see [§5](./05-gas-model.md)).

---

### A.5 `EMPTY_BIG_MAP kty vty`

**Syntax** `EMPTY_BIG_MAP kty vty`

**Typing**

```
EMPTY_BIG_MAP kty vty :: S  ⟶  big_map kty vty : S
```

`kty` must be **comparable**; `vty` must be a valid **big-map value type** (it
must not itself contain a `big_map`/lazy-storage type, checked by
`parse_big_map_value_ty`, `script_ir_translator.ml:3488`-`3499`).

**Semantics** Pushes a fresh empty big map with no on-chain backing and no
pending changes (`script_big_map.ml:32`-`39`). Such a big map has no storage
identifier; it is materialized (assigned a fresh id) only when it becomes part of
persisted storage (see
[`./08-protocol-features.md`](./08-protocol-features.md)).

**Gas** Constant **300 milligas** (`cost_N_IEmpty_big_map`; see [§5](./05-gas-model.md)).

---

### A.6 `MEM` (membership)

**Syntax** `MEM`

**Typing** (three overloads; `script_ir_translator.ml:3351`, `:3449`, `:3500`)

```
MEM :: a : set a       : S  ⟶  bool : S
MEM :: k : map k v     : S  ⟶  bool : S
MEM :: k : big_map k v : S  ⟶  bool : S
```

The probed element/key type must equal the collection's element/key type.

**Semantics**
- **set**: `Script_set.mem` — true iff the element is in the boxed set
  (`script_interpreter.ml:776`-`778`, `script_set.ml:74`).
- **map**: `Script_map.mem` — true iff the key is bound
  (`script_interpreter.ml:795`-`797`, `script_map.ml:99`).
- **big_map**: lazy read; see [§A.13](#a13-big_map-mem--get--update--get_and_update-lazy).
  Returns true iff the key is present **and not tombstoned**: the overlay is
  consulted first, then on-chain storage (`script_big_map.ml:41`-`50`).

**Errors** Type mismatch ⇒ typechecking error
([`./06-errors.md`](./06-errors.md)). big_map MEM may also raise gas/storage
read errors at runtime.

**Gas** (`log2 x = 1 + numbits x`, so `log2 0 = 1`; `>>` is floor division by a
power of two — see [§5 §A.2](./05-gas-model.md). All formulas in milligas.)

- **set**: with `s1` = byte size of the probed element and `s2` = set
  cardinality, let `w3 = log2(s2 + 1) × s1`; cost is
  `(w3 >> 5) + (w3 >> 6) + (w3 >> 7) + (w3 >> 9) + 40` (`cost_N_ISet_mem`).
- **map**: with `s1` = byte size of the probed key and `s2` = map cardinality,
  let `w3 = log2(s2 + 1) × s1`; cost is `(w3 >> 5) + (w3 >> 6) + 45`
  (`cost_N_IMap_mem`).
- **big_map**: the same `cost_N_IMap_mem` formula but with the key size fixed to
  the **script-expr hash length, 32 bytes** (`s1 = 32`) and `s2` = the number of
  distinct keys touched in the overlay, charged at dispatch — **plus** the
  on-chain read cost charged inside the context for the lookup.

See [§5](./05-gas-model.md).

---

### A.7 `GET` over `map` / `big_map`

**Syntax** `GET`

**Typing** (`script_ir_translator.ml:3455`, `:3507`)

```
GET :: k : map k v     : S  ⟶  option v : S
GET :: k : big_map k v : S  ⟶  option v : S
```

**Semantics**
- **map**: `Script_map.get` returns `Some v` if bound, else `None`
  (`script_interpreter.ml:799`-`801`, `script_map.ml:73`).
- **big_map**: lazy read; overlay first, then on-chain. A tombstone (`None` in
  the overlay) yields `None`. An on-chain value is **deserialized and re-parsed**
  at value type `v` with `legacy:true`, allowing forged tickets / lazy-storage
  ids (`script_big_map.ml:52`-`76`). See
  [§A.13](#a13-big_map-mem--get--update--get_and_update-lazy).

**Gas** (milligas; `log2 x = 1 + numbits x`, `>>` = floor division by a power of
two.)

- **map**: with `s1` = byte size of the probed key, `s2` = map cardinality,
  `w3 = log2(s2 + 1) × s1`; cost is `(w3 >> 5) + (w3 >> 6) + 45`
  (`cost_N_IMap_get`).
- **big_map**: the same `cost_N_IMap_get` formula with the key size fixed to the
  **script-expr hash length, 32 bytes** (`s1 = 32`) and `s2` = distinct keys
  touched, charged at dispatch, **plus** the in-context on-chain
  read + deserialization cost.

See [§5](./05-gas-model.md).

---

### A.8 `GET n` (comb access)

**Syntax** `GET n`, where `n` is a non-negative integer literal in `[0, 2047]`
(11-bit, `parse_uint11`, `script_ir_translator.ml:1455`, `:3122`). Out of range
⇒ `Invalid_syntactic_constant` ([`./06-errors.md`](./06-errors.md)).

**Typing** Given a right-comb `pair`-nest on top of the stack, `GET n` selects a
sub-component. The selected type is computed by `make_comb_get_proof_argument`
(`script_ir_translator.ml:1231`-`1243`):

```
GET n :: comb : S  ⟶  (component n of comb) : S
```

**Semantics — exact index recurrence.** Treat the comb as the right-nested pair
`(c₁, (c₂, (c₃, … cₖ)))`. `GET n` returns the value selected by the function
`get(n, v)` (`script_interpreter.ml:1580`-`1591`, witnesses built at
`:1234`-`1243`):

```
get(0, v)            = v                      -- the whole comb
get(1, (a, _))       = a                      -- the first (left/car) element
get(n, (_, b))       = get(n - 2, b)          -- for n ≥ 2; recurse into the right (cdr) comb
```

Equivalently: **even** indices descend the right (cdr) spine, **odd** indices
take the car of the current node. Concretely, for the comb `(c₁,(c₂,(c₃,c₄)))`:
`GET 0` = whole pair, `GET 1` = `c₁`, `GET 2` = `(c₂,(c₃,c₄))`, `GET 3` = `c₂`,
`GET 4` = `(c₃,c₄)`, `GET 5` = `c₃`, `GET 6` = `c₄`. The recurrence requires the
right component to be a `pair` whenever `n ≥ 2`; otherwise typechecking fails.

**Errors** `n` not a pair-addressable index for the given comb ⇒
`Bad_stack (loc, GET, 1, …)` (`script_ir_translator.ml:3125`-`3127`,
[`./06-errors.md`](./06-errors.md)).

**Gas** `(n >> 1) + (n >> 4) + 20` **milligas**, where `n` is the literal index
and `>>` is floor division by a power of two (`cost_N_IComb_get`; see
[§5](./05-gas-model.md)).

---

### A.9 `UPDATE` over `set` / `map` / `big_map`

**Syntax** `UPDATE`

**Typing** (`script_ir_translator.ml:3357`, `:3463`, `:3515`)

```
UPDATE :: a : bool     : set a       : S  ⟶  set a       : S
UPDATE :: k : option v : map k v     : S  ⟶  map k v     : S
UPDATE :: k : option v : big_map k v : S  ⟶  big_map k v : S
```

**Semantics**
- **set**: the `bool` is the *desired presence*. `true` inserts the element,
  `false` removes it (`Script_set.update`, `script_interpreter.ml:780`-`782`,
  `script_set.ml:56`-`72`). The `size` is adjusted only if presence actually
  changed.
- **map**: `Script_map.update key (Some v) m` binds (overwriting any previous
  binding); `update key None m` removes the key
  (`script_interpreter.ml:803`-`806`, `script_map.ml:76`-`97`). Size adjusts only
  if the key's presence changed.
- **big_map**: lazy write — records `(key, value_option)` in the overlay keyed by
  the key's script-expr hash; `Some v` writes/overwrites, `None` writes a
  tombstone (deletion). No on-chain read is performed by `UPDATE`
  (`script_big_map.ml:78`-`94`); see
  [§A.13](#a13-big_map-mem--get--update--get_and_update-lazy).

**Errors** Type mismatch ⇒ typechecking error. The stale-stack arm
`Prim (loc, (I_UPDATE|…), [], _)` produces `Bad_stack (loc, UPDATE, …)`
(`script_ir_translator.ml:4760`, [`./06-errors.md`](./06-errors.md)).

**Gas** (milligas; `log2 x = 1 + numbits x`, `>>` = floor division by a power of
two.)

- **set**: `s1` = element byte size, `s2` = set cardinality,
  `w3 = log2(s2 + 1) × s1`; cost `(w3 >> 3) + (w3 >> 6) + 50`
  (`cost_N_ISet_update`).
- **map**: `s1` = key byte size, `s2` = map cardinality,
  `w3 = log2(s2 + 1) × s1`; cost `(w3 >> 4) + (w3 >> 5) + 55`
  (`cost_N_IMap_update`).
- **big_map**: the `cost_N_IMap_update` formula with the key size fixed to **32
  bytes** (`s1 = 32`, the script-expr hash length) and `s2` = distinct keys
  touched, charged at dispatch, **plus** the in-context key-hashing cost.

See [§5](./05-gas-model.md).

---

### A.10 `UPDATE n` (comb replacement)

**Syntax** `UPDATE n`, `n` an integer literal in `[0, 2047]` (`parse_uint11`,
`script_ir_translator.ml:3135`).

**Typing** Replaces the `n`-th comb component (by the same index scheme as
`GET n`) by a value of any type, producing a comb of the updated type
(`make_comb_set_proof_argument`, `script_ir_translator.ml:1245`-`1269`):

```
UPDATE n :: value : comb : S  ⟶  comb' : S
```

`comb'` is `comb` with the component addressed by `n` replaced by `value`'s type.

**Semantics — exact index recurrence.** With `value` the new value and
`comb` the right-nested pair, the result is `set(n, value, comb)`
(`script_interpreter.ml:1592`-`1606`, witnesses built at `:1245`-`1266`):

```
set(0, value, _)         = value                       -- replace the whole comb
set(1, value, (_, tl))   = (value, tl)                 -- replace the car
set(n, value, (hd, tl))  = (hd, set(n - 2, value, tl)) -- for n ≥ 2; recurse into the cdr comb
```

This is the exact inverse addressing of `GET n`: `GET n` after `UPDATE n value`
returns `value`. Same parity rule: even `n` descends the right spine, odd `n`
replaces the car of the current node; `n ≥ 2` requires the right component to be
a `pair`.

**Errors** `n` not addressable for the comb ⇒ `Bad_stack (loc, UPDATE, 2, …)`
(`script_ir_translator.ml:1267`-`1269`, [`./06-errors.md`](./06-errors.md)).

**Gas** `(n >> 2) + (n >> 5) + n + 30` **milligas**, where `n` is the literal
index and `>>` is floor division by a power of two (`cost_N_IComb_set`; see
[§5](./05-gas-model.md)).

---

### A.11 `GET_AND_UPDATE` over `map`

**Syntax** `GET_AND_UPDATE`

**Typing** (`script_ir_translator.ml:3473`)

```
GET_AND_UPDATE :: k : option v : map k v : S  ⟶  option v : map k v : S
```

**Semantics** Atomically returns the **old** binding and applies the update. The
top result is the *previous* value (`Script_map.get key m`, `None` if absent);
below it is the map updated by `Script_map.update key option m` (`Some` binds,
`None` removes) (`script_interpreter.ml:808`-`813`). The old value is read from
the *pre-update* map.

**Gas** With `s1` = key byte size, `s2` = map cardinality,
`w3 = log2(s2 + 1) × s1`; cost `(w3 >> 3) + (w3 >> 6) + 75` **milligas**
(`cost_N_IMap_get_and_update`; `log2 x = 1 + numbits x`, `>>` = floor division by
a power of two; see [§5](./05-gas-model.md)).

---

### A.12 `GET_AND_UPDATE` over `big_map`

**Syntax** `GET_AND_UPDATE`

**Typing** (`script_ir_translator.ml:3528`)

```
GET_AND_UPDATE :: k : option v : big_map k v : S  ⟶  option v : big_map k v : S
```

**Semantics** Lazy read **and** lazy write. The new map records the
`(key, option)` in the overlay; the returned `option v` is the **old** value read
from the *pre-update* map (overlay first, then on-chain with deserialization)
(`Script_big_map.get_and_update`, `script_big_map.ml:96`-`101`;
`script_interpreter.ml:845`-`852`).

**Gas** The `cost_N_IMap_get_and_update` formula with the key size fixed to **32
bytes** (`s1 = 32`, the script-expr hash length) and `s2` = distinct keys touched
in the overlay: `w3 = log2(s2 + 1) × 32`, cost `(w3 >> 3) + (w3 >> 6) + 75`
**milligas**, charged at dispatch, **plus** the in-context on-chain read + hash
cost (`log2 x = 1 + numbits x`, `>>` = floor division by a power of two; see
[§5](./05-gas-model.md)).

---

### A.13 `big_map` MEM / GET / UPDATE / GET_AND_UPDATE — lazy semantics

A `big_map` value carries: an optional **storage identifier** (present for a map
backed by on-chain storage, absent for a not-yet-persisted map); its key and
value types; and an in-memory **overlay** of pending changes, keyed by the
**script-expr hash** of each touched key, together with a count of distinct keys
touched (`script_big_map.ml`).

Observable read/write rules:

1. **Key hashing.** Every key-addressed operation first computes
   `hash_comparable_data ctxt key_type key` — the Blake2b script-expr hash of the
   `Optimized_legacy`-packed key (`script_big_map.ml:43`, `:75`, `:92`, `:98`;
   `script_ir_translator.ml:177`-`180`). Two keys collide iff their packed forms
   are byte-identical.
2. **Overlay precedence.** Lookups consult the overlay first; an overlay entry of
   `Some _` means "present (with this value)", an entry of `None` is a
   **tombstone** meaning "deleted" and shadows any on-chain value
   (`script_big_map.ml:44`-`50`, `:54`-`56`).
3. **On-chain fallback.** If the key is absent from the overlay and the map has a
   storage identifier, the protocol performs an on-chain read. For
   `GET`/`GET_AND_UPDATE`, an on-chain value is **re-parsed** at
   `value_type` (`legacy:true`, forged tickets and lazy ids allowed)
   (`script_big_map.ml:57`-`71`).
4. **Writes are deferred.** `UPDATE`/`GET_AND_UPDATE` only mutate the overlay;
   they never touch on-chain storage during execution. The accumulated overlay is
   flushed to a **lazy-storage diff** at the end of execution (copy-on-write),
   described in [`./08-protocol-features.md`](./08-protocol-features.md). The
   overlay `size` counts only *distinct keys touched*, used for gas, not the true
   map cardinality.

These rules are what a reimplementation must reproduce to be observationally
equal, including the deserialization-with-`legacy:true` of on-chain values.

---

## B. Crypto / hashing

### B.1 `HASH_KEY`

**Syntax** `HASH_KEY`

**Typing**

```
HASH_KEY :: key : S  ⟶  key_hash : S
```

(`script_ir_translator.ml:4500`-`4504`)

**Semantics** `Signature.Public_key.hash key` (`script_interpreter.ml:1349`-
`1351`). The result is the public-key hash for the same signature scheme as the
input key (Ed25519 ⇒ `tz1`, Secp256k1 ⇒ `tz2`, P256 ⇒ `tz3`, BLS ⇒ `tz4`); the
underlying digest is **Blake2b-160 (20 bytes)** of the key's binary form.

**Gas** Constant **605 milligas** (`cost_N_IHash_key`; see [§5](./05-gas-model.md)).

---

### B.2 `CHECK_SIGNATURE`

**Syntax** `CHECK_SIGNATURE`

**Typing**

```
CHECK_SIGNATURE :: key : signature : bytes : S  ⟶  bool : S
```

(`script_ir_translator.ml:4505`-`4510`)

**Semantics** `Script_signature.check key signature message`
(`script_interpreter.ml:1345`-`1347`), which calls `Signature.check` with **no
watermark**. Returns `true` iff the signature is a valid signature of `message`
(the `bytes` operand, used verbatim — *no* watermark/prefix is prepended) under
`key`. The accepted schemes are determined by the key's scheme and a matching or
"Unknown"-tagged signature (env-V17 `Tezos_crypto.Signature.V3`,
`signature_v3.ml:861`-`899`):

| Key scheme | Signature accepted | Verification |
|------------|--------------------|--------------|
| **Ed25519** (`tz1`/`edpk…`) | `Ed25519 sig` or `Unknown` bytes parseable as Ed25519 | `Ed25519.check` |
| **Secp256k1** (`tz2`/`sppk…`) | `Secp256k1 sig` or parseable `Unknown` | `Secp256k1.check` |
| **P256** (`tz3`/`p2pk…`) | `P256 sig` or parseable `Unknown` | `P256.check` |
| **BLS** (`tz4`/`BLpk…`) | `Bls sig` or parseable `Unknown` | `Bls.check` (BLS12-381 min-pk) |

Mismatched (typed) scheme combinations return `false` rather than raising. An
`Unknown`-tagged signature whose bytes do not parse for the key's scheme yields
`false` (`signature_v3.ml:864`-`879`).

**Fifth scheme (`Mldsa44`).** In environment V17 `Signature.V3` defines a fifth
scheme `Mldsa44` (ML-DSA-44, a post-quantum signature) alongside
`Ed25519`/`Secp256k1`/`P256`/`Bls`: it appears in `public_key_hash`
(`lib_protocol_environment/sigs/v17/signature.mli:32`), `public_key` (`:39`),
`signature` (`:52`), and has its own `Mldsa44_prefix` (`:55`). A Michelson
`key`/`signature` value may therefore carry an `Mldsa44` key/signature, and
`CHECK_SIGNATURE` dispatches to its verifier (with a dedicated gas branch,
`michelson_v1_gas.ml`). A scheme mismatch between key and signature still returns
`false` rather than raising.

**Errors** None at runtime (always returns a bool); a malformed signature simply
gives `false`.

**Gas** Scheme-dependent, linear in `s` = the byte length of the `message`
operand (`>>` = floor division by a power of two; all values in milligas):

| Key scheme | Cost (milligas) |
|------------|-----------------|
| **Ed25519** | `(s >> 3) + s + 65800` |
| **Secp256k1** | `(s >> 3) + s + 51600` |
| **P256** | `(s >> 3) + s + 341000` |
| **BLS** | `(s × 3) + 1570000` |
| **Mldsa44** | `(s >> 3) + s + 65800` |

(`cost_N_ICheck_signature_<algo>`, selected by the key's algorithm; see
[§5](./05-gas-model.md).)

---

### B.3 Hashing: `BLAKE2B`, `SHA256`, `SHA512`, `KECCAK`, `SHA3`

**Syntax** `BLAKE2B` | `SHA256` | `SHA512` | `KECCAK` | `SHA3`

**Typing** (each: `script_ir_translator.ml:4511`-`4530`)

```
BLAKE2B :: bytes : S  ⟶  bytes : S
SHA256  :: bytes : S  ⟶  bytes : S
SHA512  :: bytes : S  ⟶  bytes : S
KECCAK  :: bytes : S  ⟶  bytes : S
SHA3    :: bytes : S  ⟶  bytes : S
```

**Semantics** Apply the named digest to the input bytes
(`script_interpreter.ml:1353`-`1364`, `:1490`-`1497`; backends bound at
`environment_V17.ml:286`-`299`):

| Instruction | Function | Algorithm | Output length |
|-------------|----------|-----------|---------------|
| `BLAKE2B` | `Raw_hashes.blake2b` | BLAKE2b (default 256-bit personalization) | **32 bytes** |
| `SHA256`  | `Raw_hashes.sha256`  | SHA-256 (HACL\*) | **32 bytes** |
| `SHA512`  | `Raw_hashes.sha512`  | SHA-512 (HACL\*) | **64 bytes** |
| `KECCAK`  | `Raw_hashes.keccak256` | Keccak-256 (pre-NIST padding) | **32 bytes** |
| `SHA3`    | `Raw_hashes.sha3_256` | SHA3-256 (NIST, FIPS 202) | **32 bytes** |

Note `KECCAK` and `SHA3` differ only in the padding byte (Keccak's original
`0x01` vs SHA3's `0x06`); they produce different outputs.

**Gas** Each is a function of `s` = the byte length of the input (`>>` = floor
division by a power of two; all values in milligas):

| Instruction | Cost (milligas) |
|-------------|-----------------|
| `BLAKE2B` | `(s >> 3) + s + 430` |
| `SHA256`  | `(s >> 1) + (s >> 2) + (s × 4) + 600` |
| `SHA512`  | `(s × 3) + 680` |
| `KECCAK`  | `(s >> 2) + (s × 8) + 1350` |
| `SHA3`    | `(s >> 2) + (s × 8) + 1350` |

(`cost_N_I{Blake2b,Sha256,Sha512,Keccak,Sha3}`; see [§5](./05-gas-model.md).)

---

### B.4 `PAIRING_CHECK`

**Syntax** `PAIRING_CHECK`

**Typing**

```
PAIRING_CHECK :: list (pair bls12_381_g1 bls12_381_g2) : S  ⟶  bool : S
```

(`script_ir_translator.ml:4602`-`4608`)

**Semantics** Let the input be the list of pairs `[(a₁,b₁); …; (aₙ,bₙ)]` with
`aᵢ ∈ G1`, `bᵢ ∈ G2`. Returns `true` iff the **product of the pairings equals the
target-group identity**:

```
∏ᵢ e(aᵢ, bᵢ) = 1_{GT}
```

(`Script_bls.pairing_check`, `script_typed_ir.ml:186`-`188`, delegating to
`Bls.Primitive.pairing_check`; interpreter `script_interpreter.ml:1548`-`1550`).
The **empty list** trivially gives `true` (empty product = identity). Inputs are
already-decoded curve points (decoding/subgroup checks happen when the
`bls12_381_g1`/`g2` values were parsed, not here).

**Gas** `(n × 344064) + 450000` **milligas**, where `n` is the length of the
input list of pairs (`cost_N_IPairing_check_bls12_381`; see
[§5](./05-gas-model.md)).

---

### B.5 `OPEN_CHEST`

**Syntax** `OPEN_CHEST`

**Typing**

```
OPEN_CHEST :: chest_key : chest : nat : S  ⟶  option bytes : S
```

(`script_ir_translator.ml:4670`-`4673`; result type `option_bytes_t`)

**Semantics** A *timelock chest* is a ciphertext that can be opened either after
performing `time` sequential squarings or with a fast proof (the `chest_key`).
`OPEN_CHEST` verifies the supplied key against the chest for the given `time` and
returns:

- If the `time` operand does **not** fit in a signed 63-bit integer (i.e. it
  exceeds `2⁶² − 1`), the result is **`None`**: no proof can be correct for such
  a time (`script_interpreter.ml:1693`-`1696`).
- Otherwise the supplied key/proof is verified against the chest for that
  `time`, with two possible outcomes:
  - a **correct** opening ⇒ pushes **`Some payload`** — the original plaintext
    bytes that were locked in the chest;
  - a **bogus** opening ⇒ pushes **`None`** — the `chest_key` provided a *false*
    unlocked value / proof; the **provider of the chest key is at fault**.

So the result is `option bytes`: `Some bytes` means the chest opened correctly to
`bytes`; `None` means the opening was bogus (bad key/proof) **or** the `time`
operand was out of range. The instruction never raises on a bad key; it returns
`None`. See timelock in [`./08-protocol-features.md`](./08-protocol-features.md).

**Gas** With `s1 = ⌊log₂(time + 1)⌋` (the bit-length of `time`, computed with the
ordinary integer floor-log₂, *not* the gas-model `log2`) and `s2` = the chest
plaintext size in bytes, the cost is
`(max(s1 − 1, 0) × 22528) + (s2 >> 2) + (s2 × 3) + 919000` **milligas** (the
`s1 − 1` term is a saturating subtraction that clamps at 0; `>>` = floor division
by a power of two; `cost_N_IOpen_chest`; see [§5](./05-gas-model.md)).

---

## C. Serialization

### C.1 `PACK`

**Syntax** `PACK`

**Typing**

```
PACK :: a : S  ⟶  bytes : S
```

`a` must be a **packable** type, checked by `check_packable ~allow_contract:true`
(`script_ir_translator.ml:4233`-`4243`). Packing of `contract` types is allowed
(for hashing/signature checks); `operation`, `big_map`/lazy storage, `ticket`
and `sapling_state` are **not** packable. The exact packability predicate is in
[`./03-type-system.md`](./03-type-system.md).

**Semantics** Serializes the value: it is unparsed in **`Optimized_legacy`**
mode, binary-encoded with `Script.expr_encoding`, and prefixed with the single
byte **`0x05`** (`pack_data` / `pack_data_with_mode` →`pack_node`,
`script_ir_translator.ml:5602`-`5613`, `:157`-`163`). The output is
`0x05 ‖ <binary Micheline of the unparsed value>`. The exact byte layout of the
Micheline payload is specified in [`./02-data-model.md`](./02-data-model.md).

**Errors** Packing a non-packable type is a typechecking error
(`Unpackable_type`; [`./06-errors.md`](./06-errors.md)). Runtime gas exhaustion
is possible (serialization cost charged in-context).

**Gas** The dispatch cost of `PACK` is **0 milligas** (free). The real cost —
unparsing the value to Micheline plus binary serialization — is charged inside
the context as the value is serialized; it is the sum of the per-node
data-unparsing costs (the `cost_UNPARSING_DATA` = 65-milligas per-node cycle cost
plus the per-leaf encoding costs), and so depends on the size and shape of the
value. There is no single closed-form constant for `PACK`. See
[§5](./05-gas-model.md) (data-unparsing costs).

---

### C.2 `UNPACK ty`

**Syntax** `UNPACK ty`

**Typing**

```
UNPACK ty :: bytes : S  ⟶  option ty : S
```

`ty` must be a packable type (`parse_packable_ty`,
`script_ir_translator.ml:4244`-`4252`).

**Semantics** (`unpack`, `script_interpreter_defs.ml:771`-`802`;
`script_interpreter.ml:1206`-`1212`). The result is `Some v` only if **all** of
the following hold, otherwise `None`:

1. The input has length ≥ 1 **and** its first byte is exactly **`0x05`**
   (`script_interpreter_defs.ml:778`-`781`). Otherwise ⇒ `None`.
2. The remaining bytes (after stripping the `0x05`) decode as a binary Micheline
   expression via `Data_encoding.Binary.of_string_opt Script.expr_encoding`. A
   decode failure ⇒ `None` (`:783`-`786`).
3. The decoded expression **parses and typechecks** at type `ty`, with
   `legacy:false`, `allow_forged_tickets:false`,
   `allow_forged_lazy_storage_id:false` (`parse_data`, `:787`-`796`). Any parse /
   type error ⇒ `None` (the error is **swallowed**, not propagated: `Error
   _ignored`, `:799`-`801`).

In short, `UNPACK` **never fails the script**: malformed prefix, malformed binary,
or ill-typed/forged content all yield `None`. Because `allow_forged_*` is
`false`, an `UNPACK` of bytes that would parse to a value containing a *forged*
ticket or a forged lazy-storage id yields `None`.

The `0x05` framing and Micheline binary format are specified in
[`./02-data-model.md`](./02-data-model.md); the swallowed error categories are in
[`./06-errors.md`](./06-errors.md).

**Gas** (all values in milligas; `>>` = floor division by a power of two.)

- An up-front deserialization-size cost of `260 + (b >> 1)` is charged, where `b`
  is the byte length of the input (`cost_N_IUnpack`).
- On a **successful** parse, the per-value parsing/type-checking cost is charged
  in addition by the data parser (the same data-parsing costs used elsewhere;
  see [§5](./05-gas-model.md)).
- On a **decode or parse failure** (yielding `None`), an additional
  `unpack_failed` cost is charged: with `b` the byte length and
  `d = numbits(b)`, this is
  `b × alloc_mbytes_cost(1) + b × (d × (alloc_cost(3) + step_cost(1)))`,
  where `alloc_cost(n) = 2000 × (n + 1)`, `alloc_mbytes_cost(n) = alloc_cost(12)
  + alloc_cost(⌈n / 8⌉)`, and `step_cost(1) = 1000` (see [§5 §A.5](./05-gas-model.md)).

See [§5](./05-gas-model.md).

**Notes** `UNPACK` is the inverse of `PACK` for well-formed, non-forged values of
a packable type: `PACK` of `v : ty` followed by `UNPACK ty` yields `Some v`
provided `ty` admits no forged content.

---

## D. Cross-reference summary

| Instruction(s) | Type system | Gas | Errors | Features |
|----------------|-------------|-----|--------|----------|
| `CONS`,`NIL`,`EMPTY_*` | [§3](./03-type-system.md) | [§5](./05-gas-model.md) | [§6](./06-errors.md) | — |
| `MEM`/`GET`/`UPDATE`/`GET_AND_UPDATE` (big_map) | [§3](./03-type-system.md) | [§5](./05-gas-model.md) | [§6](./06-errors.md) | [big maps §8](./08-protocol-features.md) |
| `GET n`/`UPDATE n` | comb pairs, [§3](./03-type-system.md) | [§5](./05-gas-model.md) | [§6](./06-errors.md) | — |
| `HASH_KEY`/`CHECK_SIGNATURE` | [§3](./03-type-system.md) | [§5](./05-gas-model.md) | — | — |
| `BLAKE2B`/`SHA256`/`SHA512`/`KECCAK`/`SHA3` | — | [§5](./05-gas-model.md) | — | — |
| `PAIRING_CHECK` | BLS12-381 types | [§5](./05-gas-model.md) | — | — |
| `OPEN_CHEST` | `chest`/`chest_key` | [§5](./05-gas-model.md) | — | timelock [§8](./08-protocol-features.md) |
| `PACK`/`UNPACK` | packable types [§3](./03-type-system.md) | [§5](./05-gas-model.md) | [§6](./06-errors.md) | byte format [§2](./02-data-model.md) |
