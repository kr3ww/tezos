# Appendix E soundness — a self-contained write-up

**Purpose.** The ZODA paper ([eprint 2025/034](https://eprint.iacr.org/2025/034))
proves its soundness guarantees in full for the **§3 main construction** (the
one with a random diagonal baked into the encoding). The variant we actually
use — the **Appendix E "tensor variation"** (base-field square + two proof
vectors; see [zoda-primer.md](zoda-primer.md) "Precise construction" and
[design.md](design.md) §1) — *is* proved in the paper, but tersely: its
unique-decoding and adversarial-decoding proofs are given as *"very similar to
§3.2.2, applied twice"* and reduce to two imported lemmas.

This note expands that sketch into a full argument, threads the
**base-field → extension-field (`F → E`)** substitution our instantiation
relies on through every probability term, and lists the hypotheses our
concrete code must satisfy. The goal is an artifact a reviewer can check
**without re-reading the paper**, and a precise statement of *where* the
paper is terse (so we know what we are trusting).

**Bottom line up front.** There is no missing proof to invent: Appendix E
states and derives exactly the bound we use. The work here is *expand and
verify*, and the only genuinely new ingredient relative to §3 — the **step-8
cross-check** and the linear-algebra extraction of a common `X̃` — checks out.
The `F → E` substitution is **licensed by the paper itself** (Appendix E says
the challenge vectors "may be drawn ... from any field extension `F' ⊇ F`")
and by the field-genericity of the two imported lemmas.

---

## 1. Notation and parameters

| symbol | meaning | our instantiation |
|---|---|---|
| `F` | base field; data, codewords, and the square `Z` live here | KoalaBear, `p = 2³¹ − 2²⁴ + 1`, `\|F\| ≈ 2³¹`, 4 B/elt |
| `E ⊇ F` | extension field; carries the FS challenges and proof vectors **only** | degree-5, `\|E\| = p⁵ ≈ 2¹⁵⁵` |
| `X̃ ∈ F^{n×n'}` | the data matrix | square, `n = n'`, power of two |
| `G ∈ F^{m×n}`, `G' ∈ F^{m'×n'}` | systematic RS generators (public, no setup) | rate ρ = ½ ⇒ `m = 2n`, `m' = 2n'` |
| `d = m−n+1`, `d' = m'−n'+1` | minimum distances of `G`, `G'` (RS is MDS) | `d = n+1`, `d' = n'+1` |
| `q ≤ d/2`, `q' ≤ d'/2` | proximity parameters | `q ≈ n/2` |
| `S ⊆ {1..m}`, `S' ⊆ {1..m'}` | sampled row / column index sets | `\|S\| = \|S'\|` per the attestation budget |
| `⟨x, y⟩` | inner product `Σᵢ xᵢ·yᵢ` of two equal-length vectors (here over `E`) | — |

The encoded square is the **plain tensor code, entirely over `F`**:

```
Z = G · X̃ · G'ᵀ  ∈ F^{m×m'}        (4× expansion; no diagonal, no extension)
```

Every row of `Z` is a `G'`-codeword (length `m'`); every column is a
`G`-codeword (length `m`); systematic ⇒ the top-left `n×n'` block is `X̃`
verbatim.

> **`‖·‖` is Hamming weight / distance.** `‖A‖` counts nonzero columns (the
> paper's column-wise convention); `‖A − B‖ < q` means `A` and `B` differ in
> fewer than `q` columns. "`A` is `q`-close to the code `R(G)`" means some
> codeword matrix agrees with `A` on all but `< q` columns.

---

## 2. The construction (Appendix E)

**Encoder.**

1. Compute `Z = G·X̃·G'ᵀ`.
2. Merkle-commit the **rows** of `Z` → `row_root`; separately Merkle-commit
   the **columns** of `Z` → `col_root`.
3. Derive two challenge vectors by Fiat–Shamir from **both** roots,
   **drawn from `E`** (this is the licensed extension — §6):
   ```
   (r̄, r̄') = expand(H(row_root ‖ col_root)),   r̄ ∈ E^{m'},  r̄' ∈ E^m
   ```
4. Compute and publish the two **proof vectors** (the paper's `z_r`, `z'_{r'}`):
   ```
   u  = X̃·G'ᵀ·r̄   ∈ E^n      (≡ paper z_r)
   u' = (G·X̃)ᵀ·r̄' = X̃ᵀ·Gᵀ·r̄'  ∈ E^{n'}   (≡ paper z'_{r'})
   ```

The verifier object is `(row_root, col_root, u, u')` — two roots + two
line-sized folds. (On-chain/off-chain split: [design.md](design.md) §1.)

**Two views of one square.** The proofs reason about two *a priori
independent* matrices, one per commitment:

- `W` — the matrix whose **rows** are bound by `row_root`. Honest: `W = Z`
  (`m×m'`).
- `Y` — the matrix whose **columns** are bound by `col_root`. Honest:
  `Yᵀ = Z`, i.e. `Y = Zᵀ` (`m'×m`).

Honestly `W = Yᵀ`, but a cheating encoder may commit `row_root` and `col_root`
to *different* squares. Establishing that they nonetheless pin a **common**
`X̃` is the whole job of the cross-check (step 8).

**Sampler's checks.** Given `(row_root, col_root, u, u')`, sample
`S ⊆ {1..m}`, `S' ⊆ {1..m'}`, fetch the `S` rows of `W` (`W_S`, paths to
`row_root`) and the `S'` columns of `Y` (`(Yᵀ)_{S'}`, paths to `col_root`),
re-derive `(r̄, r̄')`, then check:

```
(6)  W_S · r̄  = G_S · u             per-row Ligero fold        [for each i ∈ S]
(7)  (Yᵀ)_{S'} · r̄' = G'_{S'} · u'  per-column Ligero fold     [for each j ∈ S']
(8)  ⟨r̄', G·u⟩ = ⟨r̄, G'·u'⟩         the global cross-check
```

(Numbered to match the paper's Appendix E sampling steps. **No per-line
codeword or row/column-intersection check** appears — those contribute
nothing to the bound; see [zoda-primer.md](zoda-primer.md) "Sampling
soundness" ⚠️. Note that **(8) is independent of the samples `S`, `S'`**: its
inputs are only `r̄, r̄', u, u'` and the public `G, G'` — no line of `W` or
`Y` — so it is a single global check evaluated once per slot, whereas (6)/(7)
are per-sampled-line. Correspondingly its error term `2/|E|` in §4 carries no
`|S|`/`|S'|` exponent.)

---

## 3. Imported lemmas

Both are proved/cited in the paper outside Appendix E, and — the key point for
us — **both are stated over an arbitrary field**: the error scales as
`1/|field from which the random combination is drawn|`. That is exactly what
lets §6 substitute `E` for `F`.

**Lemma A (subspace-distance / proximity check — §2.2, eq. (5) general, eq.
(7) RS).** Let `G` have distance `d`, `q ≤ d/2` (RS regime), and let `ḡ` be a
uniformly random vector over a field `K` (the Hadamard code over `K`). Then

```
‖X·ḡ − R(G)‖ < q   ⟹_{p'}   ∃ X̃ : ‖X − G·X̃‖ < q,      p' ≤ m/|K|     (RS, eq. 7)
```

i.e. if a *single* random `K`-combination of the columns of `X` lands near the
code, then `X` itself is column-wise near the code, except with probability
`p' ≤ m/|K|`. (General codes, eq. (5): `p' ≤ q/|K| ≤ d/(3|K|)`.) This is the
Ligero proximity test [AHIV17]; the RS `q ≤ d/2` regime is [BCI⁺23]/[DG24].

**Lemma B ((adversarial) zero check — Appendix A).** For the Hadamard code
over `K` (random vector uniform in `K^ℓ`),

```
(M·ḡ) = 0   ⟹_{1/|K|}   M = 0
```

and a *matrix* version: for random `ḡ ∈ K^{ℓ}`, `ḡ' ∈ K^{ℓ'}`,

```
ḡ'ᵀ·M·ḡ = 0   ⟹_{2/|K|}   M = 0.
```

(The `2/|K|` is a union bound over the two independent random vectors.)

The **sampling terms** `(1 − q/m)^{|S|}`, `(1 − q'/m')^{|S'|}` are a third,
elementary ingredient (the sparsity check, §3.2.2 eq. (4)): a non-codeword
differs from the code in `≥ d` positions, so a size-`|S|` random row sample
misses all the discrepancies with probability `≤ (1 − q/m)^{|S|}`. **These are
over the row/column sampling randomness `S`, `S'` — not over the field — so
they are untouched by the `F → E` substitution.**

---

## 4. Unique-decoding theorem (full proof)

> **Theorem (Appendix E, unique decoding).** If the sampler's checks (6)–(8)
> pass, then there exists a **unique** `X̃ ∈ F^{n×n'}` such that both `W` and
> `Yᵀ` are `q`-close to the tensor encoding `G·X̃·G'ᵀ`, except with probability
> ```
> (1 − q/m)^{|S|} + (1 − q'/m')^{|S'|} + 2p' + 2/|E|.
> ```

**Proof.** Three steps: (i) apply Lemma A to each commitment; (ii) bind the
two via the cross-check using Lemma B; (iii) linear algebra to extract a
common `X̃`.

**(i) Per-commitment proximity (Lemma A, twice).**
Check (6) is the hypothesis of Lemma A for `X := W`, random combination
`r̄ ∈ E^{m'}`. So there is a unique `W̃ ∈ F^{n×m'}` with

```
‖W − G·W̃‖ < q,        except w.p.  (1 − q/m)^{|S|} + p'.        (20a)
```

(The `(1 − q/m)^{|S|}` is the sampling term — check (6) only holds at the `|S|`
sampled rows, and Lemma A's hypothesis is about *all* rows; the gap is the
sparsity check. The `p'` is Lemma A's proximity error.) Symmetrically, check
(7) gives a unique `Ỹ ∈ F^{n'×m}` with

```
‖Yᵀ − G'·Ỹ‖ < q',     except w.p.  (1 − q'/m')^{|S'|} + p'.     (20b)
```

A direct consequence of Lemma A's conclusion (the "one sampled column already
suffices" remark, §3.2.2) is that the folds are *exactly* the encodings of the
reduced data:

```
W̃ · r̄ = u        and        Ỹ · r̄' = u'.                         (†)
```

**(ii) Cross-check binds the two (Lemma B).**
Substitute (†) into check (8):

```
⟨r̄', G·u⟩ = ⟨r̄', G·W̃·r̄⟩ = r̄'ᵀ·(G·W̃)·r̄,
⟨r̄,  G'·u'⟩ = ⟨r̄, G'·Ỹ·r̄'⟩ = r̄ᵀ·(G'·Ỹ)·r̄' = r̄'ᵀ·(G'·Ỹ)ᵀ·r̄ = r̄'ᵀ·(Ỹᵀ·G'ᵀ)·r̄,
```

(the middle equality on the second line is just transposing a scalar). Check
(8) equates the two, so

```
r̄'ᵀ·(G·W̃ − Ỹᵀ·G'ᵀ)·r̄ = 0.
```

The bracket is an `m×m'` matrix over `F`; `r̄', r̄` are uniform over `E`. By
the matrix zero check (Lemma B over `K = E`):

```
G·W̃ = Ỹᵀ·G'ᵀ,        except w.p.  2/|E|.                         (‡)
```

**(iii) Extract a common `X̃` (linear algebra).**
`G` and `G'` have positive distance, hence are injective and admit left
inverses `G⁺ ∈ F^{n×m}` (`G⁺G = I_n`) and `G'⁺ ∈ F^{n'×m'}` (`G'⁺G' = I_{n'}`).
Define

```
X̃ := G⁺·Ỹᵀ ∈ F^{n×n'}.
```

Left-multiplying (‡) by `G⁺`:  `W̃ = G⁺·Ỹᵀ·G'ᵀ = X̃·G'ᵀ`. Substituting back
into (‡): `G·X̃·G'ᵀ = Ỹᵀ·G'ᵀ`; right-multiplying by `(G'⁺)ᵀ` (which is a
*right* inverse of `G'ᵀ`, since `G'ᵀ·(G'⁺)ᵀ = (G'⁺·G')ᵀ = I`) gives
`G·X̃ = Ỹᵀ`. Hence

```
W̃ = X̃·G'ᵀ        and        Ỹᵀ = G·X̃     (so Ỹ = X̃ᵀ·Gᵀ).
```

**Conclusion.** Plug these into (20a), (20b):

```
‖W − G·X̃·G'ᵀ‖ < q        and        ‖Yᵀ − G'·X̃ᵀ·Gᵀ‖ < q'.
```

Both commitments are close to the tensor encoding of the **same** `X̃`.
Chaining the four error events — (20a), (20b), (‡), and the second proximity
error `p'` already counted once per (20) (hence `2p'`) — by the union bound:

```
(1 − q/m)^{|S|} + (1 − q'/m')^{|S'|} + 2p' + 2/|E|.                ∎
```

Uniqueness of `X̃` is immediate from the construction: Lemma A gives a
**unique** `W̃` (and a unique `Ỹ`), and `X̃ := G⁺·Ỹᵀ` is then determined — no
separate tensor-distance argument is needed. (Equivalently, per §3.2.2:
were `X̃₁ ≠ X̃₂` both to satisfy `‖W − G·X̃ᵢ·G'ᵀ‖ < q`, then
`‖G(X̃₁−X̃₂)G'ᵀ‖ < 2q ≤ d` forces `G(X̃₁−X̃₂)G'ᵀ = 0` since `G` has column
distance `d`, and injectivity of `G`, `G'ᵀ` gives `X̃₁ = X̃₂`.)

**Adversarial decoding.** The reconstruction guarantee (§3.2.4 analogue) adds
the zero-check term `m/|E|` (resp. `m'/|E|`) for adversarially-chosen lines,
giving `(1 − q/m)^{|S|} + (1 − q'/m')^{|S'|} + 2p' + (2+m)/|E|` for row
reconstruction (`(2+m')/|E|` for columns). Same skeleton; the extra term is
Lemma B applied to the adversarial line selection. Reconstruction itself needs
`|S| > m − d` rows **or** `|S'| > m' − d'` columns (the "or" of
[zoda-vs-current-dal.md](zoda-vs-current-dal.md)).

---

## 5. What was genuinely new vs §3 (and checks out)

Relative to the §3 main construction, the soundness argument reuses §3.2.2
verbatim for the two per-commitment proximity claims. The parts **absent from
§3** are exactly:

- **Two commitments to one square `Z`** sliced as rows (`W`) and columns (`Y`),
  instead of §3's separate `X = GX̃` and `Y = X̃D_r̄G'ᵀ` with a baked-in
  diagonal. ⇒ no diagonal, no "`D_r̄·x` is uniform" argument, hence **no
  `G'`-has-no-zero-entries assumption** is needed for the *proximity* step
  (§3.2.2 needed it for the diagonal; Appendix E's random multiplier is the
  challenge vector `r̄` itself, applied directly).
- **Step-8 cross-check** `⟨r̄', G·u⟩ = ⟨r̄, G'·u'⟩` — the only check with no
  §3 counterpart. It is what upgrades "two unrelated close-to-code matrices" to
  "two views of one `X̃`". Verified above: it reduces cleanly to the matrix
  zero check (Lemma B), term `2/|E|`.
- **The common-`X̃` extraction** (step (iii)) — pure linear algebra over `F`,
  using left/right inverses of `G`, `G'`. Verified above; the dimensions
  close (`X̃ = G⁺Ỹᵀ ∈ F^{n×n'}`).

These are the steps to scrutinise in review; they are the load-bearing novelty
of Appendix E over the body, and they hold.

---

## 6. The `F → E` substitution

Our instantiation draws the FS challenges `(r̄, r̄')` from the **extension `E`**,
not the base field `F` (else a 31-bit `F` gives only `~log₂(|F|/2n)` bits of
proximity soundness — nowhere near `2⁻⁸⁰`; see [zoda-primer.md](zoda-primer.md)
"Why the challenge must live in `E`"). This is sound and **explicitly
licensed**:

- The paper, Appendix E: *"the uniformly random vectors `ḡ_r` and `ḡ'_{r'}` may
  be drawn not just from `F` but, indeed, from any field extension `F' ⊇ F`."*
- Lemmas A and B (§3) are stated over an arbitrary field `K`; the error is
  `m/|K|` (Lemma A) and `2/|K|` (Lemma B). Taking `K = E` is immediate.

**Which terms move, which don't:**

| term | source | over `F` (paper's table) | over `E` (ours) |
|---|---|---|---|
| `(1 − q/m)^{|S|}` | sparsity / row sampling | unchanged | **unchanged** (field-independent) |
| `(1 − q'/m')^{|S'|}` | sparsity / column sampling | unchanged | **unchanged** |
| `2p'` | Lemma A (proximity), `p' ≤ m/\|K\|` | `2m/\|F\|` | `2m/\|E\|` |
| `2/|K|` | Lemma B (cross-check) | `2/\|F\|` | `2/\|E\|` |

So the only effect of the substitution is to replace the two **field-error**
terms by their `E`-versions; the two **sampling** terms — which dominate the
bound — are identical. This is precisely the bound recorded in
[zoda-primer.md](zoda-primer.md) ("Sampling soundness") and
[design.md](design.md):

```
(1 − q/m)^{|S|} + (1 − q'/m')^{|S'|} + 2p' + 2/|E|,     p' = m/|E| = 2n/|E|.
```

---

## 7. Concrete soundness (KoalaBear + quintic, rate ½)

At ρ = ½: `m = 2n`, `q = d/2 ≈ n/2`, so `q/m ≈ 1/4` and each sampling term is
`(3/4)^{|S|}`. For a target error `p_err`,
`|S| = ⌈log(p_err) / log((1+ρ)/2)⌉ = ⌈log(p_err)/log(3/4)⌉`:

| `p_err` | `2⁻⁷` | `2⁻²⁰` | `2⁻⁸⁰` |
|---|---|---|---|
| `\|S\|` per dimension | 17 | 51 | **193** |

The **field-error** terms with `|E| ≈ 2¹⁵⁵`, even at `n = 2²⁴` (so `m = 2²⁵`):

```
2p'  = 2·(2n/|E|) = 2·(2²⁵/2¹⁵⁵) = 2⁻¹²⁹,        2/|E| ≈ 2⁻¹⁵⁴.
```

Total at `|S| = 193`:  `2·(3/4)¹⁹³ + 2⁻¹²⁹ + 2⁻¹⁵⁴ ≈ 2⁻⁷⁹` — **dominated by
the sampling terms**; the extension field is so large the field errors are
~`2⁻⁵⁰` slack below target. This is the whole design point of Appendix E:
soundness is tuned by `|S|` (bandwidth), and `|E|` is chosen once, generously,
to make the field terms vanish.

---

## 8. Hypotheses our instantiation must satisfy (checklist)

For the proof above to apply to our code:

- [x] **`G`, `G'` have positive distance** (RS is MDS, `d = m−n+1 > 0`) — gives
  injectivity / left inverses for step (iii) and the uniqueness argument.
- [x] **RS regime `q ≤ d/2`** to use Lemma A eq. (7) (`p' ≤ m/|E|`). Needs `G`
  Reed–Solomon over a multiplicative subgroup of order `m`; KoalaBear has a
  `2²⁴` two-adic subgroup ⇒ `m ≤ 2²⁴` (NTT-friendly `n` a power of two).
- [x] **Challenges `(r̄, r̄')` uniform over `E`** (the Hadamard code over `E`):
  the FS `expand(H(·))` must hash-to-`E` correctly (rejection sampling into
  `[0,p)` per coordinate, `deg(E)` coords per element). A biased expander
  weakens Lemmas A/B.
- [x] **Both `G`, `G'` systematic** — *not* needed for the proximity soundness
  itself (the random multiplier is `r̄`, no diagonal), but needed for the
  **data-verbatim quadrant** (page openings, [design.md](design.md) §2) and
  for reconstruction by erasure decoding. RS systematic also gives "no zero
  entries outside the systematic block" (paper Appendix B) if a future variant
  ever reintroduces a diagonal-style argument.
- [ ] **`p'` assumed equal for `G` and `G'`** — the paper makes this assumption
  "to simplify notation". With `n = n'`, `m = m'` it holds exactly; for
  non-square layouts use `max(m, m')/|E|` to stay conservative.

---

## 9. What remains terse in the paper / residual caveats

- The Appendix E proofs are **abbreviated** ("very similar to §3.2.2, applied
  twice"); this note is the expansion. The expansion holds, but it *is* our
  expansion — a second independent reading of step (ii)–(iii) before relying on
  it in production is cheap insurance.
- **eprint, Dec 2024.** Not formally verified, not (to our knowledge) heavily
  peer-reviewed. The proximity-soundness argument is classical (RS distance +
  Schwartz–Zippel-flavoured zero checks) and PQ-agnostic; the *"plausibly
  post-quantum"* claim is a separate, younger story (rests on the RO/hash) and
  is **not** what this note certifies.
- The bound certifies **unique decodability** ("`Z` is close to the encoding of
  one `X̃`, and sampled lines are genuine symbols of it"). It does **not** by
  itself certify liveness/network properties (enough honest samplers, repair
  convergence) — those are the network-model assumptions in
  [design.md](design.md) §3–§6, orthogonal to this proof.

---

## References (paper locations)

- §2.2, eq. (5)/(6)/(7) — subspace-distance check (Lemma A).
- §3.1 — main construction (diagonal); §3.2.1–3.2.4 — full proofs (Completeness,
  Unique decoding, Correct encoding, Adversarial reconstruction).
- Appendix A — zero check / adversarial zero check / adversarial sparsity check
  (Lemma B and the sampling terms).
- Appendix B — RS systematic has no zero entries outside the systematic block.
- Appendix E — the tensor variation: construction, sampling, and the
  (terse) unique-decoding + adversarial-decoding bounds this note expands.
- Appendix C / §5 — the rejected field-extension variant (12× blow-up).
