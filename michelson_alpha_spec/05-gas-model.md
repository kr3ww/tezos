# Gas Model

*Pinned to commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`, protocol `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version 17. Part of the [Michelson `alpha` specification](./README.md). All `path:line` citations are relative to `src/proto_alpha/lib_protocol`.*

This document specifies, exactly, how Octez computes the gas consumed while
type-checking, parsing/unparsing, and executing Michelson. The goal (decision
Q4) is **exact reproducibility**: every constant and formula consumed during
contract execution and type/value parsing is reproduced verbatim so that gas
can be recomputed from this document alone.

Related documents:
[stack/control instructions](./04a-instructions-stack-control.md) ·
[arithmetic/logic instructions](./04b-instructions-arithmetic-logic.md) ·
[collections/crypto instructions](./04c-instructions-collections-crypto.md) ·
[blockchain/ticket instructions](./04d-instructions-blockchain-tickets.md) ·
[errors](./06-errors.md) · [limits](./07-limits.md).

---

## A. The accounting model

### A.1 Milligas, the unit of account

Gas is accounted in **milligas**, where `1 gas = 1000 milligas`. Every cost in
this document, and the running gas counter, are **non-negative integers
expressed in milligas**. A cost of `35` means 35 milligas = 0.035 gas.

The reason for the finer unit is that some per-instruction costs are small
fractions of a gas; working in milligas lets all costs be exact integers. A gas
*limit*, by contrast, is always a whole number of gas (§A.4), i.e. a multiple of
1000 milligas.

### A.2 Cost arithmetic: exact integers, with specific rounding

A reimplementation must compute every cost using **integer arithmetic** and
reproduce exactly the rounding that the cost formulas in §C perform. The
operations that appear in those formulas are ordinary integer operations —
addition, multiplication, and the three rounding operations below — and all are
**observable**, because they change the exact milligas charged:

- **Floor integer division.** Several formulas divide by a power of two (written
  as a right shift: `x lsr 1` = ⌊x / 2⌋, `x lsr 7` = ⌊x / 128⌋, etc.) or by 8.
  Division always rounds **down** (all operands are non-negative).
- **`log2 x`.** Defined as `1 + numbits(x)`, where `numbits(x)` is the number of
  bits needed to write `x` in binary: `numbits(0) = 0`, and for `x ≥ 1`,
  `numbits(x) = ⌊log₂ x⌋ + 1`. Consequently **`log2(0) = 1`** and, for `x ≥ 1`,
  `log2(x) = ⌊log₂ x⌋ + 2`. This is an exact definition, not an approximation of
  the real logarithm; reproduce it verbatim.
- **`sqrt x`.** The integer square root ⌊√x⌋ (the largest integer `s` with
  `s² ≤ x`).

> **Saturation is not observable — a reimplementation may ignore it.** The
> reference implementation represents costs as *saturated* integers that clamp at
> `2⁶² − 1 = 4 611 686 018 427 387 903` milligas instead of overflowing. This
> clamp can never be reached within a real execution: the gas counter of an
> operation starts at most at its gas limit, whose mainnet default is
> `1 040 000` gas = `1 040 000 000` milligas (§A.4) — roughly 4.4 billion times
> smaller than the clamp. Any computation large enough to approach `2⁶² − 1`
> milligas would already have exhausted the gas limit and failed with an
> out-of-gas error (§A.3). A reimplementation may therefore use ordinary
> unbounded integers for all gas arithmetic and obtain identical observable
> results: the clamp only ever changes intermediate values that are already far
> past every limit, where the sole observable outcome — failure with
> out-of-gas — is unchanged. (The one place that *looks* like saturation but is
> a genuine, observable definition is `log2(0) = 1` above.)

### A.3 Consuming gas and running out

Execution carries a **remaining-gas counter**, initialised to the operation's
gas limit (in milligas; §A.4) and **decremented** by each cost as it is charged.
Gas is charged step by step: per type-checking step, per parsing/deserialization
step, and per instruction executed.

Whenever a cost would bring the remaining counter **below zero**, that step is
not performed: execution stops immediately and the call fails with the
out-of-gas error `Operation_quota_exceeded` (id `gas_exhausted.operation`; see
[errors](./06-errors.md)). The amount by which the limit would have been
exceeded is not observable — only the failure is.

Gas already consumed earlier in the same block also counts against a separate
block-wide limit; exceeding that limit fails with `Block_quota_exceeded` (§A.4).

**Milligas → gas rounding for limits/display.** A gas *limit* is a whole number
of gas. When a milligas amount must be expressed as whole gas — for instance to
compare consumed gas against a gas limit, or to display it — it is rounded **up**
to the next whole gas: `⌈m / 1000⌉`. (The complementary truncation down to whole
gas, `⌊m / 1000⌋ × 1000` milligas, is used in the few places a value is floored.)

### A.4 Operation and block gas limits

The hard limits are protocol parameters (defaults in
`lib_parameters/default_parameters.ml:322-323`; for the Michelson reader they
are the *operation* limit):

| Parameter | Mainnet default value | Source |
|-----------|----------------------:|--------|
| `hard_gas_limit_per_operation` | `1_040_000` gas | `default_parameters.ml:322` |
| `hard_gas_limit_per_block`     | `1_040_000` gas | `default_parameters.ml:323` |

(Both are whole-gas limits; in milligas the per-operation limit is
`1 040 000 × 1000 = 1 040 000 000`.)

Errors (see [errors](./06-errors.md) and [limits](./07-limits.md)):

| Error | Trigger | Source |
|-------|---------|--------|
| `Gas_limit_too_high` (`Permanent`, id `gas_limit_too_high`) | a declared `gas_limit` exceeds `hard_gas_limit_per_operation` or is `< 0` | `gas_limit_repr.ml:222-239` |
| `Operation_quota_exceeded` (`Temporary`, id `gas_exhausted.operation`) | execution consumed more than the operation's remaining gas | `raw_context.ml:455`, `:474-483`; raised from `local_gas_counter.ml:96` |
| `Block_quota_exceeded` (`Temporary`, id `gas_exhausted.block`) | sum over the block exceeds `hard_gas_limit_per_block` | `raw_context.ml:453`, `:484-493`, `:626` |

A declared operation gas limit is accepted only when it is **between `0` and
`hard_gas_limit_per_operation` inclusive**; otherwise the operation is rejected
with `Gas_limit_too_high` (`gas_limit_repr.ml:235-239`).

### A.5 Named cost weights and derived cost shapes

A small set of fixed **weights** (each a whole number of milligas) is the basis
for the storage and allocation costs used by the model
(`gas_limit_repr.ml:166-185`):

| Weight | Value (milligas) | Source |
|--------|-----------------:|--------|
| allocation | **2000** (2 gas) | `:166-167` |
| step | **1000** (1 gas) | `:169` |
| read_base | **100000** (100 gas) | `:172-173` |
| write_base | **160000** (160 gas) | `:176-177` |
| byte_read | **10000** (10 gas) | `:180-181` |
| byte_written | **15000** (15 gas) | `:184-185` |

From these weights the following cost shapes are derived. Each is a formula in
milligas (`gas_limit_repr.ml:193-220`):

| Cost shape | Formula (milligas) | Source |
|------------|--------------------|--------|
| `step_cost n` | `1000 · n` | `:200` |
| `alloc_cost n` | `2000 · (n + 1)` | `:193-194` |
| `alloc_bytes_cost n` | `alloc_cost ⌊(n + 7) / 8⌋` | `:196` |
| `alloc_mbytes_cost n` | `alloc_cost 12 + alloc_bytes_cost n` | `:219-220` |
| `read_bytes_cost n` | `100000 + 10000 · n` | `:209-210` |
| `write_bytes_cost n` | `160000 + 15000 · n` | `:212-213` |
| `free` | `0` | `:202` |

> Note. The per-instruction `cost_N_*` constants and formulas of §C are **already
> expressed in milligas** and are charged directly: a value of `35` means 35
> milligas = 0.035 gas. Only the cost shapes that include an explicit `step_cost`
> or `alloc_cost` factor (e.g. `manager_operation` below) carry the additional
> `×1000` allocation/step scaling.

Two further fixed costs are defined directly in terms of `step_cost`
(`michelson_v1_gas.ml:41-47`):
`manager_operation = step_cost 100` = **100000** milligas;
`transfer_operation = step_cost 2000` = **2000000** milligas.

### A.6 The contract cache

