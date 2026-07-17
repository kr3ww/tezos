# Celestia Fibre — reference

Fibre is the closest production deployment of a ZODA-derived data-availability
scheme. Primary upstream sources:

- Spec: `celestia-app/specs/src/fibre*.md` —
  [`fibre.md`](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre.md),
  [`fibre_client.md`](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre_client.md),
  [`fibre_server.md`](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre_server.md),
  [`fibre_encoding.md`](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre_encoding.md),
  [`fibre_sdk_module.md`](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre_sdk_module.md),
  [`fibre_registry_module.md`](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre_registry_module.md).
- Codec spec:
  [`celestia-app/pkg/rsema1d/SPEC.md`](https://github.com/celestiaorg/celestia-app/blob/main/pkg/rsema1d/SPEC.md).
- ZODA paper (the 2-D scheme Fibre simplifies): https://eprint.iacr.org/2025/034.

> **Term definitions:** unfamiliar terms used below (rsema1d, share, RLC,
> ed25519, "power" vs "count" quorums, retention window, signature domain
> tag, throughput cap, FSP, …) are defined in the **[Glossary](#glossary)**
> at the bottom of this file.

This file is a self-contained summary of those sources as background for the
Tezos PQ DAL work; for context on our chosen design (the paper's Appendix E
tensor variation), see [design.md](design.md).

## TL;DR

**Fibre uses 1-D ZODA**, not the paper's 2-D tensor code. Fibre's codec
[`rsema1d`](https://github.com/celestiaorg/celestia-app/blob/main/pkg/rsema1d/SPEC.md)
encodes only in one direction (column-encoding `X = G·X̃`) and runs the
proximity test via a single **random linear combination** of rows
(`rlc = Σᵢ r̄ᵢ · X[i, :]`). The published commitment is
`SHA256(rowRoot ‖ rlcRoot)` — **two** Merkle roots (vs three in the paper's
main §3 construction; the Appendix E variant we adopt also uses two — see
[design.md](design.md)). Sampler checks reduce to: Merkle paths + Fiat–Shamir
+ RLC sum.

Headline parameters:

| | value |
|---|---|
| Data field | **GF(2¹⁶)** (binary; 2 B/symbol) with irreducible polynomial `x¹⁶ + x¹² + x³ + x + 1` (`0x1002D`) |
| RLC challenge field | **GF(2¹²⁸)** (an 8-dim vector space over GF(2¹⁶)) — gives **128-bit security** against forging the RLC |
| RS codec | **Leopard** (high-performance binary-field RS, Go) |
| Commitment | `SHA256(rowRoot ‖ rlcRoot)` — **two** Merkle roots: one over the rows of the encoded matrix, one over the RLC vector |
| Merkle hash | **SHA-256** with [RFC 6962](https://datatracker.ietf.org/doc/html/rfc6962) domain separation (`0x00` for leaves, `0x01` for internal nodes) |
| Original rows `K` | configurable, `1 ≤ K ≤ 2¹⁶` (Fibre client defaults to 4096) |
| Parity rows `N` | configurable, `K + N ≤ 2¹⁶` |
| Row size | multiple of 64 bytes, `≥ 64 B`; constrained to `{64 B · 2ᵏ : k ≥ 0, ≤ 32 KiB}` at the client |
| Max blob | 128 MiB |
| Validator attestation | ed25519 signatures, threshold `≥ 2/3` stake-weighted power AND `≥ 2/3` validator count |
| Retention | 24 hours (validator-side storage window) |
| Server upload throughput cap | 50 MB/s |

## Notation

The analytical sections below follow ZODA-paper notation, with Fibre /
`rsema1d` terms used in parallel where convenient. Quick mapping:

| ZODA | Fibre | role |
|---|---|---|
| `F` | the "RLC challenge field" `GF(2¹²⁸)` from the parameters table above | field of Fiat–Shamir random scalars; the proximity-error term scales as `~ 1 / |F|` |
| data field | `GF(2¹⁶)` | field of the raw data symbols; equal to `F` in unified-field instantiations of ZODA, a sub-field of `F` in Fibre and in small-field ZODA instantiations |
| `X̃` | the data matrix | original data, `K × W` symbols (`W = rowSize / 2` in Fibre) |
| `X = G · X̃` | the matrix committed under `rowRoot` | column-encoded intermediate, `(K + N) × W` |
| `G`, `G'` | column / row RS encoders | only `G` is used in 1-D |
| `Z = G·X̃·G'ᵀ` | — | the 2-D extended square, committed by a row-root **and** a column-root; in 1-D there is only the column extension `X` |
| `(u, u')` | the RLC vector `rlc` | proximity-test folds: **two** in 2-D (one per axis), **one** in 1-D |
| `r̄, r̄'` (over `E`) | RLC coefficients `r̄ᵢ` | Fiat–Shamir random scalars; one challenge vector per encoded dimension (two in 2-D, one in 1-D) |
| `δ` | — | relative distance `d / n` of the code; for RS at rate `ρ`, `δ ≈ 1 − ρ`; for the tensor code, `δ ≈ δ_c · δ_r` |
| `|S|` | `|S|` | number of random samples drawn by the verifier |

## 1-D vs 2-D — the key structural difference

The ZODA paper defines a **2-D tensor code**: encode the data matrix `X̃`
in both dimensions (column encoder `G`, row encoder `G'`) to produce the
extended square `Z = G · X̃ · G'ᵀ`. The variant we use — the paper's
**Appendix E tensor variation** (see [zoda-primer.md](zoda-primer.md)) —
keeps `Z` entirely in the base field and commits **two** Merkle roots (over
the rows and the columns of `Z`), plus **two** random-linear-combination
*proof vectors* `(u, u')`, one per dimension, *published* (not committed as
roots). A sampler downloads whole rows and columns of `Z` and verifies
(a) Merkle-path inclusion against the two roots, and (b) consistency of each
sampled line with the proof vectors under the Fiat–Shamir challenge, plus one
global cross-check tying `(u, u')` to the same `X̃` (no codeword or
intersection checks — primer "Sampling soundness" ⚠️). (The paper's main-line §3
construction differs: it folds a random diagonal `D_r̄` into the encoding and
commits three roots — see the three-instantiations table in the primer.)

`rsema1d` is the **1-D simplification**: encode only the columns of `X̃`,
giving `X = G · X̃` (the *vertically-extended* matrix); compute a single
**random linear combination** of the rows of `X` — `rlc = Σᵢ r̄ᵢ · X[i, :]` —
and commit to that as a second Merkle root. The sampler downloads `|S|`
rows of `X` plus the relevant `rlc` cells, derives the challenge `r̄`
deterministically from the row commitment (Fiat–Shamir), and verifies

```
Σᵢ r̄ᵢ · X_S[i, :]  =  rlc                     (at the sampled positions)
```

That single equation is the entire proximity test.

Trade-offs:

| | 2-D ZODA (Appendix E, our choice) | 1-D `rsema1d` (Fibre) |
|---|---|---|
| Merkle commitments | **2 roots** (rows & cols of `Z`) + 2 proof vectors `(u,u')` | **2 roots** (row, RLC) |
| Encoding directions | column **and** row | column only + RLC vector |
| Sampler checks | Merkle paths, FS, proof-vector folds + cross-check | Merkle paths, FS, RLC sum |
| Reconstruction directions | rows **or** columns | rows only |
| Per-sampler bandwidth at same soundness target (e.g. `D = 1 GB`, `GF(2¹⁶)`, `2⁻⁸⁰`) | `≈ 36 MB` | **`≈ 3.6 MB` (10× lower)** |
| Implementation complexity | higher | **lower** |
| Production deployments today | none | Fibre |

For the Tezos PQ DAL we follow the **paper's Appendix E tensor variation**
(2-D; see [design.md](design.md)); Fibre's 1-D variant is included here as a
related-work reference to a real production instantiation of the
alternative.

## Consequences of the 1-D simplification

The table above summarised the structural differences; this section
spells out their consequences. Most go against the 1-D scheme, but
one — per-sample detection probability — actually favours it. We split
into **functional** consequences (what the scheme can express or carry
over the wire) and **code-distance** ones (what the underlying RS code
gives the verifier and the adversary).

### Functional

- **Columns are not first-class fetch units.** The 2-D scheme commits the
  **columns of `Z`** under a column-root, so a whole column can be fetched
  and verified with a single Merkle path (just like a whole row). The 1-D
  scheme has no column commitment — its second root is over the RLC vector,
  which is verification material, not data — so a whole column has to be
  assembled cell-by-cell from `rowRoot`, paying one Merkle path per
  cell instead of one path per line. Any later feature that wanted
  column-granularity dissemination, storage or sampling would have to
  retrofit the second encoding direction.

- **Large per-sample proof overhead for parity rows.** What a sampler
  downloads *on top of* the line bytes it wants to verify:

  - **2-D scheme.** A sample is `(one row of Z, one column of Z)`. The
    verification overhead is just two Merkle paths, `≈ 2 · log₂(m)
    · 32` bytes — a few hundred bytes total, sub-linear in `m`, and
    **independent of the line length**. (The two proof vectors `(u, u')` are
    a one-time per-slot download, amortised across all of a sampler's lines.)
  - **1-D scheme.** An *original-row* sample carries one Merkle path
    (comparable to 2-D). An *extended-row* (parity) sample
    additionally carries **`K · 16` bytes of RLC values** (see
    [Proof sizes](#proof-sizes-from-specmd) above). At Fibre's default
    `K = 4096` this is a **fixed 64 KiB per parity-row sample,
    independent of `rowSize`**. As a fraction of the row payload, that
    overhead ranges from `≈ 1000×` at the minimum `rowSize = 64 B`
    down to `≈ 2×` at the maximum `rowSize = 32 KiB`.

  In short: 2-D per-sample overhead is logarithmic and negligible;
  1-D per-parity-sample overhead is `K · 16` bytes and dominates the
  payload at most realistic row sizes. The 2-D scheme pays its
  cross-direction binding cost *once globally* (the two proof vectors
  `(u, u')`, shipped per slot) rather than once per parity sample.

### Code-distance properties

Two security-relevant properties of the underlying RS code(s)
decouple cleanly:

- the code's **absolute** minimum distance `d` governs
  adversarial-erasure tolerance (how much an adversary can hide);
- its **relative** minimum distance `δ = d / n` governs per-sample
  detection probability in the proximity test (how likely any one
  sample is to catch cheating).

The 1-D scheme loses badly on the first and gains modestly on the
second; the two effects do not cancel — they just happen to push in
opposite directions.

#### Erasure tolerance — favours 2-D

*Notation.* Both schemes start from a data matrix of `K` original
rows × `W` original columns (over the data field). A Reed–Solomon
code `[n, k]` with `k` original symbols extended to `n` codeword
symbols has **minimum distance** `d = n − k + 1`, meaning *any*
erasure pattern of fewer than `d` cells (out of `n`) is correctable,
but `d` cells in the wrong place can defeat decoding.

- The **1-D scheme** RS-encodes only the column direction, with
  parameters `[K + N, K]`, giving column-direction distance
  `d_c = N + 1`. Its global minimum distance is `d_c`: an adversary
  defeats reconstruction by erasing `d_c = N + 1` cells of any
  single column.
- The **2-D scheme** is the *tensor product* of a column RS code
  `[K + N, K]` (distance `d_c`) and a row RS code `[W + M, W]`
  (distance `d_r`). A standard result: tensor codes have minimum
  distance equal to the **product** of their component distances,
  `d_c · d_r`. The worst-case erasure pattern is a `d_c × d_r`
  rectangle of cells.

Concrete numbers at `K = W = 1000` and total encoded-to-data
expansion `4×` (so `10⁶` data cells, `4 · 10⁶` encoded cells):

| scheme | rate | minimum distance | adv. erasures tolerated | fraction of encoded |
|---|---|---|---|---|
| 2-D (paper) | `1/2` each direction (`N = K`, `M = W`) | `d_c · d_r ≈ K · W = 10⁶` | up to `≈ 10⁶` | `≈ 25 %` |
| 1-D (Fibre) | `1/4` column-direction (`N = 3K`) | `d_c ≈ 3K = 3 · 10³` | up to `≈ 3 · 10³` | `≈ 0.075 %` |

The 1-D scheme can be defeated by withholding ~330× fewer cells than
the 2-D scheme, all concentrated in a single column. Matching the
2-D erasure tolerance from a 1-D base would require a far lower rate
(much more parity), eating back most of the bandwidth saving from
dropping the second encoding direction.

#### Per-sample detection probability — favours 1-D

The soundness of the proximity test itself — the probability that a
malformed matrix passes a sampler's verification — splits into two
terms:

- **`F`-size term** `≈ 2 · n / |F|`, set by `|F|` alone. The same in
  both schemes (`≈ 2⁻¹²⁸` at Fibre's parameters).
- **Sampling-decay term** `(1 − δ)^{|S|}`, exponential in the number
  of samples `|S|`. Driven by the **relative distance** `δ` of the
  underlying code.

The relative distances differ:

| scheme | code | relative distance `δ` | per-sample decay |
|---|---|---|---|
| 2-D ZODA at rate `1/2` each direction | tensor RS | `δ_c · δ_r ≈ 1/4` | `(3/4)^{|S|}` |
| 1-D `rsema1d` at rate `1/2` | column RS only | `δ_c ≈ 1/2` | `(1/2)^{|S|}` |

Per random sample, the 1-D scheme catches cheating *faster* — fewer
samples are needed for the same soundness contribution from this
term. At target soundness `2⁻⁸⁰`: `|S| ≈ 193` for 2-D vs `|S| ≈ 80`
for 1-D at rate `1/2`, dropping further to `|S| ≈ 40` for 1-D at
rate `1/4`. A "sample" also means different things in the two
schemes: a 2-D sample is a row + column (`≈ 2 · m` cells); a
1-D sample is one row
(`≈ m` cells, plus the parity-row RLC overhead from the previous
subsection). The two effects compound rather than cancelling, so
**per byte of sampler bandwidth, 1-D is `10–20×` cheaper than 2-D
ZODA at the same soundness target**.

Worked example at `D = 1 GB`, `GF(2¹⁶)`, square layout, target
`2⁻⁸⁰`:

| scheme | per sample | `|S|` | per sampler |
|---|---|---|---|
| 2-D ZODA at rate `1/2` each direction | row + column ≈ `175 KB` | 193 | `≈ 36 MB` |
| 1-D `rsema1d` at rate `1/2` | one row ≈ `44 KB` | 80 | `≈ 3.6 MB` |
| 1-D `rsema1d` at rate `1/4` (matched total expansion) | one row ≈ `44 KB` | 40 | `≈ 1.8 MB` |

## Security argument

The 1-D scheme is essentially the original **Ligero proximity test**
([eprint 2017/872](https://eprint.iacr.org/2017/872)); the 2-D scheme
of the ZODA paper is its lift to a tensor code. Both rest on the same
four ingredients, and the 1-D ingredient list is a strict subset of
the 2-D one:

1. **Reed–Solomon distance bound** on the component code(s) — one
   code in 1-D, two in 2-D. This guarantees that a non-codeword row
   differs from any codeword in at least `d` positions, so cheating
   is detectable at enough sampled positions.
2. **Ligero proximity lemma**, via the **Schwartz–Zippel lemma** over
   `F`: if a row is not a codeword, then a uniformly random linear
   combination of rows (with coefficients drawn from `F`) fails the
   codeword test with probability `1 − 1 / |F| ≈ 1 − 2⁻¹²⁸` at
   Fibre's parameters. This is the source of Fibre's headline
   128-bit soundness.
3. **Merkle binding** from collision-resistance of the hash function:
   the prover is bound to the matrix it committed to and cannot later
   open a cell to a different value.
4. **Fiat–Shamir transform** in the **random-oracle model (ROM)**:
   the verifier's RLC challenge `ḡ_r̄` is derived deterministically
   by hashing the transcript so far (the row commitment plus the
   dimensions), turning the interactive proximity test into a
   non-interactive one.

The 2-D scheme adds, on top of these four, the **consistency relations**
binding the row and column encodings together — realised by the two published
proof vectors `(u, u')` and the single global cross-check tying both to one
`X̃` (the Appendix E tensor variation; there is **no third Merkle root** and
no per-cell intersection check in the paper's sampler) — extra structure, but
no qualitatively new cryptographic assumption.

## What is rsema1d?

`rsema1d` is Celestia's high-performance Go codec implementing the Fibre
data-availability primitives. Functionally it is a **1-D ZODA codec** (as
described above): it encodes vertically-extended data matrices and emits a
two-root commitment that lets samplers run the [Ligero-style proximity
test](https://eprint.iacr.org/2017/872) on a single random linear
combination of rows. The "1d" in the name distinguishes it from the
paper's 2-D tensor code; "rsema" reads as *Reed–Solomon erasure for matrix
arrays*.

The library wraps the [**Leopard**](https://github.com/catid/leopard) Reed–
Solomon codec for the underlying field arithmetic and RS encoding/decoding
over `GF(2¹⁶)`.

## Encoding details

### Data layout

The data matrix is `K × rowSize` bytes — `K` original rows of `rowSize`
bytes each — vertically extended to `(K + N)` rows by RS-encoding each
column of bytes across the rows under `GF(2¹⁶)` (Leopard). Each row holds
`rowSize` bytes interpreted as `rowSize / 2` `GF(2¹⁶)` symbols (each
symbol is 2 bytes).

Range constraints from `pkg/rsema1d/SPEC.md`:
- `1 ≤ K ≤ 2¹⁶` (original rows);
- `1 ≤ N ≤ 2¹⁶`, with `K + N ≤ 2¹⁶` (parity rows);
- `rowSize ≥ 64` bytes and a multiple of 64.

The Leopard codec stores symbols in **64-byte chunks** with a specific byte
interleaving: bytes 0–31 hold the low bytes of 32 `GF(2¹⁶)` symbols, bytes
32–63 hold the high bytes, so `Symbol_i = (byte[32+i] << 8) | byte[i]`. This
is an internal SIMD-friendly storage quirk; the abstract view is
`rowSize/2` symbols per row.

### Fiat–Shamir & the RLC challenge

The RLC challenge coefficients are derived deterministically from the row
commitment:

```
seed = SHA256(rowRoot ‖ LE32(K) ‖ LE32(N) ‖ LE32(rowSize))
for i in 0 .. numSymbols-1:
    coeffs[i] = HashToGF128( SHA256(seed ‖ LE32(i)) )
```

`HashToGF128` converts the 32-byte SHA-256 output into a `GF(2¹²⁸)` element
by taking bytes 0–15 as 8 little-endian `u16` values and XOR-ing the
corresponding pairs with bytes 16–31. The challenges live in `GF(2¹²⁸)`
(the 8-dim vector space over the data field `GF(2¹⁶)`); the RLC scalar
multiplication is componentwise.

**128-bit security** comes from the challenge field size: by the
Schwartz–Zippel lemma the adversary's success probability is bounded by
`1 / |GF(2¹²⁸)| = 2⁻¹²⁸`.

### Merkle tree

SHA-256 with **RFC 6962** domain separation (the Certificate Transparency
convention):

- Leaf: `SHA256(0x00 ‖ leafData)`
- Internal: `SHA256(0x01 ‖ left ‖ right)`

Padded to powers of 2: `K_padded = nextPow2(K)`, then
`total_padded = nextPow2(K_padded + N)`. Leaves below `K + N` are the
actual encoded rows; the rest are padding.

### Proof sizes (from `pkg/rsema1d/SPEC.md`)

- **Original-row proof**: `rowSize + O(log₂(K+N) · 32)` Merkle-path bytes,
  plus `log₂(K)` additional hash references.
- **Extended-row (parity) proof**: `rowSize + K · 16` bytes of RLC values
  + `O(log₂(K+N) · 32)` proof bytes.
- **Bulk download**: `K · rowSize + ≤ log₂(K+N) · 32` bytes total.

### Test vectors from SPEC.md

- `K = 4`, `N = 4`, `rowSize = 64`:
  `Commitment = 0xf57fdff87d54f71bc0c860808b046356c8d4850e67b923e08411208df08cb5ab`
- `K = 3`, `N = 9`, `rowSize = 256`:
  `Commitment = 0x0e0b5f2a0b8e9ef09fbd70256b4c346291450ef239fd98894d177b5f32c579ab`

## Operational parameters

### Blob size & dimensions

| | value |
|---|---|
| Max blob | **128 MiB** |
| Client default `K` | 4096 (`= 2¹²`) |
| Row size at the client | `ceil(blob_size / K)`, snapped to the constrained set `{64 B · 2ᵏ : k ≥ 0, ≤ 32 KiB}` |
| Total shares per commitment | 16384 (`= 2¹⁴`) at client default — the unit of validator share assignment |

### Validator attestation

Fibre "attestation" is signed approval from validators that they've
received and verified the data. Specifics:

- **Signature scheme:** ed25519.
- **What's signed:** a payment-promise digest binding the data commitment,
  blob size, namespace, timestamp, and validator-set height — wrapped with
  a domain tag `"fibre/pp:v1"`, ensuring a Fibre v1 signature cannot be
  replayed in any other context.

  ```
  SignBytes = SHA256( "fibre/pp:v1"
                    ‖ chain_id
                    ‖ signer_bytes              // 20-byte account address
                    ‖ namespace                 // 29-byte
                    ‖ blob_size_u32be
                    ‖ commitment                // 32-byte
                    ‖ fibre_blob_version_u32be
                    ‖ creation_timestamp_pb
                    ‖ valset_height_u64be )
  ```

- **Quorum requirement:** **`≥ 2/3` stake-weighted power AND `≥ 2/3`
  validator count** — both must hold, stricter than the usual
  stake-weighted-only rule.

### Storage and retention

- **Retention window:** 24 hours. Validator-operated Fibre Service Providers
  (FSPs) hold the data for that period, then prune.
- **Storage layout:** Badger v1 key-value store, keyed by
  `(commitment, valset_height)`; TTL buckets index expirations.
- **Throughput cap:** `50_485_760` B/s ≈ 50 MB/s, *imposed* per FSP
  (rate-limit, not an observation).

### Sampling and shard assignment

Shares are deterministically permuted by
`SHA256("share" ‖ commitment ‖ i)`; validators are permuted by
`SHA256("validator" ‖ commitment ‖ j)`. Each validator receives a
contiguous slice of the permuted shares (base/r scheme). This is
functionally analogous to Tezos's DAL committee shard assignment.

## Glossary

- **rsema1d** — Celestia's Go codec implementing the Fibre primitives.
  The "1d" signals **one-dimensional** (extension only in the row direction
  + one RLC vector, vs the paper's 2-D row × column tensor encoding).
- **share** — one unit of data assigned to a validator for storage and
  verification; the granularity at which Fibre splits a commitment across
  the validator set. In Fibre's client default, a commitment is split into
  `n = 16384` shares. The Tezos analog is the **shard** in the current
  DAL (a coset of RS evaluations of a slot's polynomial).
- **RLC (random linear combination)** — a single vector formed as
  `Σᵢ rᵢ · row_i`, with coefficients `rᵢ` drawn from an extension field.
  The Ligero proximity test idea: if a verifier can check that the
  committed RLC matches a random combination of *sampled* rows, then with
  high probability **all** rows are valid codewords of a single underlying
  matrix. Fibre publishes a Merkle commitment over this RLC vector as one
  of its two roots.
- **ed25519** — a deterministic, high-performance digital-signature scheme
  on the Edwards-25519 curve (RFC 8032); ≈ 128-bit security, ~128-byte
  signatures; standard for fast batched verification.
- **stake-weighted "power" vs validator "count"** — in a proof-of-stake
  set, each validator has a *stake-weighted voting power* and is also
  one member of a flat count. A "≥ 2/3 power" quorum means ≥ 2/3 of total
  stake; a "≥ 2/3 count" quorum means ≥ 2/3 of validators (regardless of
  stake). Fibre requires both, blocking either a small high-stake cabal
  or a large low-stake coalition from unilaterally attesting.
- **validator-set height (`valset_height`)** — the L1 block height that
  pins the validator set used for attestation; signatures are bound to a
  specific set, preventing replay across set changes.
- **signature domain tag** — a fixed string included inside the message
  being signed (here `"fibre/pp:v1"`). Forces signatures to be valid only
  in that exact protocol-and-version context — a Fibre-v1 payment-promise
  signature cannot be reused as a signature for anything else. Standard
  practice for protocol-specific signing.
- **throughput cap** — an *imposed* rate limit at the server (50 MB/s for
  Fibre), not a measurement. Purpose: protect the FSP from upload bursts
  / DoS, give predictable capacity planning.
- **retention window** — how long stored data lives before being pruned.
  Fibre keeps it for 24 h. **Tezos analog:** today's DAL nodes store
  shards through the attestation lag (after which unattested slots are
  dropped); the protocol-level skip-list cells of attested slots persist
  much longer (refutation-relevant). Roughly: Fibre's 24 h validator
  storage corresponds to Tezos's DAL-node shard retention; the
  refutation-grade slot identity in Tezos is kept in the skip list
  separately.
- **FSP (Fibre Service Provider)** — a validator-operated server hosting
  the Fibre data plane (storage + verification API). Fibre's economic
  model has clients pay FSPs directly via `MsgPayForFibre`; the
  registry module maps validators to their FSP addresses. No direct Tezos
  analog — closest is "a DAL-node-running baker," but the explicit
  payment plane has no Tezos equivalent.
- **`MsgPayForFibre`** — Cosmos-SDK message paying a validator for
  storing a blob; carries the data commitment, the signed payment promise,
  and the namespace. Included on-chain.
- **base/r scheme** — when splitting `n` items across `v` validators,
  give each either `⌊n/v⌋` or `⌈n/v⌉` consecutive items so the total still
  sums to `n`. The "base" `b = ⌊n/v⌋`; the remainder `r = n mod v`
  validators each get one extra item. Standard fair assignment.
- **RFC 6962 Merkle convention** — Certificate Transparency's Merkle-tree
  hashing scheme: leaves prefixed with `0x00`, internal nodes with `0x01`,
  preventing collision between a leaf and an internal node of the same
  width.
