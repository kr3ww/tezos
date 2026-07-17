# ZODA primer (for Tezos devs)

ZODA = **Z**ero-**O**verhead **D**ata **A**vailability.
Paper: [eprint 2025/034](https://eprint.iacr.org/2025/034), by Alex Evans,
Nicolas Mohnblatt, Guillermo Angeris (Bain Capital Crypto). Production
instantiation: Celestia's **Fibre**.

This page gives the intuition a Tezos dev needs. It does **not** reproduce the
proofs — for that, see [the resources](#resources-getting-familiar-without-the-paper)
at the bottom, then the paper.

## The problem: data-availability *sampling* (DAS)

A data-availability layer wants to convince light clients that a blob of data
*is fully available* (someone can reconstruct it) without any single client
downloading all of it. The standard recipe:

1. **Erasure-code** the data so that any large-enough fraction of the encoded
   symbols suffices to reconstruct the whole. (Reed–Solomon: encode `n` data
   symbols into `m > n` symbols; any `n` recover everything.)
2. Have clients **randomly sample** a few symbols. If symbols are missing, the
   data isn't fully available and sampling will (probabilistically) notice.

The hard part is **encoding correctness**. A malicious producer can publish a
*wrongly* encoded array: it looks fine to samplers, but no `n` symbols actually
decode to a consistent message. So DA schemes need a way to prove "this array is
a correct erasure encoding of *some* underlying data." The three classic
answers, and their costs:

| Approach | Mechanism | Cost / downside |
|---|---|---|
| **Fraud proofs** (Celestia today) | Full nodes re-encode and broadcast a compact fraud proof if they spot an error. | Whole network redundantly downloads + recomputes; honest-majority + synchrony assumptions. |
| **2D-KZG** (Ethereum DAS direction, *and Tezos DAL today*) | Polynomial commitment per row/column; an opening proof accompanies every sampled symbol. | Heavy proving; **every sample carries a proof** (network overhead); **trusted setup**; pairings ⇒ **not** post-quantum. |
| **FRI / hash-based proofs of proximity** | A succinct hash-based proof that the array is close to a codeword. | No trusted setup, PQ-plausible, **but** every light client redundantly downloads a large proof. |

**ZODA's pitch:** get the no-trusted-setup, PQ-plausible, low-prover-cost
benefits of the hash-based world, but with **zero incremental network
overhead** — because the sampled data *is* the proof.

## The construction (tensor code + one trick)

### 1. Tensor (2D Reed–Solomon) code — the part Celestia already has

Lay the message out as a matrix `X̃` (say `n × n`, square data). Encode it in
**both dimensions**:

- Encode every **column** with an RS generator `G` (left-multiply): `G · X̃`.
- Encode every **row** with an RS generator `G'` (right-multiply by `G'ᵀ`).

The result is the **extended data square** `Z = G · X̃ · G'ᵀ`, an `m × m`
matrix. At rate 1/2 in each direction, `m = 2n`, so `Z` is **4× the original
size** (256 MB of data → 1 GB square). Key structural fact:

> Every **row** of `Z` is an RS codeword, and every **column** of `Z` is an RS
> codeword. They must agree at every intersection cell.

A sampler who downloads a full row can check it's a valid RS codeword; ditto a
full column; and a row and a column that cross must report the same value at
their crossing.

**Reconstruction is an "or" between the two dimensions.** At rate ½, recovering
the data needs any **half of the rows _or_ any half of the columns** — not both.
Half the columns gives *every* row `n` of its `2n` cells, enough to RS-decode
every row (and symmetrically rows ↔ columns); so once the network has
collectively gathered half the lines in *either* dimension, plain RS decoding
recovers everything. (Tensor codes can also recover from mixed row/column
erasure patterns via iterative decoding; half-in-one-dimension is just the clean
sufficient threshold.)

### 2. The ZODA trick — make rows/columns *self-certifying*

The above alone doesn't stop a cheating encoder: it could craft a square where
local row/column checks pass but the square as a whole isn't a consistent tensor
encoding. ZODA fixes this with a **Fiat–Shamir'd proximity test**.  The specific
idea it borrows from **[Ligero](https://eprint.iacr.org/2022/1608)** is how to
proximity-test a whole *interleaved* code cheaply: rather than verify that every
row is a codeword, take a single *random linear combination* of the data rows
(and, symmetrically, the columns) and test only that — if the square is a
genuine codeword the combination is itself an RS codeword, and a cheating square
fails the check with overwhelming probability. One folded line stands in for all
of them.

The variation we use — the paper's **Appendix E "tensor variation"** — packages
this as **two short proof vectors**:

1. **Encode both dimensions** → `Z = G·X̃·G'ᵀ`, entirely over the base field
   (4×, no expansion).
2. **Merkle-commit** the rows of `Z` and the columns of `Z` — two roots, no
   trusted setup.
3. **Derive randomness** from those two commitments (hash both roots → two
   random vectors, drawn from a large extension field `E`).
4. Publish the two **random-linear-combination folds** of the data under that
   randomness — the *proof vectors*. They are line-sized: negligible next to
   the data.

Because the randomness is fixed by commitments the encoder made *before* that
randomness was derived from them, the encoder cannot adapt the square (or the
folds) to dodge the checks. (The paper's main-line §3 construction folds the same randomness into a
*diagonal scaling inside* the encoding rather than publishing it; Appendix E
keeps the square in the base field and pays a negligible two-vector overhead
instead. The three instantiations are compared under "Precise construction"
below.)

The upshot (the paper's theorem, stated informally):

> If a sampled row/column passes its checks, then with high probability **(a)**
> `Z` is close to the encoding of a *unique* underlying `X̃`, and **(b)** the
> verified rows/columns are genuine symbols of that unique codeword.

So verification and reconstruction use **the same bytes**. "Nearly every bit a
node downloads as part of the correctness proof is also useful for
reconstruction" — that's the "zero overhead."

### 3. What a verifier actually does

Download some random **full rows** and **full columns** of `Z` (plus the Merkle
paths binding them to the two published roots) and the two short **proof
vectors**, then:

- re-derive the random challenge vectors from the two roots and check each
  sampled line **folds consistently with the published proof vectors** (the
  Ligero proximity test);
- check the two proof vectors **agree with each other** — one global
  cross-check tying the row commitment and the column commitment to the same
  data (detailed under "Sampling soundness" below).

(Per-line codeword checks and row/column intersection comparisons are **not**
part of the verification path: they're absent from the paper's sampler and
contribute nothing to the soundness bound — see the ⚠️ note under "Sampling
soundness". They survive only as test-suite invariants on `encode`.)

Soundness error shrinks with the number of rows/columns checked; the paper notes
running at cryptographic soundness (e.g. `2⁻⁸⁰`–`2⁻¹⁰⁰`) is practical.

**Verification is "rows _and_ columns"** — both, every time: the soundness
bound has one sampling term per dimension, so both need real sample counts,
and the proof-vector cross-check is what binds the two dimensions to one
data matrix. Don't conflate this with the **reconstruction** threshold above,
which is an "or". The two answer different questions: you *verify* with a few
rows **and** a few columns; the network can *reconstruct* once half the lines
in *either* dimension exist.

## Why this matters for the "PQ" goal

- **No trusted setup.** Commitments are Merkle roots, not KZG. (Today's Tezos
  DAL ships an ~800 MB Zcash powers-of-tau SRS — that disappears.)
- **No pairings / elliptic curves in the soundness path** ⇒ **plausibly
  post-quantum** (security rests on the hash / random oracle and RS distance,
  not on discrete log). The paper hedges to "plausibly" — the PQ analysis is
  young; treat it as a design goal, not a settled guarantee.
- **Concretely fast encoder.** Roughly the cost of the tensor encoding alone;
  the two proof vectors add only a small constant factor (see "Precise
  construction" → encoder cost of the proof vectors).

## Caveats / things that are genuinely different

- **Minimum sample is a whole line.** You fetch full rows/columns (one line =
  `m = 2·sqrt(D/b)` cells, where `D` = data bytes and `b` = bytes/cell), not
  arbitrary single symbols. Per-sampler bandwidth scales as `sqrt(D·b)`, so as a
  *fraction of the data* it's `O(1/sqrt(D))` — shrinking as `D` grows. See
  "Sizing & per-sampler bandwidth" below and
  [new-dal-parameters.md](new-dal-parameters.md) §2. The line-sized granularity
  reshapes the network model (vs. today's small-shard model — see
  [zoda-vs-current-dal.md](zoda-vs-current-dal.md)).
- **Bigger redesign than swapping the commitment scheme.** This is a 2D
  tensor / row-column world, not a 1D polynomial-commitment world. Sampling,
  topics, and attestation accounting all move from "shards" to "rows/columns."
- **Field choice changes.** ZODA-style schemes use a *small* field (e.g. a
  31-bit prime field, 4 B/element) for the data rather than the 255-bit BLS
  scalar field today's KZG needs, with a large **extension field `E`** for the
  proof vectors and Fiat–Shamir challenges only. This drives the concrete
  sizing math below. (Our concrete picks: [design.md](design.md) §5.)

## Resources (getting familiar without the paper)

Lightest → heaviest:

1. **[ZODA: An Explainer — Bain Capital Crypto](https://baincapitalcrypto.com/zoda-explainer/)**
   — *start here.* Authors' prose-first writeup; the square, the
   proximity-test trick (uses the §3 main-construction **diagonal** as its
   running example — we use the Appendix E variation, which trades the
   diagonal for two short proof vectors but follows the same Ligero idea),
   why samples self-prove, and an explicit comparison to fraud proofs / 2D-KZG
   / FRI.
2. **[ZK Podcast #349 — "ZODA & The Accidental Computer"](https://zeroknowledge.fm/podcast/349/)**
   — interview with the authors; good for passive intuition.
3. **[Cumulo — ZODA for Celestia Scaling (Medium)](https://medium.com/cumulo-pro/zoda-zero-overhead-data-availability-for-celestia-scaling-4cea2e9a9d63)**
   — third-party; the clean 4-step encoding walkthrough.
4. **[Celestia Forum — "Using ZODA in Celestia"](https://forum.celestia.org/t/using-zoda-in-celestia/1863)**
   — practitioners on integration trade-offs.
5. **[Celestia Fibre spec](https://github.com/celestiaorg/celestia-app/blob/main/specs/src/fibre.md)**
   (and `fibre_encoding.md`) — a real, opinionated engineering instantiation
   (4096-row squares, RSEMA1d rows, namespaced metadata). Read as "one way to
   ship it," not as the paper.
6. **Background:** Celestia's original **2D Reed–Solomon DAS** (ZODA is a tweak
   on it) and **[Ligero](https://eprint.iacr.org/2022/1608)**'s tensor-code
   *proximity test* (source of the row/column-consistency check and the
   randomization).
7. **[The paper](https://eprint.iacr.org/2025/034)** — last; the matrices and
   the soundness argument read easily once the above clicks.

## Precise construction and soundness (the tensor variation, paper Appendix E)

**Three instantiations, not one.** The paper gives three ways to instantiate
ZODA; they trade off field size against expansion:

| | mechanism | expansion | proximity error |
|---|---|---|---|
| **§3 — main construction** | random diagonal `D_r̄` folded *into* the encoding (`Z = G·X̃·D_r̄·G'ᵀ`) | 4× | `p' ≤ 2n/\|F\|` — over the **base** field; needs a large `F` (the paper's instance uses `\|F\| = 2¹²⁸`) |
| **§5 — field-extension variant** | lift the row-encoding into a large extension `E` | **12×** (square lands in `E`) | small, but the paper notes this "does not result in a zero-overhead protocol" — **rejected** |
| **Appendix E — tensor variation** | square stays base-field; randomness carried in **two short `E` vectors** | 4× | `p' ≤ 2n/\|E\|` — over the **extension** field |

For a *small* base field (say, 31-bit), §3 doesn't give enough soundness and §5
isn't zero-overhead — **Appendix E is the only one that delivers both**, which
is why we use it and describe it here. The rest of this section is Appendix E.

**Notation.** Throughout this section:

- `F` — the **base** field over which `X̃`, the codewords, and the whole
  encoded square live; a small field of prime order `p` (e.g. a 31-bit prime).
- `E ⊇ F` — a large **extension** field carrying the Fiat–Shamir challenges
  and the proof vectors *only* (the data never leaves `F`), chosen large enough
  that `2n/|E|` is cryptographically negligible (e.g. a degree-5 extension of a
  31-bit `F`, giving `|E| ≈ 2¹⁵⁵`).
- `X̃ ∈ F^(n×n')` — the **data** matrix; `n`, `n'` are its row and column
  counts.
- `G ∈ F^(m×n)`, `G' ∈ F^(m'×n')` — the systematic Reed–Solomon generator
  matrices. `m`, `m'` are the **encoded** side lengths. At code rate ρ,
  `m = n/ρ` and `m' = n'/ρ`; at the standard ρ = ½, `m = 2n` and `m' = 2n'`.
  Both are **public constants of the code**, fully determined by the
  parameters `(F, n, m)` / `(F, n', m')` — no randomness, no setup. In
  practice they are never materialized as matrices: the systematic RS encode
  is the FFT **low-degree extension** (evaluate, on the size-`m` domain, the
  degree-`<n` polynomial whose evaluations on the size-`n` subdomain are the
  data).
- `d`, `d'` — the minimum distances of `G`, `G'`. For an `[m, n]`
  Reed–Solomon code, `d = m − n + 1`.
- `⟨x, y⟩` — the **inner product** `Σᵢ xᵢ·yᵢ` of two equal-length vectors
  (here over `E`). The per-line fold-checks and the global cross-check below
  are all inner products.

**Construction — base-field square, two proof vectors.** The encoded square is
the plain tensor code

```
Z = G · X̃ · G'ᵀ ∈ F^{m×m'}
```

**entirely over the base field `F`** — no diagonal, no extension, 4× expansion.
Every **row** of `Z` is a `G'`-codeword (length `m'`); every **column** is a
`G`-codeword (length `m`); and because both `G`, `G'` are systematic, the
top-left `n×n'` block is `X̃` **verbatim**. Encoder steps:

1. Compute `Z = G · X̃ · G'ᵀ`.
2. Merkle-commit the **rows** of `Z` → root **`row_root`**, and the
   **columns** of `Z` → root **`col_root`**. (Two commitments to the *same*
   square sliced two ways, so a full row or a full column each opens with a
   single Merkle path.)
3. Derive two challenge vectors by Fiat–Shamir from **both** roots:
   `r̄ ∈ E^{m'}` and `r̄' ∈ E^{m}` (see next paragraph).
4. Compute the two **proof vectors** — random-linear-combination folds of the
   data, one per axis, over `E`:
   ```
   u  = (X̃ · G'ᵀ) · r̄    ∈ E^n      (fold the n row-encoded data rows)
   u' = (G · X̃)ᵀ · r̄'    ∈ E^{n'}   (fold the n' column-encoded data columns)
   ```
   The proof of correct encoding is the pair `(u, u')`. Each is short —
   `O(n)` / `O(n')` elements of `E`, i.e. line-sized — so shipping it is
   negligible next to the data.

The object a verifier receives, the **`ZodaCommitment`**, is exactly
`(row_root, col_root, u, u')` — **two Merkle roots + two proof vectors**. There
is no third (`Z`-)root and no baked-in diagonal; all the proximity-test
randomness lives in `(u, u')`.

**Fiat–Shamir, concretely.** Step 3 replaces interactive verifier coin-flips
with a deterministic derivation: hash **both** roots and stretch the output
into two vectors of **extension-field** elements,

```
(r̄, r̄') = expand(H(row_root ‖ col_root))     with  r̄ ∈ E^{m'},  r̄' ∈ E^{m}
```

The expansion is a standard hash-to-field construction:

- **`H` — a cryptographic hash.** To turn one fixed-size digest into the long
  pseudo-random stream the two challenge vectors need, use an
  *extendable-output function* (XOF) — a hash whose output can be read out to
  any length (e.g. SHAKE, BLAKE3) — or run a fixed-output hash in counter mode,
  `H(seed ‖ 0), H(seed ‖ 1), …`. (Which hash: [design.md](design.md) §5.)
- **Extension-field decoding by
  [rejection sampling](https://en.wikipedia.org/wiki/Rejection_sampling):**
  each element of `E` is `deg(E)` base-field coordinates; for the prime base
  field of order `p`, raw bytes are reduced into `[0, p)` by rejection
  sampling (read the next chunk on overflow).

Soundness comes from the **ordering**: the encoder must publish both roots
*before* it can compute `(r̄, r̄')`, so it cannot adapt the data — or the folds
`(u, u')` — to dodge the test; inverting the hash would be required. Anyone
holding the two roots re-derives `(r̄, r̄')` the same way.

Both `G` and `G'` must be **systematic** — i.e. `X̃` appears verbatim in the
encoded square, so only the non-redundant cells need to be sent. This is a
*data-availability* requirement, **not** a soundness one: the unique-decoding
proof uses only that `G`, `G'` are injective RS codes of distance `d`, `d'`
(see [appendix-e-soundness.md](appendix-e-soundness.md) §4 step (iii)), so a
non-systematic code would be equally sound — it would just force RS decoding
on every data read and lose the verbatim quadrant below.

**The data quadrant of `Z` is `X̃` verbatim.** With both `G`, `G'` systematic
and *no* diagonal anywhere, the top-left `n×n'` block of `Z` is `X̃` itself,
unscaled. (A clean win of the tensor variation: the §3 main construction scales
that quadrant by `diag(ḡ_r̄)`, forcing any data reader to invert the diagonal —
Appendix E has nothing to invert.) So *page openings* (see
[design.md](design.md) §2) are a plain Merkle inclusion of `X̃` cells against
either root, with no field gymnastics.

**Sampling soundness.** A **sampler** picks two random index sets — `S ⊆
{1..m}` rows of `Z` and `S' ⊆ {1..m'}` columns of `Z` (over the *codeword*
range, not just the data range `{1..n}`). It downloads those `|S|` rows and
`|S'|` columns (each a single Merkle path) plus the two proof vectors
`(u, u')`, re-derives `(r̄, r̄')` from the roots, and checks (paper,
Appendix E sampling algorithm, steps 6–8):

- each sampled **row** folds consistently with `u`: `⟨zᵢ, r̄⟩ = (G u)ᵢ`;
  each sampled **column** likewise with `u'` — the per-line Ligero
  fold-checks;
- one global **cross-check**, `⟨r̄', G u⟩ = ⟨r̄, G' u'⟩`, tying the row
  commitment and the column commitment to the **same** `X̃` (both sides
  equal `r̄'ᵀ·G·X̃·G'ᵀ·r̄` for an honest encoder). Unlike the per-line
  fold-checks, this one is **independent of the sampled sets `S`, `S'`** — it
  touches no line of `Z`, so every sampler computes the identical check once
  per slot (which is why its `2/|E|` error term carries no `|S|` exponent in
  the bound below).

ℹ️ **The cross-check, concretely.** Its inputs are all public — no lines of
`Z` are needed: the two proof vectors `u ∈ E^n`, `u' ∈ E^{n'}` (off-chain
message, pinned by the on-chain digest), the two roots (on-chain), and the
public RS encoders `G`, `G'`. Compute:

1. `(r̄, r̄') = expand(H(row_root ‖ col_root))` — re-derive the challenges,
   `r̄ ∈ E^{m'}`, `r̄' ∈ E^m`;
2. `G·u ∈ E^m` — RS-extend `u` from `n` to `m` entries (one NTT over `E`),
   i.e. treat `u` as a data column and encode it; likewise `G'·u' ∈ E^{m'}`;
3. accept iff the two scalars `⟨r̄', G·u⟩ = Σᵢ r̄'ᵢ·(Gu)ᵢ` and
   `⟨r̄, G'·u'⟩ = Σⱼ r̄ⱼ·(G'u')ⱼ` are equal.

*Why it works:* honestly, `u = X̃·G'ᵀ·r̄`, so `G·u = G·X̃·G'ᵀ·r̄ = Z·r̄` —
the whole square folded along its rows. Dotting with `r̄'` folds the result
along the other dimension: `⟨r̄', G·u⟩ = r̄'ᵀ·Z·r̄`, the square compressed to
a single scalar. The right-hand side computes the *same* scalar folding in
the opposite order (`G'·u' = Zᵀ·r̄'`). If the row commitment and the column
commitment derive from *different* squares, the two scalars agree only with
probability `2/|E|` over the challenges. *Cost:* two length-`m` NTTs + two
dot products, once per slot. *Bonus:* the attester needs `G·u` and `G'·u'`
anyway — entry `i` of `G·u` is exactly the value row `i` must fold to in the
per-line check (and likewise per column), so the cross-check's encodes are
shared with the fold-checks, not extra work.

A malformed `Z` is nevertheless accepted with probability bounded by
(paper, Appendix E "Unique decoding"; full derivation, with the `F → E`
substitution threaded through, in
[appendix-e-soundness.md](appendix-e-soundness.md))

```
(1 − q/m)^|S| + (1 − q'/m')^|S'| + 2p' + 2/|E|
```

- `(1 − q/m)^|S|`, `(1 − q'/m')^|S'|` — the per-dimension **sampling-term**
  errors, exponential in the number of *lines* sampled in each dimension
  (they union-bound two separate events, so they need both dimensions
  sampled, but **not** `S` and `S'` independent). Here `q ≤ d/2` is the
  **proximity parameter** (`d` the code distance, see Notation). At rate
  ρ = ½ with `q = n/2`, `m = 2n`, each term is `(3/4)^|S|`; for a target
  soundness error `p_err` you need
  `|S| = ⌈log(p_err) / log((1+ρ)/2)⌉` samples per dimension. Concretely
  (ρ = ½): **|S| = 17, 51, 193** for `p_err = 2⁻⁷, 2⁻²⁰, 2⁻⁸⁰`.
- `p' ≤ m/|E| = 2n/|E|` — the **proximity-term** error from the FS challenge
  (paper eq. (7), RS regime), independent of `|S|` and set by the
  *extension*-field size; it appears once per dimension. The `2/|E|` is the
  matrix zero check binding the cross-check. With a degree-5 extension of a
  31-bit field (`|E| ≈ 2¹⁵⁵`), even `n = 2²⁴` gives
  `p' ≈ 2⁻¹³⁰` — comfortably past `2⁻⁸⁰`/`2⁻¹⁰⁰`. **This is the whole point of
  the tensor variation:** `p'` is over `E`, not the small base field `F`
  (contrast the §3 row in the table above).

⚠️ Note what the sampler does **not** check: no per-cell row/column
**intersection** comparison and no per-line codewordness — cross-consistency
of the two commitments comes entirely from the folds + the global
cross-check. (Vanilla ZODA's sampler does check intersections, but against
its *third* commitment `Z`, which the tensor variation doesn't have.) Since
they contribute nothing to the bound, we **omit both from the verification
path** and keep them only as test-suite invariants on `encode` (every line a
codeword; all crossings agree) — useful for catching NTT/packing bugs in our
own glue. Likewise, vanilla ZODA's "`|S'| = 1` column suffices"
remark (paper §3.2.2) does **not** carry over: in the tensor variation the
column term `(1 − q'/m')^|S'|` stands on its own, so both dimensions need
real sample counts.

For **reconstruction** of `X̃` you need either `|S| > m − d` rows or
`|S'| > m' − d'` columns (≈ ≥ half — the "or" of
[zoda-vs-current-dal.md](zoda-vs-current-dal.md)).

ℹ️ **Why the challenge must live in `E` — and why the naïve route is a trap.**
Since `p' ≤ 2n/|E|` doesn't shrink with sampling, a 31-bit base field *alone*
yields only ~`log₂(|F|/2n)` bits — nowhere near `2⁻⁸⁰`, so the challenge must
be drawn from a large extension `E`. The naïve route — keep the §3 diagonal but
make it `E`-valued — pushes the whole encoded square into `E` and inflates it
by `deg(E)` (exactly the §5 variant's **12×** blow-up). Appendix E sidesteps
the trap: `Z` stays base-field and `E` is confined to the two short proof
vectors — full soundness, no expansion.

**What an attester verifies (the proximity test).** Given the `ZodaCommitment`
`(row_root, col_root, u, u')` and an assigned sample `S ⊆ {1..m}`,
`S' ⊆ {1..m'}`:

1. **Merkle paths** — verify each fetched row of `Z` against `row_root` and
   each fetched column against `col_root` (one path per line).
2. **Re-derive the FS challenges** `(r̄, r̄') = expand(H(row_root ‖ col_root))`
   locally.
3. **Proof-vector consistency** — fold each sampled row with `r̄` and match
   it against `(G u)` at that index, each sampled column likewise against
   `(G' u')`, and check the global cross-check `⟨r̄', G u⟩ = ⟨r̄, G' u'⟩`.
   These Ligero folds are what upgrade "locally consistent" to "globally a
   unique tensor codeword" — they carry the soundness bound above.

That's all: per-line codeword and intersection checks are deliberately
**omitted** (no soundness contribution — the ⚠️ note above); they live on
only as test-suite invariants.

If the checks pass the attester signs (with error `≤ p + p'` the slot is
uniquely decodable to a single `X̃`).

**Encoder cost of the proof vectors.** Building `(u, u')` is the only encoder
work beyond the tensor encoding itself, and it is cheap. Two pieces:

- **Forming each fold** is a dot product of the data against the challenge
  vector `r̄` (resp. `r̄'`): a sum of `F`-data weighted by `E`-elements. Each
  such `E`-multiplication is a few base-field multiplications; there are
  `O(n·m')` of them, linear in the square's area.
- **Encoding each fold** as a Reed–Solomon codeword. RS encoding is done with a
  *number-theoretic transform* (NTT) — the finite-field analogue of the FFT: it
  evaluates a degree-`<n` polynomial at the `m` codeword positions in
  `O(m log m)` time, and it is the workhorse that makes RS encoding fast. The
  square `Z` is itself built by NTTs (down every column, then across every
  row); the two proof vectors just add a couple more NTTs.

Both pieces are (quasi-)linear and small next to encoding the full `m×m'`
square, so the proof vectors cost only a modest constant factor on top of the
plain tensor encoding (concrete benchmarks: [design.md](design.md) §5).

**Sizing & per-sampler bandwidth — what the data size fixes.** Let

- `D` = the **data size** in bytes (the analog of today's `slot_size`),
- `b` = bytes per field element of `F` (e.g. a 31-bit field → 4 B, BLS scalar → 32 B).

The data matrix `X̃` carries `D / b` field elements. For a square data layout
(`n = n'`), `n = sqrt(D/b)`; at rate ρ = ½ the extended-square side is
`m = 2n = 2·sqrt(D/b)`, and the encoded square has `m² = 4·D/b` cells (`= 4D`
bytes). One line is `m` cells = `m·b = 2·sqrt(D·b)` bytes. So **per-sampler
bandwidth** (`|S|` lines per dimension × 2 dimensions) is `≈ 4·|S|·sqrt(D·b)`
bytes — growing only as `sqrt(D)` while data grows as `D`, hence bigger `D`
amortizes per sampler.

Worked at `D = 1 GB`, `|S| = 193` (for `2⁻⁸⁰` at rate ½):

| Field | `b` | encoded side `m` | line | sampler (rows + cols) |
| --- | --- | --- | --- | --- |
| small 31-bit field | 4 B | 32K | 128 KB | ≈ 49 MB |
| BLS-381 scalar (today's KZG) | 32 B | ≈ 12K | ≈ 370 KB | ≈ 143 MB |

Per-sampler scales as `sqrt(D·b)`: at fixed `D`, **smaller cells win** on
bandwidth — a 4 B/cell field is ≈ 3× lighter per sampler than today's 32 B BLS
scalar. (The two proof vectors `(u, u')` add only `O(n·deg(E))` bytes, a few
extra lines' worth — negligible in this budget.)

**Cell = one field element.** Reed–Solomon encodes vectors of field elements;
there is no "half a cell." So `b` is locked to the field-element byte width, and
`D = n·n'·b` ties data size, matrix area, and cell size — leaving **two degrees
of freedom** across `(D, F, n)`. Practical patterns:

- **Fix `(F, n)`, read off `D`.** Most common in practice: NTT-based RS wants
  `n` code-friendly — typically a **power of two**. Pick `n`, and `D = n²·b`
  is the slot size.
- **Fix `(D, F)`, derive `n`** (rounded up to the nearest code-friendly value,
  with padding inside `X̃`). Use when the deployment target dictates the slot
  size.

Square aspect (`n = n'`) is standard — it minimises line length for fixed area.
**Subtlety on bytes:** `b` here is *storage* bytes — a 31-bit field stores in
4 B with the top bit unused; the BLS-381 scalar stores in 32 B with ~31 usable,
which today's DAL exploits via `polynomial_from_slot` (31 useful bytes per
scalar). The relations above are in storage bytes.

Concrete field and slot-size / cadence choices live in [design.md](design.md)
§5 and [new-dal-parameters.md](new-dal-parameters.md) §1 (parameter mapping) and §5 (the decision).