The gas a call charges depends on whether the called contract's script is in the
**contract cache**. The cache holds, per contract, the already-deserialized and
already-elaborated script; it lets the protocol skip re-doing that work on a
frequently-called contract (`script_cache.ml`).

**Observable gas effect.** When the script is **not** in the cache (a *miss*),
the call charges, before execution:

- the cost of reading the script from storage,
- the **deserialization** gas for the `code` and `storage` Micheline (a function
  of their byte length), and
- the **elaboration** gas for type-checking the parameter type, storage type and
  `code` body, and for elaborating the storage value.

When the script **is** in the cache (a *hit*), all of the above is **skipped**
together with its gas: only a small cache-lookup cost is charged, and execution
proceeds directly on the already-elaborated script. The two paths produce
**identical** results, storage, operations and errors; they differ **only** in
gas. Re-deserializing or re-elaborating a cached script in a reimplementation
would therefore overcharge gas relative to the reference.

**The hit/miss outcome is deterministic.** The cache is **not** a node-local,
best-effort optimisation: its domain — which contracts are cached, in what
recency order, and with what measured sizes — is part of the protocol context and
is persisted across blocks via a per-block *cache nonce* that contributes to the
context hash (`cache_repr.mli:82-94`). Consequently whether a given call hits or
misses, and therefore the exact gas it charges, is a deterministic function of
the chain history (the sequence of contracts loaded, and the evictions that
history forced). A reimplementation aiming for exact gas reproducibility must
model this cache, not just the per-call costs.

**Cache governance.** The cache is a **least-recently-used** structure bounded by
a total size limit. The bound is the protocol parameter `cache_script_size`,
whose mainnet default is `100_000_000` (units are the in-memory script-size
metric of §B, not serialized bytes); see [§7 limits](./07-limits.md). When
inserting a script would exceed the bound, the least-recently-used entries are
evicted until it fits. The size charged for a script — and used for eviction — is
the in-memory **script size** metric (a node-count measure) computed at the end
of a call, the same value mentioned among the call outputs in
[§1](./01-overview.md).

The per-step deserialization and elaboration cost formulas themselves are in §B
and §C below; this subsection only states **when** they are charged.

---

## B. Cost-function structure

The model is defined by a set of named cost functions, each either a constant or
a function of one or more integer "sizes". Two facts about this set are
observable and matter to a reimplementer:

- **Base (time) models are the ones consumed.** The cost functions in §C are
  derived from CPU/time benchmark fits, snapped to integer milligas using only
  the operations of §A.2 (`+`, `·`, floor-division/right-shift, `max`, `min`,
  subtraction, `log2`, `sqrt`). Each is preceded in the source by a comment
  giving the original real-valued fitted formula; the integer formulas
  reproduced here are the authoritative ones
  (`michelson_v1_gas_costs_generated.ml`).
- **Unused alloc/synthesized siblings exist but are NOT consumed.** For most
  instructions the generated source also defines an allocation-model sibling
  (`cost_N_I<X>_alloc`) and a synthesized sibling (`cost_N_I<X>_synthesized` =
  `max(time, alloc)`). **Neither is charged during execution** — only the base
  `cost_N_I*`/`cost_N_K*` functions are. A reimplementation must use the base
  variant only; the `_alloc`/`_synthesized` values are listed elsewhere only as
  benchmark artifacts (see the Appendix).

- **A few costs are overridden.** A handful of the base names are replaced by
  hand-written definitions (the resulting live formulas/numbers are given in
  §C.4). Where a name appears both as a generated base function and as a
  hand-written override, **the override is the live value**.

Each instruction or parsing step selects one of these cost functions and feeds
it the relevant **input sizes** (§B.1). The result is the milligas charged for
that step.

### B.1 Input-size metrics

The `size` argument of every cost formula is an observable, non-negative
integer. The metric used for each value domain is defined below
(`gas_input_size.ml`, `gas_comparable_input_size.ml`, and helpers in
`michelson_v1_gas.ml`):

| Value | Size (integer) | Source |
|-------|----------------|--------|
| int / nat | byte length `⌊(7 + numbits)/8⌋` (the `z_bytes` of the underlying integer) | `michelson_v1_gas.ml:35-39` |
| int / nat (comparable context) | `⌊numbits / 8⌋` | `gas_comparable_input_size.ml:71` |
| string / `script_string` | byte length | `:73-75` |
| bytes | byte length | `:77` |
| mutez | always `8` | `:79-81` |
| bool | always `1` | `:83` |
| key_hash | public-key-hash byte size | `:88-89` |
| public_key | the public key's byte size | `:91-92` |
| chain_id | chain-id byte size | `:94-95` |
| address | public-key-hash byte size + byte length of the entrypoint string | `:97-100` |
| timestamp | `⌊numbits / 8⌋` of the timestamp's integer value | `:102-103` |
| signature | the signature's byte size | `:85-86` |
| unit | `1` | `:69` |
| list | element count | `gas_input_size.ml:28` |
| set | element count | `:30-32` |
| map | element count | `:34-36` |
| comparable value | recursive sum of leaf sizes, +1 per Pair/Or/Option constructor | `gas_comparable_input_size.ml:105-138` |
| Micheline node | a triple `{traversal; int_bytes; string_bytes}`, accumulated by walking the tree (each node adds 1 to `traversal`, plus the int/string byte counts at leaves) | `gas_input_size.ml:41-67` |

For maps and sets, the per-element key size fed to `cost_N_IMap_*`/`cost_N_ISet_*`
is the size of the key/element (by the metrics above) and the collection size is
the number of entries (`michelson_v1_gas.ml:606-632`). For big-maps, the key
size is the constant script-expression-hash byte size and the collection size is
the number of entries in the overlay (`michelson_v1_gas.ml:114-131`).

---

## C. The full numeric cost tables

Notation: every value is **milligas** unless built with `step_cost`/`alloc_cost`.
`>>` denotes saturated `lsr` (right shift = integer floor-division by a power of
two). Formula columns transcribe the OCaml body verbatim from
`michelson_v1_gas_costs_generated.ml` (cited by line). `log2 x = 1 + numbits x`
(so `log2 0 = 1`). All arithmetic is saturated.

### C.0 How to read a per-instruction formula

For an instruction with size args `s1, s2`, the live cost is
`atomic_step_cost (cost_N_I<X> s1 s2)`. The OCaml first does
`let s = S.safe_int s` (clamp to `[0, saturated)`), then evaluates the body. For
example `cost_N_IAdd_int size1 size2 = (max size1 size2 >> 1) + 35`
(`:397-400`).

### C.1 Interpreter — constant-cost instructions (`cost_N_I*`, live)

Each entry is the exact constant returned (milligas).

