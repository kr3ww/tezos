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

All instruction costs are charged **before** the step executes, from the cost
dispatcher `cost_of_instr` (`script_interpreter_defs.ml:90`-onwards), unless the
instruction additionally consumes gas from inside the context (noted where
relevant). Cost-entry names below refer to the
`Michelson_v1_gas.Cost_of.Interpreter` module (`michelson_v1_gas.ml`).

---

## A. Collections

### Ordering model (sets and maps)

`set` and `map` are immutable, ordered, **boxed** structures built on OCaml's
`Set.Make`/`Map.Make`. The ordering used for every set/map operation
(membership, insertion, removal, lookup, and iteration order) is the **total
order on the comparable key type** given by
`Script_comparable.compare_comparable` (`script_set.ml:42`, `script_map.ml:57`).
This is the same order documented for `COMPARE` in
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

**Semantics** Prepends the element to the front of the list:
`Script_list.cons accu tl` (`script_interpreter.ml:734`-`736`). The list `length`
field is incremented by 1. No re-ordering occurs (lists are sequences, not sets).

**Errors** Element/list type mismatch is a typechecking error
(`Bad_stack_item` / type-equality failure; [`./06-errors.md`](./06-errors.md)).

**Gas** `cons_list` (`cost_N_ICons_list`, constant) — `michelson_v1_gas.ml:80`.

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

**Gas** `nil` (`cost_N_INil`, constant) — `michelson_v1_gas.ml:82`.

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

**Gas** `empty_set` (`cost_N_IEmpty_set`, constant) — `michelson_v1_gas.ml:94`.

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

**Gas** `empty_map` (`cost_N_IEmpty_map`, constant) — `michelson_v1_gas.ml:102`.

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

**Semantics** Pushes a fresh empty big map with `id = None` and an empty overlay
(`Script_big_map.empty`, `script_big_map.ml:32`-`39`). An `id = None` big map has
no on-chain backing; it is materialized (assigned a fresh id) only when it
becomes part of persisted storage (see
[`./08-protocol-features.md`](./08-protocol-features.md)).

**Gas** `cost_N_IEmpty_big_map` (constant). The accessor is
`Cost_of.Interpreter.empty_big_map = atomic_step_cost cost_N_IEmpty_big_map`
(`michelson_v1_gas.ml:416`); it is charged for `IEmpty_big_map`
(`script_interpreter_defs.ml:317`).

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

**Gas**
- set: `set_mem` = `N_ISet_mem` × `log₂(size)`-style cost over the element size
  (`michelson_v1_gas.ml:606`).
- map: `map_mem` (`michelson_v1_gas.ml:616`).
- big_map: `big_map_mem map.diff` charged at dispatch
  (`michelson_v1_gas.ml:121`), **plus** the on-chain read cost charged inside the
  context via `use_gas_counter_in_context` (`script_interpreter.ml:824`-`826`).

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

**Gas** `map_get` (`michelson_v1_gas.ml:621`) for map; `big_map_get` at dispatch
(`michelson_v1_gas.ml:124`) plus the in-context read+deserialization cost
(`script_interpreter.ml:832`-`834`).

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

**Gas** `comb_get n` (`cost_N_IComb_get n`) — `michelson_v1_gas.ml:394`.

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

**Gas** `set_update` (`michelson_v1_gas.ml:611`), `map_update`
(`michelson_v1_gas.ml:623`); big_map: `big_map_update map.diff` at dispatch
(`michelson_v1_gas.ml:127`) plus the in-context hashing cost
(`script_interpreter.ml:840`-`842`).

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

**Gas** `comb_set n` (`cost_N_IComb_set n`) — `michelson_v1_gas.ml:396`.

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

**Gas** `map_get_and_update` (= `map_get` + `map_update`,
`michelson_v1_gas.ml:628`).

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

**Gas** `big_map_get_and_update map.diff` at dispatch (`michelson_v1_gas.ml:130`)
plus the in-context read+hash cost (`script_interpreter.ml:848`-`850`).

---

### A.13 `big_map` MEM / GET / UPDATE / GET_AND_UPDATE — lazy semantics

A `big_map` value is `Big_map {id; diff; key_type; value_type}`
(`script_big_map.ml`, type in `script_typed_ir.ml`). `id` is `Some` for a map
backed by on-chain storage, `None` for a not-yet-persisted map. `diff` is an
in-memory **overlay** `{map; size}` where `map` is a `Big_map_overlay` keyed by
the **script-expr hash** of the key.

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
3. **On-chain fallback.** If the key is absent from the overlay and `id = Some
   id`, the protocol performs an on-chain read (`Alpha_context.Big_map.mem` /
   `get_opt`). For `GET`/`GET_AND_UPDATE`, an on-chain value is **re-parsed** at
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

**Gas** `hash_key` (`cost_N_IHash_key`, constant) — `michelson_v1_gas.ml:477`.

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

**Gas** `check_signature pkey b` — scheme-dependent linear-in-`|message|` cost:
`cost_N_ICheck_signature_{ed25519,secp256k1,p256,bls,mldsa44}` selected by the
key's algorithm (`michelson_v1_gas.ml:326`-`335`).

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

**Gas** `blake2b`, `sha256`, `sha512`, `keccak`, `sha3` — each linear in input
length (`cost_N_I{Blake2b,Sha256,Sha512,Keccak,Sha3}(len)`,
`michelson_v1_gas.ml:337`-`357`).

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

**Gas** `pairing_check_bls12_381 l` — affine in the list length
(`michelson_v1_gas.ml:387`).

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

- The `nat` operand is converted to an OCaml `int` via `Script_int.to_int`. If it
  **does not fit in an `int`** (or is otherwise not representable), the result is
  `None` — no proof can be correct for a non-integer time
  (`script_interpreter.ml:1693`-`1696`).
- Otherwise it calls `Script_timelock.open_chest chest chest_key ~time`
  (`script_typed_ir.ml:212`-`213`), which returns an `opening_result`
  (`sigs/v17/timelock.mli:43`-`47`):
  - `Correct payload` ⇒ pushes **`Some payload`** — the original plaintext bytes
    that were locked in the chest (a correct opening).
  - `Bogus_opening` ⇒ pushes **`None`** — the `chest_key` provided a *false*
    unlocked value / proof; the **provider of the chest key is at fault**.

So the result is `option bytes`: `Some bytes` means the chest opened correctly to
`bytes`; `None` means the opening was bogus (bad key/proof) **or** the time
operand was not a representable integer. The instruction never raises on a bad
key; it returns `None`. See timelock in
[`./08-protocol-features.md`](./08-protocol-features.md) if present.

**Gas** `open_chest ~chest ~time` (`michelson_v1_gas.ml:485`), depending on chest
plaintext size and `time`.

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

**Gas** At dispatch `PACK` is `Gas.free` (`script_interpreter_defs.ml:349`); the
real cost (unparsing + binary serialization) is charged inside the context via
`use_gas_counter_in_context` around `pack_data`
(`script_interpreter.ml:1199`-`1205`). See [`./05-gas-model.md`](./05-gas-model.md).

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

**Gas** A deserialization-size cost is charged up front
(`Script.deserialization_cost_estimated_from_bytes`,
`script_interpreter_defs.ml:773`-`777`), plus, on a decode/parse failure, an
`unpack_failed` cost (`:785`, `:800`). The successful-parse cost is charged by
`parse_data` itself. The dispatch cost (`script_interpreter_defs.ml:350`) wraps
this in `use_gas_counter_in_context`. See [`./05-gas-model.md`](./05-gas-model.md).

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