| Cost function | Value | Line |
|---|---:|---:|
| `cost_N_IAdd_bls12_381_fr` | 30 | 361 |
| `cost_N_IAdd_bls12_381_g1` | 900 | 373 |
| `cost_N_IAdd_bls12_381_g2` | 2470 | 385 |
| `cost_N_IAdd_tez` | 20 | 487 |
| `cost_N_IAddress` | 10 | 529 |
| `cost_N_IAmount` | 10 | 541 |
| `cost_N_IAnd` | 10 | 553 |
| `cost_N_IBalance` | 10 | 667 |
| `cost_N_IBytes_size` | 10 | 859 |
| `cost_N_ICar` | 10 | 871 |
| `cost_N_ICdr` | 10 | 883 |
| `cost_N_IChainId` | 15 | 895 |
| `cost_N_ICons_list` | 10 | 1180 |
| `cost_N_ICons_none` | 10 | 1192 |
| `cost_N_ICons_pair` | 10 | 1204 |
| `cost_N_ICons_some` | 10 | 1216 |
| `cost_N_IDip` | 10 | 1298 |
| `cost_N_IDrop` | 10 | 1331 |
| `cost_N_IDup` | 10 | 1398 |
| `cost_N_IEdiv_tez` | 80 | 1539 |
| `cost_N_IEdiv_teznat` | 70 | 1551 |
| `cost_N_IEmpty_big_map` | 300 | 1571 |
| `cost_N_IEmpty_map` | 300 | 1583 |
| `cost_N_IEmpty_set` | 300 | 1595 |
| `cost_N_IEq` | 10 | 1607 |
| `cost_N_IExec` | 10 | 1619 |
| `cost_N_IFailwith` | 170 | 1631 |
| `cost_N_IGe` | 10 | 1643 |
| `cost_N_IGet_address_index` | 530 | 1655 |
| `cost_N_IGt` | 10 | 1667 |
| `cost_N_IHalt` | 15 | 1679 |
| `cost_N_IHash_key` | 605 | 1691 |
| `cost_N_IIf` | 10 | 1703 |
| `cost_N_IIf_cons` | 10 | 1711 |
| `cost_N_IIf_left` | 10 | 1723 |
| `cost_N_IIf_none` | 10 | 1735 |
| `cost_N_IImplicit_account` | 10 | 1751 |
| `cost_N_IIndex_address` | 3480 | 1763 |
| `cost_N_IInt_bls12_381_z_fr` | 115 | 1775 |
| `cost_N_IInt_nat` | 10 | 1811 |
| `cost_N_IIs_implicit_account` | 10 | 1823 |
| `cost_N_IIs_nat` | 10 | 1835 |
| `cost_N_ILambda` | 10 | 1917 |
| `cost_N_ILambda_lam` | 10 | 1921 |
| `cost_N_ILambda_lamrec` | 10 | 1933 |
| `cost_N_ILe` | 10 | 1945 |
| `cost_N_ILeft` | 10 | 1957 |
| `cost_N_ILevel` | 10 | 1969 |
| `cost_N_IList_iter` | 20 | 1981 |
| `cost_N_IList_map` | 20 | 1993 |
| `cost_N_IList_size` | 10 | 2005 |
| `cost_N_ILoop` | 10 | 2017 |
| `cost_N_ILoop_in` | 10 | 2021 |
| `cost_N_ILoop_left` | 10 | 2033 |
| `cost_N_ILoop_left_in` | 10 | 2037 |
| `cost_N_ILoop_left_out` | 10 | 2049 |
| `cost_N_ILoop_out` | 10 | 2061 |
| `cost_N_ILt` | 10 | 2171 |
| `cost_N_IMap_size` | 10 | 2299 |
| `cost_N_IMin_block_time` | 20 | 2343 |
| `cost_N_IMul_bls12_381_fr` | 45 | 2355 |
| `cost_N_IMul_bls12_381_g1` | 103000 | 2385 |
| `cost_N_IMul_bls12_381_g2` | 220000 | 2397 |
| `cost_N_IMul_nattez` | 50 | 2501 |
| `cost_N_IMul_teznat` | 50 | 2513 |
| `cost_N_INeg_bls12_381_fr` | 30 | 2561 |
| `cost_N_INeg_bls12_381_g1` | 50 | 2573 |
| `cost_N_INeg_bls12_381_g2` | 70 | 2585 |
| `cost_N_INeq` | 10 | 2607 |
| `cost_N_INil` | 10 | 2619 |
| `cost_N_INot` | 10 | 2631 |
| `cost_N_INow` | 10 | 2686 |
| `cost_N_IOpt_map` | 10 | 2741 |
| `cost_N_IOpt_map_none` | 10 | 2745 |
| `cost_N_IOpt_map_some` | 10 | 2757 |
| `cost_N_IOr` | 10 | 2769 |
| `cost_N_IPush` | 10 | 2856 |
| `cost_N_IRead_ticket` | 10 | 2868 |
| `cost_N_IRight` | 10 | 2880 |
| `cost_N_ISapling_empty_state` | 300 | 2892 |
| `cost_N_ISelf` | 10 | 2946 |
| `cost_N_ISelf_address` | 10 | 2950 |
| `cost_N_ISender` | 10 | 2970 |
| `cost_N_ISet_delegate` | 60 | 2982 |
| `cost_N_ISet_size` | 10 | 3039 |
| `cost_N_ISource` | 10 | 3184 |
| `cost_N_IString_size` | 15 | 3217 |
| `cost_N_ISub_tez` | 15 | 3259 |
| `cost_N_ISub_tez_legacy` | 20 | 3267 |
| `cost_N_ISwap` | 10 | 3313 |
| `cost_N_ITicket` | 10 | 3325 |
| `cost_N_ITotal_voting_power` | 450 | 3337 |
| `cost_N_IUnit` | 10 | 3380 |
| `cost_N_IUnpair` | 10 | 3400 |
| `cost_N_IView` | 1460 | 3412 |
| `cost_N_IVoting_power` | 640 | 3424 |
| `cost_N_IXor` | 15 | 3436 |

> The following base constants are **overridden** in `michelson_v1_gas_costs.ml`
> (§C.4) — the generated constant shown elsewhere is *not* the live value:
> `cost_N_IContract` (30), `cost_N_ICreate_contract` (60),
> `cost_N_ITransfer_tokens` (60), `cost_N_IEmit` (30). The generated file has no
> base `cost_N_IContract`/`cost_N_ICreate_contract`/`cost_N_ITransfer_tokens`/
> `cost_N_IEmit`/`cost_N_IApply`/`cost_N_IDropN`/`cost_N_IDupN` (only
> `_alloc`/`_synthesized`); the live ones are in `michelson_v1_gas_costs.ml`.

### C.2 Interpreter — size-dependent instructions (`cost_N_I*`, live)

`s`, `s1`, `s2` are the (already `safe_int`-clamped) size arguments. All ops
saturated.

| Cost function | Formula (milligas) | Line |
|---|---|---:|
| `cost_N_IAbs_int s` | `(s >> 1) + 20` | 339 |
| `cost_N_IAdd_int s1 s2` | `(max s1 s2 >> 1) + 35` | 397 |
| `cost_N_IAdd_nat s1 s2` | `(max s1 s2 >> 1) + 35` | 427 |
| `cost_N_IAdd_seconds_to_timestamp s1 s2` | `(max s1 s2 >> 1) + 35` | 457 |
| `cost_N_IAdd_timestamp_to_seconds s1 s2` | `(max s1 s2 >> 1) + 35` | 499 |
| `cost_N_IAnd_bytes s1 s2` | `(min s1 s2 >> 1) + 35` | 561 |
| `cost_N_IAnd_int_nat s1 s2` | `(min s1 s2 >> 1) + 35` | 587 |
| `cost_N_IAnd_nat s1 s2` | `(min s1 s2 >> 1) + 35` | 614 |
| `cost_N_IBig_map_get s1 s2` | `let w3 = log2 (s2+1) * s1 in w3 + (w3>>2) + (w3>>3) + 825` | 681 |
| `cost_N_IBig_map_get_and_update s1 s2` | `let w3 = log2 (s2+1) * s1 in w3 + (w3>>2) + (w3>>3) + 835` | 695 |
| `cost_N_IBig_map_mem s1 s2` | `let w3 = log2 (s2+1) * s1 in w3 + (w3>>2) + (w3>>3) + 825` | 741 |
| `cost_N_IBig_map_update s1 s2` | `let w3 = log2 (s2+1) * s1 in w3 + (w3>>2) + (w3>>3) + 820` | 766 |
| `cost_N_IBlake2b s` | `(s >> 3) + s + 430` | 799 |
| `cost_N_IBytes_int s` | `(s * 3) + 90` | 817 |
| `cost_N_IBytes_nat s` | `(s * 3) + 75` | 838 |
| `cost_N_ICheck_signature_bls s` | `(s * 3) + 1570000` | 907 |
| `cost_N_ICheck_signature_ed25519 s` | `(s >> 3) + s + 65800` | 925 |
| `cost_N_ICheck_signature_mldsa44 s` | `(s >> 3) + s + 65800` | 943 |
| `cost_N_ICheck_signature_p256 s` | `(s >> 3) + s + 341000` | 961 |
| `cost_N_ICheck_signature_secp256k1 s` | `(s >> 3) + s + 51600` | 979 |
| `cost_N_IComb s` | `let w1 = sub s 2 in (w1 * 3) + (w1 >> 2) + 40` | 997 |
| `cost_N_IComb_get s` | `(s >> 1) + (s >> 4) + 20` | 1010 |
| `cost_N_IComb_set s` | `(s >> 2) + (s >> 5) + s + 30` | 1028 |
| `cost_N_ICompare s1 s2` | `let w1 = sub (min s1 s2) 1 in (w1 >> 6) + (w1 >> 7) + 35` | 1064 |
| `cost_N_IConcat_bytes_pair s1 s2` | `((s1 + s2) >> 1) + 45` | 1095 |
| `cost_N_IConcat_string_pair s1 s2` | `((s1 + s2) >> 1) + 45` | 1141 |
| `cost_N_IDiff_timestamps s1 s2` | `(max s1 s2 >> 1) + 35` | 1244 |
| `cost_N_IDig s` | `(s>>1) + (s>>2) + (s*6) + 30` | 1274 |
| `cost_N_IDipN s` | `(s * 4) + 15` | 1302 |
| `cost_N_IDug s` | `(s>>1) + (s>>2) + (s*6) + 35` | 1374 |
| `cost_N_IEdiv_int s1 s2` | `let w1 = sub s1 s2 in (w1*12) + (((w1>>10)+(w1>>13))*s2) + (s1>>2) + s1 + 150` | 1448 |
| `cost_N_IEdiv_nat s1 s2` | `let w1 = sub s1 s2 in (w1*12) + (((w1>>10)+(w1>>13))*s2) + (s1>>2) + s1 + 150` | 1493 |
| `cost_N_IInt_bytes s` | `(s >> 1) + (s * 2) + 20` | 1787 |
| `cost_N_IJoin_tickets _ _ ax ay` | `let w1 = max ax ay in (w1>>4) + (w1>>6) + (w1>>9) + 90` | 1853 |
| `cost_N_IKeccak s` | `(s >> 2) + (s * 8) + 1350` | 1899 |
| `cost_N_ILsr_bytes s1 s2` | `let w1 = sub s1 (s2>>3) in (w1>>1) + (w1>>2) + 55` | 2117 |
| `cost_N_ILsr_nat s` | `(s >> 1) + 45` | 2149 |
| `cost_N_IMap_get s1 s2` | `let w3 = log2 (s2+1) * s1 in (w3>>5) + (w3>>6) + 45` | 2184 |
| `cost_N_IMap_get_and_update s1 s2` | `let w3 = log2 (s2+1) * s1 in (w3>>3) + (w3>>6) + 75` | 2197 |
| `cost_N_IMap_iter s` | `(s>>1) + (s>>3) + (s*7) + 50` | 2239 |
| `cost_N_IMap_map s` | `(s>>1) + (s*8) + 40` | 2257 |
| `cost_N_IMap_mem s1 s2` | `let w3 = log2 (s2+1) * s1 in (w3>>5) + (w3>>6) + 45` | 2276 |
| `cost_N_IMap_update s1 s2` | `let w3 = log2 (s2+1) * s1 in (w3>>4) + (w3>>5) + 55` | 2312 |
| `cost_N_IMul_bls12_381_fr_z s` | `(s >> 4) + s + 265` | 2367 |
| `cost_N_IMul_bls12_381_z_fr s` | `(s >> 4) + s + 265` | 2409 |
| `cost_N_IMul_int s1 s2` | `let w3 = s1+s2 in let w4 = log2 (w3+1) * w3 in (w4>>1) + (w4>>2) + (w4>>4) + 55` | 2430 |
| `cost_N_IMul_nat s1 s2` | `let w3 = s1+s2 in let w4 = log2 (w3+1) * w3 in (w4>>1) + (w4>>2) + (w4>>4) + 55` | 2467 |
| `cost_N_INat_bytes s` | `(s >> 1) + (s * 2) + 45` | 2525 |
| `cost_N_INeg s` | `(s >> 1) + 25` | 2549 |
| `cost_N_INot_bytes s` | `(s >> 1) + 30` | 2639 |
| `cost_N_INot_int s` | `(s >> 1) + 25` | 2660 |
| `cost_N_IOpen_chest s1 s2` | `(sub s1 1 * 22528) + (s2>>2) + (s2*3) + 919000` | 2700 |
| `cost_N_IOr_bytes s1 s2` | `(max s1 s2 >> 1) + 35` | 2777 |
| `cost_N_IOr_nat s1 s2` | `(max s1 s2 >> 1) + 35` | 2804 |
| `cost_N_IPairing_check_bls12_381 s` | `(s * 344064) + 450000` | 2838 |
| `cost_N_ISapling_verify_update s1 s2` | `(s1 * 5767168) + (s2 * 4718592) + 432500` | 2906 |
| `cost_N_ISet_iter s` | `(s>>1) + (s>>3) + (s*7) + 50` | 2994 |
| `cost_N_ISet_mem s1 s2` | `let w3 = log2 (s2+1) * s1 in (w3>>5)+(w3>>6)+(w3>>7)+(w3>>9) + 40` | 3015 |
| `cost_N_ISet_update s1 s2` | `let w3 = log2 (s2+1) * s1 in (w3>>3) + (w3>>6) + 50` | 3054 |
| `cost_N_ISha256 s` | `(s>>1) + (s>>2) + (s*4) + 600` | 3086 |
| `cost_N_ISha3 s` | `(s >> 2) + (s * 8) + 1350` | 3104 |
| `cost_N_ISha512 s` | `(s * 3) + 680` | 3122 |
| `cost_N_ISlice_bytes s` | `(s >> 1) + 25` | 3140 |
| `cost_N_ISlice_string s` | `(s >> 1) + 25` | 3162 |
| `cost_N_ISplit_ticket s1 s2` | `(max s1 s2 >> 1) + 40` | 3196 |
| `cost_N_ISub_int s1 s2` | `(max s1 s2 >> 1) + 35` | 3229 |
| `cost_N_ISub_timestamp_seconds s1 s2` | `(max s1 s2 >> 1) + 35` | 3283 |
| `cost_N_IUncomb s` | `(sub s 2 * 4) + 30` | 3357 |
| `cost_N_IXor_bytes s1 s2` | `(max s1 s2 >> 1) + 40` | 3444 |
| `cost_N_IXor_nat s1 s2` | `(max s1 s2 >> 1) + 35` | 3471 |

> `cost_N_ILsl_nat` and `cost_N_ILsl_bytes` are present in the generated file
> only as `_alloc`/`_synthesized`; the **live** definitions are hand-written in
> `michelson_v1_gas_costs.ml` — see §C.4.
> `cost_N_IConcat_string`/`cost_N_IConcat_bytes`/`cost_N_IUnpack` are also
> overridden in §C.4.

### C.3 Continuation costs (`cost_N_K*`, live)

| Cost function | Value / formula (milligas) | Line |
|---|---|---:|
| `cost_N_KCons` | 10 | 3505 |
| `cost_N_KIter` | 10 | 3517 |
| `cost_N_KIter_empty` | 10 | 3521 |
| `cost_N_KIter_nonempty` | 10 | 3533 |
| `cost_N_KList_exit_body` | 10 | 3578 |
| `cost_N_KLoop_in` | 10 | 3590 |
| `cost_N_KLoop_in_left` | 10 | 3598 |
| `cost_N_KMap_exit_body s1 s2` | `let w3 = log2 (s2+1) * s1 in max 10 ((w3>>4)+(w3>>5)+(w3>>6)+(w3>>8)+(w3>>9))` | 3635 |
| `cost_N_KMap_head` | 20 | 3669 |
| `cost_N_KNil` | 15 | 3681 |
| `cost_N_KReturn` | 10 | 3693 |
| `cost_N_KUndip` | 10 | 3705 |
| `cost_N_KView_exit` | 20 | 3717 |

> `cost_N_KList_enter_body` and `cost_N_KMap_enter_body` are overridden in §C.4.

### C.4 Hand-written / overriding cost functions (`michelson_v1_gas_costs.ml`)

These **replace** the generated definitions of the same name, or add new ones.
All are live. Source lines are in `michelson_v1_gas_costs.ml`.

| Cost function | Definition (milligas) | Line |
|---|---|---:|
| `cost_N_ILsl_nat size` | `128 + (size >> 1)` | 43-46 |
| `cost_N_ILsl_bytes size shift` | `65 + (size>>1) + (size>>2) + (shift>>4)` | 52-56 |
| `cost_N_ISapling_verify_update_with_blake2b s1 s2 bd` | `cost_N_IBlake2b bd + cost_N_ISapling_verify_update s1 s2` | 63-65 |
| `cost_N_IApply rec_flag` | `if rec_flag then 220 else 140` | 72 |
| `cost_N_KMap_enter_body size` | `if size = 0 then 10 else 80` | 77-78 |
| `cost_N_KList_enter_body xs size_ys` | `[] -> 30 + (v0 + (v0>>1) + (v0>>2) + (v0>>4))` where `v0 = size_ys`; `_::_ -> 30` | 87-93 |
| `cost_PARSE_TYPE1` | `cost_PARSE_TYPE 1` (= `max 10 60` = 60) | 98 |
| `cost_TYPECHECKING_CODE` | 220 | 103 |
| `cost_UNPARSING_CODE` | 115 | 108 |
| `cost_TYPECHECKING_DATA` | 100 | 113 |
| `cost_UNPARSING_DATA` | 65 | 118 |
| `cost_FIND_ENTRYPOINT` | `cost_N_ICompare 31 31` (= 35) | 123 |
| `cost_SAPLING_TRANSACTION_ENCODING ~inputs ~outputs ~bound_data` | `safe_int (1500 + inputs*160 + outputs*320 + (bound_data >> 3))` | 130-131 |
| `cost_SAPLING_DIFF_ENCODING ~nfs ~cms` | `safe_int (nfs*22 + cms*215)` | 134 |
| `cost_N_IDropN size` | `30 + (2 * v0) + (v0>>1) + (v0>>3)` where `v0 = size` | 143-146 |
| `cost_N_IDupN size` | `20 + v0 + (v0>>2)` where `v0 = size` | 150-153 |
| `cost_N_IContract` | 30 | 166 |
| `cost_N_ICreate_contract` | 60 | 171 |
| `cost_N_ITransfer_tokens` | 60 | 176 |
| `cost_N_IEmit` | 30 | 181 |
| `cost_N_IConcat_string_precheck length` | `length * 10` | 194-198 |
| `cost_N_IConcat_string total_bytes` | `100 + (total_bytes >> 1)` | 201-203 |
| `cost_N_IConcat_bytes total_bytes` | `100 + (total_bytes >> 1)` | 206-208 |
| `cost_N_IUnpack total_bytes` | `260 + (total_bytes >> 1)` | 213-216 |

### C.5 `Cost_of.Interpreter` — how instructions feed sizes into the formulas

From `michelson_v1_gas.ml`. Each is `atomic_step_cost (...)` unless noted. Only
non-trivial size-derivations are listed; constant-cost entries (`drop = cost_N_IDrop`,
etc.) simply wrap the §C.1 constant.

| `Cost_of.Interpreter.<f>` | Cost | Line |
|---|---|---:|
| `abs_int i` | `cost_N_IAbs_int (int_size_in_bytes i)` | 233 |
| `neg i` | `cost_N_INeg (int_size_in_bytes i)` | 237 |
| `add_int i1 i2` | `cost_N_IAdd_int (int_size_in_bytes i1) (int_size_in_bytes i2)` | 239-241 |
| `add_nat i1 i2` | `cost_N_IAdd_nat (isb i1) (isb i2)` | 243-245 |
| `sub_int i1 i2` | `cost_N_ISub_int (isb i1) (isb i2)` | 247-249 |
| `mul_int i1 i2` | `cost_N_IMul_int (isb i1) (isb i2)` | 251-253 |
| `mul_nat i1 i2` | `cost_N_IMul_nat (isb i1) (isb i2)` | 255-257 |
| `ediv_teznat _ _` | `cost_N_IEdiv_teznat` | 259 |
| `ediv_int i1 i2` | `cost_N_IEdiv_int (isb i1) (isb i2)` | 263-265 |
| `ediv_nat i1 i2` | `cost_N_IEdiv_nat (isb i1) (isb i2)` | 267-269 |
| `lsl_nat shifted` | `cost_N_ILsl_nat (isb shifted)` | 273-274 |
| `lsr_nat shifted` | `cost_N_ILsr_nat (isb shifted)` | 276-277 |
| `or_nat / and_nat / and_int_nat / xor_nat n1 n2` | `cost_N_I<Op>_nat (isb n1) (isb n2)` | 279-293 |
| `not_int i` | `cost_N_INot_int (isb i)` | 295 |
| `add_seconds_timestamp sec ts` | `cost_N_IAdd_seconds_to_timestamp (isb sec) (z_bytes ts)` | 133-139 |
| `add_timestamp_seconds ts sec` | `cost_N_IAdd_timestamp_to_seconds (z_bytes ts) (isb sec)` | 141-147 |
| `sub_timestamp_seconds ts sec` | `cost_N_ISub_timestamp_seconds (z_bytes ts) (isb sec)` | 149-155 |
| `diff_timestamps t1 t2` | `cost_N_IDiff_timestamps (z_bytes t1) (z_bytes t2)` | 157-160 |
| `concat_string_pair s1 s2` | `cost_N_IConcat_string_pair (len s1) (len s2)` | 162-166 |
| `slice_string s` | `cost_N_ISlice_string (len s)` | 168-169 |
| `concat_bytes_pair b1 b2` | `cost_N_IConcat_bytes_pair (len b1) (len b2)` | 173-175 |
| `slice_bytes b` | `cost_N_ISlice_bytes (len b)` | 177 |
| `lsl_bytes input nbits` | `nbits=None ⇒ saturated`; else `cost_N_ILsl_bytes (len input) nbits` | 181-185 |
| `lsr_bytes input nbits` | `nbits` defaults to `len·8`; `cost_N_ILsr_bytes (len input) nbits` | 187-192 |
| `or_/and_/xor_bytes b1 b2` | `cost_N_I<Op>_bytes (len b1) (len b2)` | 194-201 |
| `not_bytes b` | `cost_N_INot_bytes (len b)` | 203 |
| `bytes_nat n` / `bytes_int n` | `cost_N_IBytes_nat / _int (isb n)` | 205-209 |
| `nat_bytes b` / `int_bytes b` | `cost_N_INat_bytes / cost_N_IInt_bytes (len b)` | 207-211 |
| `check_signature pkey b` | dispatch on algo, `cost_N_ICheck_signature_<algo> (len b)` | 326-335 |
| `blake2b/sha256/sha512/keccak/sha3 b` | `cost_N_I<H> (len b)` | 337-357 |
| `dign/dugn/dipn/dropn/dupn n` | `cost_N_IDig/Dug/DipN/DropN/DupN n` | 343-398 |
| `comb/uncomb/comb_get/comb_set n` | `cost_N_IComb/Uncomb/Comb_get/Comb_set n` | 390-396 |
| `mul_bls12_381_fr_z z` / `_z_fr z` | `cost_N_IMul_bls12_381_fr_z/_z_fr (isb z)` | 371-375 |
| `pairing_check_bls12_381 l` | `cost_N_IPairing_check_bls12_381 l.length` | 387-388 |
| `split_ticket a b` | `cost_N_ISplit_ticket (isb a) (isb b)` | 479-483 |
| `open_chest ~chest ~time` | `cost_N_IOpen_chest (Z.log2 (time+1)) plaintext_size` | 485-490 |
| `apply ~rec_flag` | `cost_N_IApply rec_flag` | 428 |
| `set_mem elt set` | `cost_N_ISet_mem (elt_size elt) Box.size` | 606-609 |
| `set_update elt set` | `cost_N_ISet_update (elt_size elt) Box.size` | 611-614 |
| `map_mem/map_get elt map` | `cost_N_IMap_mem (key_size elt) Box.size` | 616-621 |
| `map_update elt map` | `cost_N_IMap_update (key_size elt) Box.size` | 623-626 |
| `map_get_and_update elt map` | `cost_N_IMap_get_and_update (key_size elt) Box.size` | 628-632 |
| `big_map_mem/get/update/get_and_update ov` | `cost_N_IMap_<op> Script_expr_hash.size ov.size` | 121-131 |
| `set_iter set` | `cost_N_ISet_iter Box.size` | 96-98 |
| `map_map/map_iter map` | `cost_N_IMap_map/_iter Box.size` | 104-110 |
| `sapling_verify_update ~inputs ~outputs ~bound_data` | `cost_N_ISapling_verify_update_with_blake2b inputs outputs bound_data` | 400-402 |
| `concat_string_precheck l` | `cost_N_IConcat_string_precheck l.length` | 699-700 |
| `concat_string tb` / `concat_bytes tb` | `cost_N_IConcat_string/_bytes tb` | 702-706 |
| `unpack bytes` | `cost_N_IUnpack (len bytes)` | 708-710 |
| `unpack_failed bytes` | see formula below | 714-722 |

`unpack_failed` (`michelson_v1_gas.ml:714-722`) — worst-case for a failed
deserialization, where `len` is the byte length of the input and
`d = numbits(len)` (number of bits to write `len` in binary). The cost in
milligas is, using the cost shapes of §A.5:

`len · alloc_mbytes_cost 1 + len · (d · (alloc_cost 3 + step_cost 1))`

#### `Cost_of.Interpreter.compare` (`michelson_v1_gas.ml:495-604`)

`COMPARE` recurses over the comparable type, summing per-leaf costs. The
per-leaf/tag costs (all `atomic_step_cost`):

| Leaf / tag | Cost (milligas) | Line |
|---|---|---:|
| `compare_unit` | `S.safe_int 10` = 10 | 495 |
| `compare_pair_tag` | 10 | 497 |
| `compare_or_tag` | 10 | 499 |
| `compare_option_tag` | 10 | 501 |
| `compare_bool` | `cost_N_ICompare 1 1` = 35 | 503 |
| `compare_signature` | `S.safe_int 92` = 92 | 505 |
| `compare_string s1 s2` | `cost_N_ICompare (len s1) (len s2)` | 507-509 |
| `compare_bytes b1 b2` | `cost_N_ICompare (len b1) (len b2)` | 511-512 |
| `compare_mutez` | `cost_N_ICompare 8 8` = 35 | 514 |
| `compare_int i1 i2` | `cost_N_ICompare (isb i1) (isb i2)` | 516-518 |
| `compare_nat n1 n2` | `cost_N_ICompare (isb n1) (isb n2)` | 520-522 |
| `compare_key_hash` | `cost_N_ICompare sz sz`, `sz = Public_key_hash.size` | 524-526 |
| `compare_key` | `S.safe_int 92` = 92 | 528 |
| `compare_timestamp t1 t2` | `cost_N_ICompare (z_bytes t1) (z_bytes t2)` | 530-534 |
| `compare_address` | `cost_N_ICompare sz sz`, `sz = Public_key_hash.size + 31` | 539-541 |
| `compare_chain_id` | `S.safe_int 30` = 30 | 543 |

For composite values the costs add up: e.g. comparing a `pair a b` costs
`compare_pair_tag + compare a + compare b`; `or` adds `compare_or_tag` per
constructor; `option` adds `compare_option_tag` (`michelson_v1_gas.ml:571-598`).

`join_tickets ty a b` (`michelson_v1_gas.ml:648-661`) =
`compare ty a.contents b.contents +@ compare_address +@ add_nat a.amount b.amount`.

#### `Cost_of.Interpreter.Control` (continuations, `michelson_v1_gas.ml:666-697`)

`nil = cost_N_KNil`, `cons = cost_N_KCons`, `return = cost_N_KReturn`,
`view_exit = cost_N_KView_exit`, `map_head = cost_N_KMap_head`,
`undip = cost_N_KUndip`, `loop_in = cost_N_KLoop_in`,
`loop_in_left = cost_N_KLoop_in_left`, `iter = cost_N_KIter`,
`list_enter_body xs ys_len = cost_N_KList_enter_body xs ys_len`,
`list_exit_body = cost_N_KList_exit_body`,
`map_enter_body map = cost_N_KMap_enter_body Box.size`,
`map_exit_body key map = map_update key map`.

### C.6 Typechecking / decoding costs (`Cost_of.Typechecking`, `michelson_v1_gas.ml:725-868`)

These pick the **maximum** over signature schemes, or wrap a generated decoder
cost. The underlying generated constants are in §C.7.

| `Typechecking.<f>` | Cost | Line |
|---|---|---:|
| `public_key_optimized` | `max(cost_DECODING_PUBLIC_KEY_{ed25519,secp256k1,p256,bls}, cost_DECODING_PUBLIC_KEY_HASH_mldsa44)` | 728-739 |
| `public_key_readable` | `max` over `cost_B58CHECK_DECODING_PUBLIC_KEY_*` | 741-752 |
| `key_hash_optimized` | `max` over `cost_DECODING_PUBLIC_KEY_HASH_*` | 754-765 |
| `key_hash_readable` | `max` over `cost_B58CHECK_DECODING_PUBLIC_KEY_HASH_*` | 767-778 |
| `signature_optimized` | `max` over `cost_DECODING_SIGNATURE_*` | 780-791 |
| `signature_readable` | `max` over `cost_B58CHECK_DECODING_SIGNATURE_*` | 793-804 |
| `chain_id_optimized` | `cost_DECODING_CHAIN_ID` = 50 | 806 |
| `chain_id_readable` | `cost_B58CHECK_DECODING_CHAIN_ID` = 1600 | 808 |
| `address_optimized` / `contract_optimized` | = `key_hash_optimized` | 811-814 |
| `contract_readable` | = `key_hash_readable` | 817 |
| `bls12_381_g1` | `cost_DECODING_BLS_G1` = 54600 | 819 |
| `bls12_381_g2` | `cost_DECODING_BLS_G2` = 69000 | 821 |
| `bls12_381_fr` | `cost_DECODING_BLS_FR` = 120 | 823 |
| `check_printable s` | `cost_CHECK_PRINTABLE (len s)` | 825-826 |
| `ty_eq ty1 ty2` | `cost_TY_EQ (min size1 size2)`, sizes = `Type_size.to_int (ty_size ·)` | 828-832 |
| `ty_eq_prim` | `cost_TY_EQ 1` = 57 | 835 |
| `parse_type_cycle` | `cost_PARSE_TYPE1` = 60 | 837 |
| `parse_instr_cycle` | `cost_TYPECHECKING_CODE` = 220 | 839 |
| `parse_data_cycle` | `cost_TYPECHECKING_DATA` = 100 | 841 |
| `check_dupable_cycle` | `cost_TYPECHECKING_DATA` = 100 | 845 |
| `find_entrypoint_cycle` | `cost_FIND_ENTRYPOINT` = 35 | 847 |
| `bool` / `unit` | `free` = 0 | 849-851 |
| `timestamp_readable s` | `cost_TIMESTAMP_READABLE_DECODING (len s)` | 853-854 |
| `contract_exists` | `Storage_costs.read_access ~path_length:4 ~read_bytes:8` (carbonated storage; see §C.10) | 857-858 |
| `proof_argument n` | `S.mul n 50` = `50·n` | 862-863 |
| `chest_key` | `cost_DECODING_Chest_key` = 9550 | 865 |
| `chest ~bytes` | `cost_DECODING_Chest bytes` | 867 |

### C.7 Unparsing / encoding costs (`Cost_of.Unparsing`, `michelson_v1_gas.ml:870-1007`)

| `Unparsing.<f>` | Cost | Line |
|---|---|---:|
| `public_key_optimized` | `max` over `cost_ENCODING_PUBLIC_KEY_*` | 873-884 |
| `public_key_readable` | `max` over `cost_B58CHECK_ENCODING_PUBLIC_KEY_*` | 886-897 |
| `key_hash_optimized` | `max` over `cost_ENCODING_PUBLIC_KEY_HASH_*` | 899-910 |
| `key_hash_readable` | `max` over `cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH_*` | 912-923 |
| `signature_optimized` | `max` over `cost_ENCODING_SIGNATURE_*` | 925-936 |
| `signature_readable` | `max` over `cost_B58CHECK_ENCODING_SIGNATURE_*` | 938-949 |
| `chain_id_optimized` | `cost_ENCODING_CHAIN_ID` = 50 | 951 |
| `chain_id_readable` | `cost_B58CHECK_ENCODING_CHAIN_ID` = 1800 | 953 |
| `timestamp_readable` | `cost_TIMESTAMP_READABLE_ENCODING` = 820 | 955 |
| `address_/contract_optimized` | = `key_hash_optimized` | 958-961 |
| `contract_readable` | = `key_hash_readable` | 964 |
| `bls12_381_g1/g2/fr` | `cost_ENCODING_BLS_G1`=3200 / `_G2`=3900 / `_FR`=80 | 966-970 |
| `unparse_type ty` | `cost_UNPARSE_TYPE (Type_size.to_int (ty_size ty))` | 972-974 |
| `unparse_instr_cycle` | `cost_UNPARSING_CODE` = 115 | 976 |
| `unparse_data_cycle` | `cost_UNPARSING_DATA` = 65 | 978 |
| `unit` | `free` = 0 | 980 |
| `operation bytes` | `Script.bytes_node_cost bytes` | 983 |
| `sapling_transaction t` | `cost_SAPLING_TRANSACTION_ENCODING ~inputs ~outputs ~bound_data` | 985-990 |
| `sapling_transaction_deprecated t` | same, `bound_data:0` | 992-996 |
| `sapling_diff d` | `cost_SAPLING_DIFF_ENCODING ~nfs ~cms` | 998-1001 |
| `chest_key` | `cost_ENCODING_Chest_key` = 7840 | 1003 |
| `chest ~plaintext_size` | `cost_ENCODING_Chest plaintext_size` | 1005-1006 |

### C.8 Encoding/decoding & translator constants (generated, milligas)

Constant decoders/encoders (`michelson_v1_gas_costs_generated.ml`):

| Cost function | Value | Line |
|---|---:|---:|
| `cost_B58CHECK_DECODING_CHAIN_ID` | 1600 | 14 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_HASH_bls` | 3600 | 18 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_HASH_ed25519` | 3300 | 22 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_HASH_mldsa44` | 3300 | 26 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_HASH_p256` | 3300 | 30 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_HASH_secp256k1` | 3300 | 34 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_bls` | 79000 | 38 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_ed25519` | 4200 | 42 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_mldsa44` | 4200 | 46 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_p256` | 13450 | 50 |
| `cost_B58CHECK_DECODING_PUBLIC_KEY_secp256k1` | 9000 | 54 |
| `cost_B58CHECK_DECODING_SIGNATURE_bls` | 6400 | 58 |
| `cost_B58CHECK_DECODING_SIGNATURE_ed25519` | 6400 | 62 |
| `cost_B58CHECK_DECODING_SIGNATURE_mldsa44` | 6400 | 66 |
| `cost_B58CHECK_DECODING_SIGNATURE_p256` | 6400 | 70 |
| `cost_B58CHECK_DECODING_SIGNATURE_secp256k1` | 6400 | 74 |
| `cost_B58CHECK_ENCODING_CHAIN_ID` | 1800 | 78 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH_bls` | 3200 | 82 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH_ed25519` | 3200 | 86 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH_mldsa44` | 3200 | 90 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH_p256` | 3200 | 94 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_HASH_secp256k1` | 3200 | 98 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_bls` | 5900 | 102 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_ed25519` | 4500 | 106 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_mldsa44` | 4500 | 110 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_p256` | 4550 | 114 |
| `cost_B58CHECK_ENCODING_PUBLIC_KEY_secp256k1` | 4950 | 118 |
| `cost_B58CHECK_ENCODING_SIGNATURE_bls` | 8300 | 122 |
| `cost_B58CHECK_ENCODING_SIGNATURE_ed25519` | 8300 | 126 |
| `cost_B58CHECK_ENCODING_SIGNATURE_mldsa44` | 8300 | 130 |
| `cost_B58CHECK_ENCODING_SIGNATURE_p256` | 8300 | 134 |
| `cost_B58CHECK_ENCODING_SIGNATURE_secp256k1` | 8300 | 138 |
| `cost_BLS_FR_FROM_Z` | 180 | 142 |
| `cost_BLS_FR_TO_Z` | 85 | 146 |
| `cost_DECODING_BLS_FR` | 120 | 156 |
| `cost_DECODING_BLS_G1` | 54600 | 160 |
| `cost_DECODING_BLS_G2` | 69000 | 164 |
| `cost_DECODING_CHAIN_ID` | 50 | 168 |
| `cost_DECODING_Chest_key` | 9550 | 178 |
| `cost_DECODING_PUBLIC_KEY_HASH_bls` | 60 | 182 |
| `cost_DECODING_PUBLIC_KEY_HASH_ed25519` | 60 | 186 |
| `cost_DECODING_PUBLIC_KEY_HASH_mldsa44` | 60 | 190 |
| `cost_DECODING_PUBLIC_KEY_HASH_p256` | 60 | 194 |
| `cost_DECODING_PUBLIC_KEY_HASH_secp256k1` | 60 | 198 |
| `cost_DECODING_PUBLIC_KEY_bls` | 74000 | 202 |
| `cost_DECODING_PUBLIC_KEY_ed25519` | 60 | 206 |
| `cost_DECODING_PUBLIC_KEY_mldsa44` | 60 | 210 |
| `cost_DECODING_PUBLIC_KEY_p256` | 9550 | 214 |
| `cost_DECODING_PUBLIC_KEY_secp256k1` | 4900 | 218 |
| `cost_DECODING_SIGNATURE_bls` | 40 | 222 |
| `cost_DECODING_SIGNATURE_ed25519` | 35 | 226 |
| `cost_DECODING_SIGNATURE_mldsa44` | 35 | 230 |
| `cost_DECODING_SIGNATURE_p256` | 35 | 234 |
| `cost_DECODING_SIGNATURE_secp256k1` | 35 | 238 |
| `cost_ENCODING_BLS_FR` | 80 | 242 |
| `cost_ENCODING_BLS_G1` | 3200 | 246 |
| `cost_ENCODING_BLS_G2` | 3900 | 250 |
| `cost_ENCODING_CHAIN_ID` | 50 | 254 |
| `cost_ENCODING_Chest_key` | 7840 | 264 |
| `cost_ENCODING_PUBLIC_KEY_HASH_bls` | 80 | 268 |
| `cost_ENCODING_PUBLIC_KEY_HASH_ed25519` | 70 | 272 |
| `cost_ENCODING_PUBLIC_KEY_HASH_mldsa44` | 70 | 276 |
| `cost_ENCODING_PUBLIC_KEY_HASH_p256` | 70 | 280 |
| `cost_ENCODING_PUBLIC_KEY_HASH_secp256k1` | 70 | 284 |
| `cost_ENCODING_PUBLIC_KEY_bls` | 90 | 288 |
| `cost_ENCODING_PUBLIC_KEY_ed25519` | 80 | 292 |
| `cost_ENCODING_PUBLIC_KEY_mldsa44` | 80 | 296 |
| `cost_ENCODING_PUBLIC_KEY_p256` | 90 | 300 |
| `cost_ENCODING_PUBLIC_KEY_secp256k1` | 455 | 304 |
| `cost_ENCODING_SIGNATURE_bls` | 55 | 308 |
| `cost_ENCODING_SIGNATURE_ed25519` | 45 | 312 |
| `cost_ENCODING_SIGNATURE_mldsa44` | 45 | 316 |
| `cost_ENCODING_SIGNATURE_p256` | 45 | 320 |
| `cost_ENCODING_SIGNATURE_secp256k1` | 45 | 324 |
| `cost_TIMESTAMP_READABLE_ENCODING` | 820 | 335 |

Size-dependent encoding/translator functions:

| Cost function | Formula (milligas) | Line |
|---|---|---:|
| `cost_CHECK_PRINTABLE size` | `(size * 10) + 15` | 150-152 |
| `cost_DECODING_Chest size` | `(size >> 5) + 3750` | 172-174 |
| `cost_ENCODING_Chest size` | `(size >> 4) + (size >> 8) + 3215` | 258-260 |
| `cost_TIMESTAMP_READABLE_DECODING size` | `let w2 = sqrt size * size in (w2 >> 5) + (w2 >> 6) + 105` | 328-331 |
| `cost_PARSE_TYPE size` | `max 10 (size * 60)` | 737-739 |
| `cost_Parsing_Code_gas size` | `max 10 ((size>>1)+(size>>2)+(size>>3)+(size>>6))` | 743-747 |
| `cost_Parsing_Code_size s1 _ _` | `max 10 (s1 * 188)` | 754-756 |
| `cost_Parsing_Data_gas size` | `(size>>3)+(size>>6)+(size>>8)+67280` | 760-762 |
| `cost_Parsing_Data_size s1 s2 s3` | `max 10 ((s2>>1)+(s1*82)+(s2*16)+(s3*70))` | 771-780 |
| `cost_TY_EQ size` | `(size * 22) + 35` | 784 |
| `cost_UNPARSE_TYPE size` | `max 10 (size * 20)` | 788 |
| `cost_Unparsing_Code_gas size` | `max 10 ((size>>1)+(size>>4)+(size>>5))` | 792-794 |
| `cost_Unparsing_Code_size s1 _ _` | `max 10 (s1 * 126)` | 801-803 |
| `cost_Unparsing_Data_gas size` | `(size>>5)+(size>>9)+(size>>10)+31945` | 807-809 |
| `cost_Unparsing_Data_size s1 _ _` | `max 10 (s1 * 55)` | 816-818 |
| `cost_amplification_loop_model size` | `max 10 ((size>>2)+(size>>4)+(size>>6)+(size>>7))` | 3729-3733 |

### C.9 Auxiliary generated cost files (consumed during execution/parsing)

These files are `include`d / referenced from Michelson execution, ticket
accounting, sapling, value-size measurement, and Micheline (de)serialization.
All values are milligas; ops saturated.

**`ticket_costs_generated.ml`** (ticket scanning during type/value handling):

| Cost function | Value / formula | Line |
|---|---|---:|
| `cost_COLLECT_TICKETS_STEP size` | `max 10 (size * 80)` | 14-16 |
| `cost_COMPARE_CONTRACT` | 10 | 20 |
| `cost_COMPARE_TICKET_HASH` | 10 | 24 |
| `cost_TYPE_HAS_TICKETS size` | `(size * 6) + 10` | 28 |

**`global_constants_costs_generated.ml`** (used while expanding `constant`
references during parsing):

| Cost function | Formula | Line |
|---|---|---:|
| `cost_expand_constant_branch size` | `max 10 (size * 4096)` | 14-16 |
| `cost_expand_no_constant_branch size` | `let w3 = log2 (size+1) * size in (w3*4) + (w3>>1) + (w3>>2) + 100` | 20-23 |

**`sapling_storage_costs_generated.ml`** (applying a sapling diff):

| Cost function | Formula | Line |
|---|---|---:|
| `cost_SAPLING_APPLY_DIFF size1 size2` | `(size1 * 5120) + (size2 * 55296) + 1300000` | 15-18 |

**`script_typed_ir_size_costs_generated.ml`** (measuring in-memory size of
parsed types/values, used for memory accounting):

| Cost function | Formula | Line |
|---|---|---:|
| `cost_KINSTR_SIZE size` | `max 10 (size * 17)` | 14-16 |
| `cost_NODE_SIZE size` | `max 10 ((size>>1) + (size*25))` | 20-22 |
| `cost_TYPE_SIZE size` | `max 10 ((size>>1) + (size*16))` | 26-28 |
| `cost_VALUE_SIZE size` | `max 10 (size * 20)` | 32-34 |

**`script_repr_costs_generated.ml`** (Micheline encode/decode, used by
`PACK`/`UNPACK`, script storage):

| Cost function | Formula | Line |
|---|---|---:|
| `cost_DECODING_MICHELINE s1 s2 s3` | `max 10 ((s1*60)+(s2*10)+(s3*10))` | 16-19 |
| `cost_DECODING_MICHELINE_bytes size` | `max 10 (size * 20)` | 23-24 |
| `cost_ENCODING_MICHELINE s1 s2 s3` | `max 10 ((s1*100)+(s2*25)+(s3*10))` | 30-35 |
| `cost_ENCODING_MICHELINE_bytes size` | `max 10 (size * 33)` | 39-40 |
| `cost_strip_locations_micheline size` | `max 10 (size * 51)` | 44-46 |
| `cost_MICHELINE_NODES size` | `max 10 ((size>>1) + (size*6))` | 50-52 |
| `cost_strip_annotations size` | `max 10 (size * 51)` | 56-58 |

### C.10 Carbonated storage / IO costs

The interpreter charges storage read/write through `Storage_costs` /
`Gas_limit_repr` helpers (§A.5). The one referenced directly by Michelson
type-checking is `Typechecking.contract_exists`
(`michelson_v1_gas.ml:857-858`):
`Storage_costs.read_access ~path_length:4 ~read_bytes:8`. The base
`read_bytes_cost`/`write_bytes_cost`/`alloc_*` formulas of §A.5 are the building
blocks; big-map value storage access and deserialization are charged separately
from the overlay-traversal `cost_N_IMap_*` costs noted in
`michelson_v1_gas.ml:116-120`.

---

## D. Worked examples

All arithmetic below is verified against the saturated semantics of §A.2
(`+`, `*`, `lsr` saturated; `lsr n` = floor-divide by `2^n`).

### D.1 `ADD` on two small ints

`PUSH int 5; PUSH int 3; ADD`. For `ADD` of two `int`s the cost is
`Cost_of.Interpreter.add_int i1 i2` =
`atomic_step_cost (cost_N_IAdd_int (isb i1) (isb i2))`
(`michelson_v1_gas.ml:239-241`).

- `isb 5 = z_bytes 5 = (7 + numbits 5) / 8 = (7 + 3)/8 = 1`. Likewise `isb 3 = 1`.
- `cost_N_IAdd_int 1 1` (`:397-400`) = `(max 1 1 >> 1) + 35` = `(1 >> 1) + 35`
  = `0 + 35` = **35 milligas**.
- `atomic_step_cost 35 = 35` milligas (= 0.035 gas).

So `ADD` here consumes 35 milligas. Each preceding `PUSH` consumes
`cost_N_IPush = 10` milligas (`:2856`). Total for the three instructions
(excluding the interpreter's per-step continuation costs): `10 + 10 + 35 = 55`
milligas. Note: the interpreter additionally charges `cost_N_IHalt = 15`
(`:1679`) once at the machine's final `IHalt`.

### D.2 `PUSH`

`PUSH ty x` costs `Cost_of.Interpreter.push = atomic_step_cost cost_N_IPush`
(`michelson_v1_gas.ml:412`), and `cost_N_IPush = S.safe_int 10`
(`:2856`) ⇒ **10 milligas** (0.01 gas), independent of `ty`/`x`. (The cost of
*parsing* the pushed literal is paid separately at type-checking via the
`Parsing_Data_*`/`TYPECHECKING_DATA` costs.)

### D.3 `GET` on a small `map`

`GET` over an in-memory `map` calls `Cost_of.Interpreter.map_get elt map` =
`map_mem elt map` = `cost_N_IMap_mem (key_size elt) Box.size`
(`michelson_v1_gas.ml:616-621`, note `map_get = map_mem` at `:621`).

Take a `map int int` with 3 entries (`Box.size = 3`) and key `elt = 5`
(`int`, `key_size = isb 5 = 1`):

- `cost_N_IMap_mem 1 3` (`:2276-2280`):
  `let w3 = log2 (3 + 1) * 1 in (w3 >> 5) + (w3 >> 6) + 45`.
- `log2 4 = 1 + numbits 4 = 1 + 3 = 4`. So `w3 = 4 * 1 = 4`.
- `(4 >> 5) + (4 >> 6) + 45 = 0 + 0 + 45` = **45 milligas** (0.045 gas).

### D.4 `COMPARE` on two `pair int int`

`COMPARE` over `pair int int` with values `(1,2)` and `(1,3)`
(`michelson_v1_gas.ml:571-580`): cost =
`compare_pair_tag + compare_int 1 1 + compare_int 2 3`.

- `compare_pair_tag = 10` (`:497`).
- `compare_int i1 i2 = cost_N_ICompare (isb i1) (isb i2)`; `isb 1 = isb 2 = isb 3 = 1`.
- `cost_N_ICompare 1 1` (`:1064-1068`):
  `let w1 = sub (min 1 1) 1 = 0 in (0>>6) + (0>>7) + 35` = **35**.
- Total = `10 + 35 + 35` = **80 milligas** (0.08 gas).

---

## Appendix: dead-but-present generated variants

For completeness: every base instruction in §C.1–C.3 also has `_alloc` and
`_synthesized` siblings in `michelson_v1_gas_costs_generated.ml` (e.g.
`cost_N_IAdd_int_alloc` `:406`, `cost_N_IAdd_int_synthesized` `:418`). They model
allocation and `max(time, alloc)` respectively, used by the benchmarking
toolchain. **They are not referenced by `michelson_v1_gas.ml` and are not
consumed during execution** (verified: grep for `_alloc`/`_synthesized` in
`michelson_v1_gas.ml` returns nothing). A reimplementation computing live gas
must ignore them and use the base variant (overridden by §C.4 where applicable).

**Dead constants `cost_BLS_FR_FROM_Z` / `cost_BLS_FR_TO_Z`.** These are named
`cost_BLS_FR_FROM_Z` (= 180) and `cost_BLS_FR_TO_Z` (= 85) — note **no `_N_`
infix** (`michelson_v1_gas_costs_generated.ml:142`, `:146`). They are **not
referenced** by `michelson_v1_gas.ml`: the live `bls12_381_fr` Z-conversion
costs are `cost_DECODING_BLS_FR` (`michelson_v1_gas.ml:823`) and
`cost_ENCODING_BLS_FR` (`:970`). A reimplementation must ignore the
`*_FROM_Z`/`*_TO_Z` constants; their values are listed only for completeness.

**`cost_N_IGet_address_index` (= 530) / `cost_N_IIndex_address` (= 3480) are
LIVE.** They back the accessors `Cost_of.Interpreter.get_address_index`
(`michelson_v1_gas.ml:447`) and `index_address` (`:442`) and *are* charged
during execution. The source carries a `TODO` (`:444`-`446`) noting that the
`get_address_index` cost is *temporary* — it currently reuses big-map `get`'s
cost because the operations are similar — but the constant is in active use, not
dead. Values are reproduced as of this pin.
