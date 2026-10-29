# ZODA-in-Tezos design

Concrete shape decisions for plugging ZODA — specifically the **tensor
variation** ([zoda-primer.md](zoda-primer.md) "Precise construction"), the
instantiation [`starkdal`](https://github.com/murbard/starkdal) implements —
into the Octez protocol: the on-chain commitment type (§1), the
rollup-refutation page mechanism (§2), the attestation predicate (§3), the
gossipsub data model (§4), primitive sourcing (§5), and repair &
reconstruction / cell exchange (§6). Background:
[zoda-primer.md](zoda-primer.md), [current-dal.md](current-dal.md),
[zoda-vs-current-dal.md](zoda-vs-current-dal.md). The remaining undecided
points (slot size / cadence, Fibre fit) live in
[new-dal-parameters.md](new-dal-parameters.md).

## 1. Commitment type & the `Publish_commitment` operation

The encoder's `ZodaCommitment` (paper Appendix E; [zoda-primer.md](zoda-primer.md)
"Precise construction") is **two Merkle roots + two proof vectors**:

- **`row_root`** — Merkle root over the **rows** of the encoded square
  `Z = G·X̃·G'ᵀ`;
- **`col_root`** — root over the **columns** of `Z`;
- **`(u, u')`** — the two extension-field **proof vectors** (the Ligero folds
  that certify `Z` is a genuine tensor codeword).

`Z` is entirely base-field (no diagonal); its top-left `n×n'` block is `X̃`
verbatim, which §2 exploits for page proofs. (The paper's main-line §3
construction instead bakes a Fiat–Shamir diagonal into `Z` and commits three
roots; we follow Appendix E — see the three-instantiations table in the
primer.)

### On-chain vs. off-chain split

The proof vectors are **line-sized** — `O(n·deg E)` bytes, i.e. hundreds of KB
at large slots — far over the 32 KiB operation cap, so they **cannot** ride
inside the `Publish_commitment` operation. The split:

| | carried where | persistent? |
|---|---|---|
| `row_root` | on-chain (`Publish_commitment`); slot identity + page anchor | **yes** (skip-list) |
| `col_root` | on-chain (`Publish_commitment`); part of the durable commitment | **yes** (skip-list) — anchors column-line trap denunciations (§ denunciation) |
| `(u, u')` proof vectors | **off-chain**, disseminated on the DAL layer (§4) | attestation window only |
| `proof_digest = H(u ‖ u')` | on-chain (`Publish_commitment`); pins the vectors | attestation window only |

Pinning `proof_digest` on-chain (32 B) stops an encoder from equivocating
different proof vectors to different attesters; the vectors themselves are
verified at attestation (wrong `(u, u')` fails the proximity test, §3), so
they need no Merkle commitment of their own. Fiat–Shamir needs **both** roots
(`expand(H(row_root ‖ col_root))`), so both are published at the same time.

### Direction: a typed split

Two types reflecting the two lifecycles (names bikeshed-able):

```ocaml
module Commitment = struct
  (* The slot's persistent identity: both Merkle roots of `Z`, 64 B. Both are
     durable so page proofs (against `row_root`) and column-line trap
     denunciations (against `col_root`) verify against trusted state. *)
  type t = {
    row_root : Merkle.root;
    col_root : Merkle.root;
  }
end

module Publication_commitment = struct
  (* On-chain bundle carried by `Publish_commitment`: the durable `commitment`
     (both roots) plus the transient `proof_digest`. The proof vectors `(u, u')`
     of the ZodaCommitment travel off-chain via the DAL gossip layer (§4);
     `proof_digest` pins them in the publish op so the encoder cannot
     equivocate different `(u, u')` to different attesters. *)
  type t = {
    commitment   : Commitment.t;  (* = (row_root, col_root) *)
    proof_digest : Hash.t;        (* = H(u ‖ u') *)
  }
end
```

The `Publish_commitment` operation carries the full `Publication_commitment.t`;
everything *durable* keeps the whole `Commitment.t` (both roots) — the slot's
block `Header`, the skip-list cells, the rollup `Dal_page_proof` (which opens
against `row_root`), and attestation accounting. Only `proof_digest` and the
off-chain proof vectors are transient: the type system enforces this —
refutation and page-proof code obtain a `Commitment.t` and never see
`proof_digest` or the proof vectors (which no longer exist post-attestation).
`col_root` is kept durable (rather than dropped after attestation) so
column-line trap denunciations can verify a column against it during the
denunciation window.

**Hash function.** **BLAKE3 end-to-end** — `starkdal`'s default everywhere
(trees, FS, `proof_digest`), and exposed in the **Tezos protocol
environment** (the curated sandbox of primitives that in-protocol code in
`src/proto_*/lib_protocol/` is allowed to call) so the page-proof verifier
(§2) can re-check a Merkle path against `row_root` with the same hash the
trees were built with. The integration cost is exporting BLAKE3 alongside
Blake2B — small in lines of code; §5 "Hash choice" lays out the trade-offs
and records (a) a Blake2B-trees / BLAKE3-FS hybrid and (c) Blake2B
end-to-end as alternatives.

**Consequence of the transient fields:** once the publish block ages out, only
`proof_digest` and the off-chain proof vectors are gone, so the proximity test
(the encoding-correctness check of §3) can no longer be re-run for an old slot —
but that check is a one-time gate at attestation, not an ongoing need. Both
Merkle roots survive in the durable commitment the skip list keeps: refutation
Merkle-includes a page against `row_root` (§2), and column-line trap
denunciations verify a column against `col_root` during the denunciation window.
A future late-audit wanting to re-run the proximity test would still have to
recover `proof_digest` and the proof vectors from the publish-block operation
index (still on-chain, just not in protocol state).

### No on-chain validity check at publish

What an honest DA scheme must guarantee is that **an "available" slot determines
a unique original that every honest decoder recovers identically**. Stated
abstractly — for *any* erasure-coded scheme, KZG or ZODA — there is an encoder
`Enc : F^k ↪ F^N` whose image `C = Im(Enc) ⊆ F^N` is *the code* (the valid
codewords), and a publisher commits not to the message but to a vector of code
coordinates `w ∈ F^N` (the shards, or the cells of `Z`); the disseminated and
attested samples are individual coordinates `w_i`. Two distinct properties must
both hold:

- **(P1) binding** — *a property of the commitment scheme.* The commitment opens
  to at most one `w`. Pins the committed **coordinate string**. Both Merkle and
  KZG give this.
- **(P2) well-formedness** — *a property of the committed value w.r.t. the code.*
  `w ∈ C` (or, tolerating noise, `w` is within unique-decoding radius of one
  `c ∈ C`). Pins the recoverable **message**: only if `w` lies on a genuine
  codeword does *every* threshold-sized subset of revealed coordinates decode to
  the **same** original. If `w ∉ C` (an arbitrary "high-degree" vector), distinct
  available subsets decode to *different* messages — the commitment still names a
  unique coordinate string, but not a unique recoverable slot, and
  "available ⇒ recoverable" collapses.

So P2 is itself a uniqueness property, one level below P1: P1 binds
`commitment → w`, P2 binds `w → message`. (Today's degree bound is exactly the
`w ∈ C` condition for the RS code: *low-degree* means the codeword is determined
by — and consistent across — any threshold-sized subset of its coordinates.)
Both schemes need P1 **and** P2; they differ only in **how P2 is discharged**:

- **KZG** — `C` = degree-`< k` evaluation vectors. The `commitment_proof` is a
  **succinct, data-free** certificate of `w ∈ C`, checkable on-chain against the
  commitment alone (the pairing equation, no coordinate revealed). P2 is
  established *on the commitment itself*, decoupled from availability, in
  `Header.verify_commitment`.
- **ZODA** — `C` = the tensor RS code. A Merkle root gives P1 (pins `Z`) but is
  structureless about `Z ∈ C`. Here P2 is the **proximity test**: the proof
  vectors `(u, u')` are random folds, and matching a downloaded line against them
  probabilistically certifies `Z` is within decoding radius of the code (§3,
  primer "What an attester verifies"). This is **intrinsically data-bound** — it
  consumes revealed coordinates (whole lines), which the protocol does not have.

The reason the gap is fundamental: a **hash commitment exposes no algebraic
structure**, so the only way to test code-membership of a hash-committed `w` is
to look at enough of `w`; a **KZG commitment is algebraic**, so a short proof
testifies `w ∈ C` without revealing `w`. Under ZODA, then, the on-chain object
keeps P1 but **sheds the data-free P2** that KZG uniquely afforded.
`Header.verify_commitment` becomes a structural check ("parses as two Merkle
roots + a digest"); P2 does not vanish — it **migrates onto the attesters**,
riding on the same coordinates they fetch for availability (§3). An invalid
bundle applies through `Publish_commitment` but fails the proximity test at
attestation, never gathers a quorum, and never makes it into the skip list.
Safety is preserved; only the *timing* of the rejection shifts from publish to
attestation — which is why the attestation quorum now carries P2 as well as
availability (§3 "Encoding-validity is established here").

### Alternatives considered

- **(a) Reuse the existing field name `commitment_proof`** for `col_root` (and
  `proof_digest`) — keep `Publish_commitment.{slot_index; commitment;
  commitment_proof}` verbatim, redefining only the underlying types. **Pro:**
  minimal record-shape churn. **Con:** "proof" becomes a misnomer (not
  verifiable on-chain).
- **(b) `Commitment.t = H(row_root, col_root)`** (root-of-roots, 32 B) — one
  hash binds both. Page proofs must then reveal `row_root` to rehash (+32 B
  per proof); `row_root` is "buried." The extra binding isn't needed
  post-attestation.
- **(c) `Commitment.t = (row_root, col_root)`** (tuple, 64 B) — both roots
  directly accessible. **This is the design adopted:** the durable commitment
  bundles both roots, so column-line trap denunciations (which verify a column
  against `col_root`) have trusted on-chain state through the denunciation
  window without a re-hash. **Con:** 2× the bytes in every durable reference to
  a slot (header, skip-list cells, refutation proofs).
- **(d) Carry `(u, u')` on-chain by chunking across operations** — rejected:
  hundreds of KB per slot is the wrong place for an on-chain operation; the
  DAL layer already disseminates line-sized objects (§4).

## 2. Rollup refutation: pages under ZODA

Today a page is a ~4 KiB contiguous chunk of *original* slot bytes, bound into
a size-bounded refutation operation by a KZG `verify_page` (background:
[current-dal.md](current-dal.md) "Pages and rollup refutation"). ZODA needs
an equivalent.

### Direction

A page is a **contiguous chunk of `X̃` cells from the data quadrant of `Z`**
(the top-left `n×n'` block, which is `X̃` verbatim under systematic `G`, `G'`).
The page proof is a **Merkle inclusion proof against `row_root`** (the
`Commitment.t` from §1) — no diagonal to invert (none exists in the tensor
variation), no codeword check (which fragments wouldn't pass anyway), no
pairings or SRS.

| | |
|---|---|
| Page concept | contiguous chunk of `X̃` cells from data row `i ≤ n` of `Z` |
| Tree | per-row Merkle trees with **page-level leaves** (one leaf per aligned `cells_per_page` block); `row_root` = root over the `m` per-row roots; BLAKE3 (per §5 "Hash choice") |
| Row alignment | yes — page index = `(row, offset_within_row)` |
| Page proof | page cells + in-row path (`O(log m')`) + row-to-`Z` path (`O(log m)`) — ≈ 1 KB at typical sizes |
| Binds against | the `row_root` of `Commitment.t` (§1) |
| Page granularity | `Dal.parameters.page_size` (runtime/protocol parameter, as today); default **≈ 4 KiB** (1024 cells at KoalaBear) |
| Structural constraints | multiple of `b`; `cells_per_page \| n'` (divides data-row length); `page_size + proof + skip-list path ≤ 32 KiB`. Enforced in [`lib_protocol/constants.ml`](../src/proto_alpha/lib_protocol/constants.ml) alongside today's DAL parameter checks. |

Total proof ≈ 5 KB at 4 KiB pages — comfortably under the 32 KiB op cap.

**⚠️ Merkle leaf granularity diverges from `starkdal`.** `starkdal` commits one
**whole line per leaf** (`row_root` = tree over `m` row-hashes), which opens a
full row/column in a single path — ideal for *sampling*, but it cannot open a
sub-row *page*. Rollup refutation needs the finer **page-level** layout above
(per-row trees whose leaves are whole pages), so the row tree we feed to the
protocol is nested where `starkdal`'s is flat. Both share the same `row_root`
semantics (root over the rows of `Z`); the encoder just builds an inner
page-tree per row. We deliberately stop at *page* leaves, not cells: cell leaves
would make the Merkle commit the dominant `O(n²)` cost of `encode` (infeasible at
the GB-class squares we target) and nothing opens sub-page. Worth carrying as an
explicit requirement when adapting the library (§5).

### Why this shape

- **A page must be smaller than a full line.** A whole row/column is `m`
  cells (`= 2·sqrt(D/b)`); for the large slots we want
  ([new-dal-parameters.md](new-dal-parameters.md) §3) that is MBs — over the 32 KiB
  op cap.
- **Line self-certification does NOT extend to pages.** A fragment of an RS
  codeword isn't itself a checkable codeword, and the proof-vector fold check
  needs *whole* lines (the fold is a dot product over all `m` cells). So the
  line validity check cannot be reused at page granularity — a different
  mechanism is required.
- **No diagonal to invert.** In the tensor variation `Z`'s data quadrant is
  `X̃` itself (no `diag(ḡ_r̄)` scaling — see [zoda-primer.md](zoda-primer.md)
  "The data quadrant of `Z` is `X̃` verbatim"), so a page is a plain Merkle
  inclusion of raw `X̃` cells. (Under the paper's §3 construction it would be
  `X̃ · diag(ḡ_r̄)`, forcing the rollup to invert the diagonal — the tensor
  variation removes that wrinkle.)

### Kernel impact

`page_size` is already a `Dal.parameters` field today — kernels read it at
runtime via the `Dal_parameters_proof` reveal
([`sc_rollup_proof_repr.mli`](../src/proto_alpha/lib_protocol/sc_rollup_proof_repr.mli)),
so it's a protocol parameter that kernels pick up rather than a baked-in
constant. Bumping it is a parameter update; kernels adapt at the next boot.
Practical bound: well below WASM linear-memory limits at 4–16 KiB.

### Alternatives considered

**Tree layout:**

- **B. Single Merkle tree over all `m·n'` cells (row-major).** Same total
  depth as the chosen layout; loses rows as first-class objects, so opening
  a full row for sampling is a multi-leaf proof rather than a single-root
  path.
- **C. Per-row trees with cell-level leaves (one leaf per cell).** The finest
  openings, but the inner trees dominate `encode` (Merkle hashing is its
  bottleneck — ~77% at `n=512`, and `O(n²)`), infeasible at the GB-class squares
  we target. Nothing needs sub-page openings — rollup opens whole pages, and
  sampling fetches whole lines (verified by the proof-vector fold, not per-cell
  Merkle paths) — so the chosen **page-level** leaves win.

**Page-size default** (same parameter mechanism either way; just the
default):

- **≈ 4 KiB** (the recommended starting point) — matches today's default.
- **≈ 8 KiB** — modest amortisation of per-page-proof overhead (~2× fewer
  pages per slot).
- **≈ 16 KiB** — ~4× fewer pages per slot. Switch later if profiling shows
  reveal frequency dominates kernel cost.

## 3. Attestation predicate

Each delegate in the DAL committee is assigned a set of rows and a set of
columns of the encoded square `Z` for each slot, by the same committee
mechanism that today assigns shards. After the publish block its DAL node:

1. Fetches its assigned rows of `Z` (with Merkle paths to `row_root`), its
   assigned columns of `Z` (with paths to `col_root`), and the two proof
   vectors `(u, u')` from the DAL layer (§4) — **reconstructing any assigned
   line that isn't being served from the orthogonal dimension's cells** (§6),
   so what it attests reflects recoverability, not gossip luck.
2. Runs the proximity test
   ([zoda-primer.md](zoda-primer.md) "What an attester verifies") on its
   assigned sample: Merkle paths to `row_root` / `col_root`, FS challenge
   re-derivation from **both** roots, and **proof-vector consistency** —
   folding each held line with `(r̄, r̄')` and matching it against `(u, u')`,
   plus the global cross-check tying `u` and `u'` to the same `X̃`. (It also
   recomputes `H(u ‖ u')` and checks it against the on-chain `proof_digest`,
   §1. Per-line codeword and intersection checks are omitted — primer
   "Sampling soundness" ⚠️.)
3. Emits per-slot attestation bits (below).

This is the structural translation of today's "attester declares whether its
assigned shards are available" — same incentive structure, same
Byzantine-fault-tolerance model, the proximity test replacing the per-shard
`verify_shard` check.

### Two thresholds: reconstruction (OR) vs. verification (AND)

Keep two distinct properties apart (the [primer](zoda-primer.md) warns against
conflating them):

- **Reconstruction** — *can the bytes be rebuilt?* — needs **one** dimension:
  any `n` rows **or** any `n` columns (≈ half of either, at rate ½). An **OR**.
- **Verification** — *is `Z` a correct, unique tensor encoding?* — needs
  **both**: the soundness bound has one sampling term per dimension, so rows
  **and** columns must both be sampled. An **AND**.

Availability inherits the **AND**: since encoding correctness is established
only at attestation (no on-chain publish check, §1), a slot can't be certified
available with a whole dimension unverified — so both dimensions must clear the
threshold, even though reconstruction alone would accept one. This is *why* the
threshold is split per-dimension (below), and it is what makes per-line repair
(§6) **necessary**: repair lets a lagging dimension finish verifying
(reconstruct its missing lines from the orthogonal one), so the AND-availability
tracks the OR-recoverability instead of being held hostage to gossip gaps.

### Bitset encoding — two bits per slot

Per attester per attestation:

```
attestation[slot]:
  row_bit = 1 ⇔ all my assigned rows of Z verified
                (Merkle paths to row_root + proof-vector consistency)
  col_bit = 1 ⇔ all my assigned columns of Z verified
                (Merkle paths to col_root + proof-vector consistency)
```

`dal_attestations_repr`'s bitset doubles in width per slot (vs today's one
bit). Wire and storage cost scale by 2 — negligible vs the line-data
payload. The two bits are set **independently** so an attester with all its
rows but a missing column still contributes its rows to the count (rather
than refusing the whole slot — the perverse case that motivates split
thresholds, below).

### Threshold — split per dimension

Slot availability requires **both** dimensions to clear their thresholds, and
each dimension's tally is a **stake-weighted sum of its attesters**: every
attesting delegate contributes its committee **stake** `σ_a`, and the threshold is
a fraction of the total committee stake.

```
count_rows[slot] = Σ_{a : row_bit set}  σ_a
count_cols[slot] = Σ_{a : col_bit set}  σ_a

slot_available[slot] ⇔  count_rows ≥ T_row · Σ_a σ_a
                    AND count_cols ≥ T_col · Σ_a σ_a
```

`σ_a` is the delegate's committee stake weight — the same weight the committee
already uses to size the assignment (`|assigned(a)| = ⌈k·σ_a·m⌉`, §4) — and
`Σ_a σ_a` is the total committee stake. This is the rule of
[availability-accounting.md](availability-accounting.md): it counts each delegate
at **≈ its stake**, so no delegate can vouch for more than its stake, `T ≈ 80 %`
is sound against a Byzantine minority `β ≤ 25 %` (deterministic window `[ρ+β, f]`,
no soundness parameter `λ`), and it needs **only the committee stake weights the
protocol already holds** — no per-line owner map (simpler than the KZG
single-accountable sibling, [current-dal.md](current-dal.md)).

**Implemented.** `Dal_attestations_repr.Accountability` sums the attesters'
committee stake (`stake_sum`, per dimension) against `T · Σσ` (`stake_threshold_reached`,
over `Z`); the per-committee-level stake weights and total flow from
`Delegate_sampler.stake_info` through `dal_slot_storage.ml`. The skip-list cell's
`attested_shards`/`total_shards` are repurposed as an informational
stake-coverage summary in basis points.

> **Not a line-count tally — neither the raw sum nor the distinct union.**
> [availability-accounting.md](availability-accounting.md) settles why counting
> *lines* (rather than stake) fails:
> - the **raw sum** `Σ_a |assigned(a)|` over-counts by ≈`k`× — the committee
>   assigns each line to ≈`k` delegates (`k = dal_topic_coverage`, §4) — so
>   `Σ ≥ T·m` would fire at only ≈`T/k` of a dimension actually attested;
> - the **distinct union** `|⋃_a assigned(a)|` deduplicates that `k`-fold overlap
>   but is **unsound**: a delegate of stake `σ` is assigned `min(1, k·σ)` of the
>   lines, so a single Byzantine **whale** (`σ ≥ 1/k`, ≥ 12.5 % at `k = 8`) is
>   assigned *every* line and forges availability alone — **no `T < 1` is safe**,
>   and a larger `k` only lowers the whale bar. `k` must stay out of the tally; it
>   still earns its keep in dissemination, honest liveness and `f^k` fault
>   detection (§4).
>
> Both are avoided: an earlier version of the code (and of this section)
> implemented the distinct union (`covered_count`, denominator
> `number_of_topics`); it was replaced by the stake-weighted sum above.

A combined-threshold design (`(count_rows + count_cols)/(2 · Σ_a σ_a) ≥ T`)
would admit 90 %-rows + 10 %-cols as "available" — reconstruction would be fine
from the rows alone, but the column dimension is then essentially **unverified**
(the AND, above), so the slot's encoding correctness isn't established. Split
thresholds close that gap by requiring each dimension to be verified
independently.

### Threshold value — tighter under ZODA than today

This is a real sub-decision, not just "keep today's 64 %":

- **Today (KZG, `redundancy_factor = 8`):** reconstruction needs
  `1/8 = 12.5 %` of shards. Threshold 64 % leaves a **51.5 pp margin** over
  the reconstruction floor — robust against ~50 % Byzantine attesters.
- **ZODA, rate ½:** reconstruction needs **50 %** of one dimension. At a
  64 % threshold the margin is only **14 pp** per dimension — much tighter.

Recovery options:

- **Higher threshold** — `T_row = T_col ≈ 80 %` restores ~30 pp margin per
  dimension. Costs nothing structurally; just means a noisier honest cohort
  may fail to attest.
- **Lower code rate** — rate ⅓ → reconstruction = 33 %, so a 64 % threshold
  gives 31 pp margin. But the extended-square side scales as
  `m = (1/ρ) · sqrt(D/b)`, so rate ⅓ is a ~50 % wider square (and
  per-sampler bandwidth scales the same way) at the same `D`. Cleaner to
  keep rate ½ for the shownet and bump the threshold.

**Default for the shownet:** rate ½ with `T_row = T_col = 80 %` (shipped in
`default_parameters.ml`; the percentage is a fraction of **stake**, not of covered
lines). Revisit if operational data shows the honest cohort routinely under 80 %
for legitimate reasons.

### Trap mechanism

Same mechanism as today's trap shards (`src/lib_crypto_dal/trap.ml`), with
lines substituted for shards: a line is a **trap** for attester `pkh` iff
`Blake2B(pkh ‖ line) ≤ traps_fraction · 2^|hash|` (Blake2B here, matching the
existing `trap.ml` entrapment mechanism — distinct from the ZODA primitives'
BLAKE3, §5; the code compares with `≤`/`Z.leq`, following the KZG `trap.ml`).
The serialized `line` in the preimage is **slot- and position-bound** —
`row_root ‖ col_root ‖ kind ‖ index ‖ cells` (the slot commitment's two 32-byte
roots, a 1-byte row/col tag, a 4-byte little-endian line index, then the cells),
**not** the bare cells: without the tag+index, distinct lines with identical
content (e.g. all-zero padding lines) would share a trap verdict and break
per-line independence; without the commitment, the same line at the same
position in another slot would give the same draw, i.e. a permanent trap. This
layout is load-bearing — the protocol denunciation
check (`Dal.Trap.line_is_trap`, via the shared `lib_crypto_zodal` code) must
reproduce it byte-for-byte. The predicate is
deterministic and publicly checkable, but evaluating it requires the line's
*content* — so an attester only learns which of its assigned lines are traps
by actually downloading them. The protocol rule carries over unchanged: a
delegate must not attest a slot one of whose assigned lines is a trap; if it
does, anyone holding that line can denounce it via the same
`Dal_entrapment_evidence` path as today.

### Encoding-validity is established here, not at publish

A consequence already noted in §1: under ZODA there is no on-chain
commitment-validity check at publish — encoding correctness is established
**only** at attestation, via the proximity test the attesters run. So the
attestation quorum carries more weight than today: an improperly attested
slot would be marked available with an unverified encoding. The quorum +
slashing path is doing more work in this regime and is worth re-auditing.

## 4. Gossipsub topology & message format

Two things change from today's DAL. The on-the-wire unit goes from one atomic
"shard" type to two line types — **rows of `Z`** and **columns of `Z`** — plus a
small per-slot **proof-vector** message carrying `(u, u')`. And the **topic key
drops `pkh`**: topics become `(slot_index, line_kind, line_index)` rather than
today's `(slot_index, pkh)`. The committee still produces a per-delegate index
set (it drives attestation, traps, slashing — §3), but it now determines *which
line topics a delegate subscribes to*, not the topic identity itself.

### Why the topic key drops `pkh`

The original plan kept `(slot_index, pkh)` ("attestation-only sampling needs no
topology change"). That argument is about *verification* coverage and is sound;
it misses *availability*. Three reasons, the first decisive:

- **A per-line mesh self-heals; pkh-keyed topics don't.** Under `(slot, pkh)`
  the holders of line `i` sit on *different* pkh-topics — even at high
  replication they are that many independent producer→holder unicasts, with **no
  gossip path between them**. ZODA also drops whole-slot amplification (repair is
  per-line now, §6), so `(slot, pkh)` would leave the **pull plane carrying every
  line loss**, churn included. Keying by `(slot, kind, index)` gives each line a
  real mesh: reach one honest holder and gossip fans it to all subscribers, so
  the pull plane handles only *adversarial withholding*, not routine churn.
- **Cleaner repair discovery.** A repairer maps
  `column c → topic {slot, Col_of_Z, c}` directly, dropping the
  `column → pkh → topic` indirection (§6).
- **Decoupled from attestation identity.** Observers, repair helpers, and a
  future light-DAS sampler follow line topics without impersonating a delegate —
  and *thicken* the mesh while doing so (committee coverage is a floor, not the
  whole mesh).

The standing objection to per-line topics was **topic-count blow-up** (`2m`
topics/slot vs. `committee_size`). The "Topic count & bucketing" subsection below
shows it doesn't bite at any near-term slot size — natural mesh coverage thins
only as `1/√D`, so per-line topics are free (healthy meshes, zero waste) up to
≈ 16 MB slots; bucketing is a large-slot-future knob, not a present cost.

### Message format

The atomic unit on the wire is **a whole row or column of `Z`**, accompanied
by its Merkle path to the corresponding root in `Publication_commitment` (§1);
the two proof vectors travel once per slot, on a separate per-slot topic
(below):

```ocaml
type line_kind = Row_of_Z | Col_of_Z

type content_id =
  | Line_id of { kind : line_kind; index : int }   (* one row/column of Z *)
  | Proof_vecs_id                                   (* the slot's (u, u'); no index *)

type message_id = {
  commitment : Commitment.t;   (* = (row_root, col_root) *)
  level      : int32;
  slot_index : int;
  content    : content_id;     (* a Line_id already carries (kind, index) = the topic *)
}

type message =
  | Line       of { kind : line_kind; cells : Cells.t; merkle_path : Merkle.path }
                  (* path to row_root if Row_of_Z, col_root if Col_of_Z *)
  | Proof_vecs of { u : EF_vector.t; u' : EF_vector.t }   (* H(u ‖ u') = proof_digest *)
```

`message_id` loses `pkh` (the topic no longer carries it). A `Line_id`'s
`(kind, index)` *is* its topic within the slot; `Proof_vecs_id` rides the
per-slot proof-vector topic. The shared fields (`commitment`, `level`,
`slot_index`) address the slot.

### Proof-vector dissemination — a per-slot topic

`(u, u')` is **slot-global**: every attester needs it to run the proximity check
on *any* of its lines. With pkh-keyed topics it could ride each delegate's topic;
with per-line topics there is no such shared home, so `(u, u')` gets its own
**`(slot_index)`-only topic** carrying only `Proof_vecs`, which every attester of
the slot subscribes to. (Under the old plan this was a deferred "refinement";
dropping pkh makes it **required**.) It is line-sized (a few lines' worth, §1),
so the extra subscription is cheap.

### Message validation

Gossipsub validates each message before relaying it. The DAL node can do this
from on-chain data alone: it observes the chain, so it holds every slot's
`Publication_commitment` (`commitment = (row_root, col_root)`, `proof_digest`)
from the `Publish_commitment` operation. A message is accepted only if it
corresponds to
a **published** slot — one referred to by a `Publish_commitment` at that
`(level, slot_index)` — and:

- a **`Line`** checks its `cells` against `row_root` (a row) or `col_root` (a
  column) via the supplied Merkle path;
- a **`Proof_vecs`** checks `H(u ‖ u') == proof_digest`.

Both kinds are thus self-validating against the publish operation, with no peer
trust, and messages for unpublished slots are dropped. This mirrors today's
per-shard validation in
[`message_validation.ml`](../src/lib_dal_node/message_validation.ml), which
checks a shard against the slot's KZG commitment — though today it *also* checks
the `shard_index` is one assigned to the message's `pkh`. With pkh gone from the
topic that assignment check disappears: a line is valid on its topic iff it is
the committed line, regardless of who relays it. (Validating a `Line` confirms
only that it is the *committed* line — it is *not* the proximity test:
encoding correctness is still established at attestation (§3), by re-deriving
`(r̄, r̄')` and checking the held lines against `(u, u')`.)

### Symmetric committee assignment

Under our square data layout (`n = n'`, so `m = m'`), row indices and
column indices share the index set `{1..m}`. The DAL committee outputs a
single integer set `S_pkh ⊆ {1..m}` per delegate per slot, used as both
the row and column index set:

```
assigned_rows(pkh, slot) = { Line_id {Row_of_Z; i} : i ∈ S_pkh }
assigned_cols(pkh, slot) = { Line_id {Col_of_Z; j} : j ∈ S_pkh }
```

Per slot per delegate: `|S|` rows + `|S|` columns. At `m ≈ 32K`,
`v ≈ 500` delegates, `|S| ≈ 64` rows + 64 columns per delegate per slot —
same order as today's per-delegate shard count. The proof vectors `(u, u')`
arrive once per slot and are shared across all of a delegate's assigned
lines.

**Proportionality regime.** `|S_pkh| = ⌈k · stake_fraction · m⌉`, capped at `m`
(`k = dal_topic_coverage`). A delegate's line-bandwidth is proportional to its
stake while `stake_fraction < 1/k`, and saturates at the whole slot above it:
whales (`stake_fraction ≥ 1/k`, i.e. ≥ 12.5% at `k=8`), and committees with
`≤ k` delegates, hold *every* line. So proportionality assumes a committee with
many sub-`1/k` delegates (`committee_size ≫ k`); the cap threshold depends only
on `k`, not on `m` / `lines_per_topic`. See
[step-9a-topic-assignment.md](step-9a-topic-assignment.md) §2.

**Doesn't sharing one index set restrict cross-checking to diagonal cells?**
The premise doesn't bite, twice over. First, nothing is checked at
intersections at all — the paper's tensor-variant sampler (Appendix E,
steps 6–8) has **no intersection check**, and neither do we (primer,
"Sampling soundness" ⚠️): the per-line **fold checks** against `(u, u')`
plus one global cross-check tie both commitments to the same `X̃`. Second,
the error bound
`(1 − q/m)^|S| + (1 − q'/m')^|S'| + 2p' + 2/|E|` depends only on how many
*lines* of each dimension are sampled — not on which cells they cross at, nor
on the row and column index sets being independent (the two sampling terms
union-bound separate per-dimension events) — so `S_rows = S_cols` loses
nothing. A corrupted cell `(i, j)` breaks row `i`'s and column `j`'s fold
checks w.h.p. — the roots are committed before `(r̄, r̄')` exist — so it is
caught by every delegate assigned either line, and the committee covers all
`m` indices per dimension.

### Sampling-readiness preserved

The original constraint from new-dal-parameters was that *a cell must be
addressable as `(slot, row, col)` and a single row/column must be
independently fetchable and verifiable against the published root.* This
format satisfies both:

- A row or column is addressable as `(slot_index, kind, index)` — now exactly
  the topic key — and verifiable against `row_root` / `col_root` independently
  of any committee membership; a future RPC or pull-style fetcher works against
  the same message format.
- **Light DAS needs no new commitment.** Because `Z` is already fully
  committed by the two roots, a light sampler just pulls fewer random rows /
  columns of `Z` (smaller `|S|`) over the same message format — no extra
  message variant, no schema bump.

### Topic count & bucketing (a large-slot knob)

Per-line topics raise the per-slot topic count to `2m` (rows + columns).
Whether that bites is governed by **natural mesh coverage** — how many delegates
are assigned a given line index:

```
coverage = v·|S| / m = v·|S| / √D       (b = 4 ⇒ m = √D, with D in bytes)
```

so coverage thins as `1/√D`: small slots are over-replicated (today's
`D ≈ 372 KiB` ⇒ coverage ≈ 50), large slots barely covered once
(`D ≈ 1 GB` ⇒ coverage ≈ 1). A topic needs ≈ `μ` subscribers (the gossipsub
mesh degree, ~6–8) to function and heal. Below a crossover

```
D* = (v·|S| / μ)² ≈ 16 MB                (v ≈ 500, |S| ≈ 64, μ = 8)
```

coverage already exceeds `μ`, so per-line topics work as-is with **zero waste**.
Above it, restore the mesh by **bucketing**: key topics `(slot, kind, bucket)`,
a bucket spanning `B` consecutive indices, so a topic gathers ≈ `coverage·B`
subscribers. The bucket size and its cost obey a conservation law:

```
B = max(1, μ·m / (v·|S|)) ∝ √D           topics/slot × waste = 2m = 2√D
```

i.e. a slot has a fixed budget of `2m` line-topic-slots, and `B` only slides it
between "many thin topics" (`B = 1`) and "fewer fat topics + per-node waste"
(`B > 1` ⇒ a node receives `B×` the lines it must check). At `D = 1 GB`, holding
topics at ~8 K (vs. ~64 K un-bucketed) costs an 8× download inflation (~17 MB →
~134 MB per attester per slot).

So `B` is **derived from `(D, μ)`, default 1** — like `number_of_shards`, not a
baked constant — and stays 1 for every near-term slot size. The
waste-vs-soundness details of `B > 1` (bucket-aligned vs. scattered assignment,
which trades download waste against coarser sampling granularity) are deferred
until large slots become concrete.

### Topic stability & assignment unpredictability

Per-line topics introduce a churn hazard `(slot, pkh)` didn't have. A delegate's
line set `S_pkh` is **redrawn every level**, so subscribing to `(slot, kind, i)`
for `i ∈ S_pkh` directly would GRAFT/PRUNE a different topic set each level —
cold meshes, score warm-up, constant churn. (Today's pkh-topics avoid this:
`pkh` is stable, so subscriptions are stable even as the shard assignment
rotates.)

The fix: make the topic index **virtual**. A peer subscribes to a stable virtual
set `T_A` — sized by stake, re-cut only per cycle — and a per-level permutation
`π` of the index space maps virtual → physical, so the peer actually holds the
lines `π(T_A)` this level. `π` is a public function of the slot's published
commitment, so anyone can compute it once the slot is on-chain; the producer
publishes physical line `j` to topic `π⁻¹(j)`, and a `Line` is valid on topic `t`
iff it is the committed line *and* its physical index is `π(t)` (root membership
plus an index check, both public post-commitment). Two timescales, cleanly split:

- **per-cycle:** `T_A` (stake-weighted) — stable subscription, warm meshes;
- **per-level:** `π` — rotates which physical lines flow through each topic (also
  load-balancing: no peer is stuck holding the same hot lines, no line
  permanently lives on the same peers).

**Why the per-level rotation must be *unpredictable*.** This is the
sampling-soundness ordering — the same "commit before you see the challenge"
structure as the Fiat–Shamir fold (§3), but securing *coverage* rather than the
fold. Threat: a producer colluding with a stake fraction `f` of attesters wants a
corrupted slot attested. A corrupted line is "safe" for them iff **every delegate
assigned to check it is a colluder** (those fold-check it, see it is bad, and
attest anyway).

- *Assignment known before the producer commits* → it corrupts exactly the lines
  whose checkers are all colluders. At coverage `k` such a line exists once
  `k ≲ log m / log(1/f)` (≈ 9 at `m ≈ 32K`, `f = ⅓`) — a **deterministic break**
  at any realistic coverage.
- *Assignment drawn from the commitment* → corruptions are fixed first, then the
  sample falls; a corrupted line is colluder-covered with prob `≈ f^k`, so the
  attack succeeds only with prob `≈ q·f^k` for `q` corrupted lines — negligible.

So `π` doubles as the source of the random sample the proximity bound
`(1 − q/m)^{|S|}` (§3) assumes: the per-level redraw lives in `π`, not in
re-subscription.

> ⚠️ **Randomness source — open.** `π = H(commitment)` is **grindable by the
> producer** (it picks the commitment): it can try `G` encodings until `π` steers
> its corruptions onto colluders, lifting the success prob to `≈ G·q·f^k`. A
> commitment-only source therefore secures `π` only against **non-producer**
> adversaries (external targeted DoS on a line's holders; attesters acting on
> foreknowledge). Defending against the **colluding producer** — the case above —
> needs either very high coverage (`k ≈ 50`, to bury `f^k` under the
> grinding + soundness margin) or an **L1 beacon/seed fixed *after* the commitment
> is included**, mixed into `π`, which the producer cannot grind — at the cost of
> the assignment not being known until a later block (a timing/liveness tradeoff
> to resolve).

This mechanism is **orthogonal to bucketing**: `π` is a measure-preserving
bijection on the (virtual) index space, so it never changes how many peers cover
a topic — coverage, mesh thickness, and `topics × waste = 2m` are all invariant.
Bucketing lives in virtual-index space (`(slot, kind, virtual_bucket)`); `π` then
maps virtual buckets to physical per level. They compose without interacting.

### Peer scoring under per-line topics (checked — not a blocker)

A natural worry is that `(slot, pkh)` bound message flow to a staked identity the
scoring model relies on. It doesn't. What the DAL's gossipsub scoring actually
enables today (`gs_default_parameters.ml`, one uniform topic profile for *all*
topics):

- **invalid-message penalty** (P4, weight −1) — the real anti-spam lever — keys
  on *message validation*, which under ZODA is root membership (above). It works
  identically on per-line topics: relaying a non-committed line is penalised
  regardless of the topic key.
- **time-in-mesh** (P1) and **first-message-deliveries** (P2) are identity-
  agnostic; **behaviour penalty** (P7, −10) is per-peer. None depend on `pkh`.
- the **mesh-delivery-rate** score (P3) is already *disabled* ("cannot predict a
  delivery weight"), and the **application-specific** score (P5, ×10) is defined
  but **never set** — so there is no stake/identity-derived score for pkh-keyed
  topics to feed in the first place.

So dropping `pkh` removes no scoring mechanism the DAL leans on (subscription was
never pkh-gated either — validation gates *acceptance*, not who joins a topic).
The two genuine residuals are both just **topic thinness**, i.e. the quantity the
bucketing analysis above controls — not a separate concern:

- per-peer-per-topic scoring/heartbeat **state scales with subscribed-topic
  count** (`2|S|` line-topics/slot vs. one pkh-topic) — a cost, bounded by `B`;
- **thin meshes are easier for Sybils to capture** and give P2 a sparser signal —
  thickening meshes (bucketing) mitigates it.

Action: re-confirm score thresholds/weights once topic count and coverage are
fixed; no redesign expected.

### Alternatives considered

- **Keep `(slot_index, pkh)` topics** (the original plan). Minimal change, and
  viable — repair can still map `column → pkh → topic`. Rejected because it gives
  **no per-line gossip healing** (a line's holders never share a mesh), so with
  amplification gone every line loss falls to the pull plane; and it couples
  dissemination to attestation identity. See "Why the topic key drops `pkh`".
- **Shrink `m` by widening cells (`b`).** Since `m = 2√(D/b)`, a larger `b` means
  fewer lines, hence fewer topics. Rejected: `b = 4` is fixed by the KoalaBear
  field (§5) — raising it re-opens the whole primitive stack — it is a weak lever
  (`topics ∝ 1/√b`), it *fattens* each line (`2√(D·b)`, worsening the
  per-attester floor), and it fights the §2 `√D` sampler argument. Wrong layer
  for a topology problem; bucketing decouples topic count from the geometry.
- **Asymmetric assignment**: two independent index sets per delegate
  (`S_rows`, `S_cols`). Flexible for rectangular data (`n ≠ n'`), but our
  sizing in new-dal-parameters §2 assumes square data. Symmetric wins on
  simplicity.

## 5. Primitives & instantiation

The migration assumes the ZODA primitives are provided as a library (the scope
note in the [README](README.md)); this section records *which* library and the
concrete primitive choices. The plan is to use
[`starkdal`](https://github.com/murbard/starkdal)'s `zoda` crate, which
implements exactly the tensor variation described throughout these notes.

### What ZODA needs, and `starkdal`'s choices

| primitive | purpose | `starkdal` |
|---|---|---|
| **base field `F`** | the data and the whole square `Z` | **KoalaBear** `p = 2³¹ − 2²⁴ + 1` (4 B/element; radix-2-FFT-friendly, subgroup of size `2²⁴`) |
| **extension field `E`** | FS challenges + proof vectors only | **quintic** (degree-5), `\|E\| = p⁵ ≈ 2¹⁵⁵` (well past the `2n/\|E\|` soundness need) — a leanVM-bespoke type, *not* on crates.io |
| **systematic FFT Reed–Solomon over `F`** | build `Z`; reconstruct by erasure decoding | [`concrete-ntt`](https://github.com/zama-ai/concrete-ntt) (a Rust NTT crate) — **negacyclic** NTT with AVX2/NEON SIMD; `n` a power of two ≥ 32. ⚠️ negacyclic ⇒ **non-systematic** as-is (see "systematic (cyclic) encode" below) |
| **Merkle tree** over `F`-cells | `row_root`, `col_root`, page proofs | BLAKE3, domain-separated leaf/internal |
| **hash + Fiat–Shamir** | the two roots, `expand(H(row_root ‖ col_root))` | BLAKE3 (extendable output) + rejection sampling into `E` |
| diagonal/proximity linear algebra | the two proof-vector folds | EF dot products (§ proof-vector cost in the primer) |

The field + RS + Merkle trio is the part Octez lacks today; FS plumbing
itself is generic. Under the chosen hash direction below, the one extra
cryptographic primitive to expose in the protocol environment is **BLAKE3**
(alongside the existing Blake2B).

**Where the field comes from.** `starkdal`'s `zoda` crate does not pull the
field from crates.io — it re-exports it (`pub use backend::*`) from an in-repo
leanVM `backend` crate: `KoalaBear` is leanVM's fork of `p3-monty-31`, and the
degree-5 `E` is a leanVM-bespoke type. So an Octez integration vendors the small
self-contained closure (`zoda` + leanVM `koala-bear` + `field` + `utils`) as
path crates, keeping `concrete-ntt` and `blake3` as crates.io deps — see the
implementation plan (Phase 0) and "Ecosystem fallback" below.

### What Octez has today

Octez's DAL stack is BLS12-381 + KZG: it has the BLS scalar field, G1/G2
(`Bls12_381` via Rust FFI), FFT-RS over BLS scalars (in `cryptobox`), Blake2B,
and an established Rust ↔ OCaml FFI integration point (`src/rust_deps/`, as used
by `Bls12_381`, `rust_libcrux`, the Etherlink kernel, the RISC-V stack). It has
**no** small field, no RS over small fields, and no small-field
Merkle commitment. So the integration is a thin Rust crate (under `src/rust_deps/`)
re-exporting `starkdal`'s encode / open / verify / decode behind a narrow OCaml
API shaped like today's `Cryptobox`, with cstubs.

### Adaptation needed in `starkdal`: page-level row tree for pages

`starkdal` commits one whole line per Merkle leaf — perfect for sampling but
unable to open a sub-row page. Rollup refutation (§2) needs per-row inner trees
whose leaves are whole pages, under the same `row_root` (cell leaves were
rejected — they make the Merkle commit the dominant `O(n²)` cost of `encode`).
This is an additive change to the tree builder; the rest of `starkdal`'s
tree-building stays as-is.

### Adaptation needed in `starkdal`: systematic (cyclic) encode

`starkdal`'s encoder treats the data as polynomial *coefficients* and evaluates
them with a **negacyclic** NTT (`concrete-ntt`), so the encoded square is in
**evaluation form** — the data does **not** appear verbatim in `Z`. That suits
`starkdal`'s target (data-availability *sampling*, which needs only the
proximity test), but it breaks the **page openings** of §1/§2, which require the
data quadrant to be `X̃` *verbatim* (so a page is a plain Merkle inclusion of raw
`X̃` cells).

A *systematic* encode — the FFT low-degree extension this section's overview and
the [primer](zoda-primer.md) describe ("evaluate, on the size-`m` domain, the
degree-`<n` polynomial whose evaluations on the size-`n` *subdomain* are the
data") — needs the data subdomain **nested** inside the codeword domain.
Negacyclic domains of sizes `n` and `2n` are *not* nested (their points satisfy
`xⁿ = −1` vs `x²ⁿ = −1`), so a systematic encode needs a **cyclic** NTT over a
multiplicative subgroup instead. KoalaBear is 2-adic (a size-`2²⁴` subgroup), so
a cyclic radix-2 NTT supports the nested `size-n ⊂ size-2n` structure directly.
Trade-off to weigh: a cyclic NTT must be SIMD-tuned or it forfeits
`concrete-ntt`'s vectorised throughput (the ~660 MB/s reference below is the
negacyclic-SIMD figure), so the encoder's performance budget (§ Performance,
revisited at parameter-selection time) should account for it.

### Hash choice — BLAKE3 end-to-end

`starkdal` uses BLAKE3 throughout, and Tezos's PQ-DAL design **matches that**:
BLAKE3 for the encoder Merkle trees, BLAKE3 for the off-chain Fiat–Shamir,
BLAKE3 for `proof_digest`, and BLAKE3 exposed in the Tezos **protocol
environment** — the curated sandbox of primitives that in-protocol code
(`src/proto_*/lib_protocol/`) is allowed to call — so the page-proof verifier
(§2) re-checks Merkle paths against `row_root` with the same hash the trees
were built with.

Today the protocol environment exposes Blake2B (block / operation / contract
hashes, etc.) but not BLAKE3; adopting this direction means **adding BLAKE3
to that sandbox**. The export work itself is small — BLAKE3 has
battle-tested implementations, and the DAL code is changing anyway — but
once exposed, the primitive has to be audited, kept stable across protocol
versions, and implemented identically in every node that validates Tezos.
The choice has no soundness implications either way.

- *Pro (conceptual cleanness):* one hash function across the whole DAL stack
  — no mix at the encoder/protocol boundary, no library adapter, matches
  `starkdal` upstream as-is.
- *Pro (encoder throughput):* BLAKE3 (SIMD) is faster than Blake2B for the
  `m²`-cell tree at large slots; the encoder is uniformly faster.
- *Con (primitive footprint):* one more primitive in the protocol
  environment. Its only in-protocol consumer is the DAL page-proof verifier,
  but the primitive's protocol-level footprint is then permanent.

**Alternatives**

- **(a) Blake2B trees + BLAKE3 Fiat–Shamir (hybrid).** Build the Merkle
  trees with Blake2B (the hash is pluggable in `starkdal`/Plonky3-style
  trees); keep BLAKE3 for the off-chain Fiat–Shamir.
  - *Pro:* the protocol environment gains **no new primitive** — Blake2B is
    already there.
  - *Pro:* the encoder's FS hashing still gets BLAKE3's SIMD speed.
  - *Con:* two hash functions live side-by-side in the DAL stack — a
    conceptual mix and one more library adapter to write/maintain.
- **(c) Blake2B end-to-end.** Override `starkdal`'s BLAKE3 in *both* the
  tree builder and the FS hash-to-field.
  - *Pro:* one hash function (like the chosen direction) AND no new
    primitive in the protocol environment (like (a)).
  - *Con:* Blake2B is several times slower than BLAKE3 for the `m²` tree at
    large slots — visible in encoder throughput. Overrides `starkdal` in
    more places than (a), enlarging the library-adapter surface and the
    drift risk vs. upstream.

Whichever option, the hash must be applied **consistently** between the
encoder's trees and the protocol verifier — that consistency is what matters;
the picked function is otherwise soundness-neutral.

### Ecosystem fallback

If `starkdal` is unsuitable as a direct dependency, most of the same primitives
exist in **Plonky3** (`p3-koala-bear`, `p3-dft` FFT-RS, `p3-merkle-tree`,
`p3-challenger`) — a broader, production-tested STARK framework from which only
a slice would be used, at the cost of pulling a much larger dependency and
writing the page-level tree and Blake2B adapter ourselves. **Caveat:** stock
Plonky3 has no degree-5 extension for KoalaBear (only degree-4/8 binomial
extensions), so `starkdal`'s `|E| = p⁵` quintic would still have to be
vendored/ported on top — a Plonky3 base is not a drop-in replacement for the
field layer. `starkdal` is preferred precisely because it is already the tensor
variation with the right extension, nothing more.

### Performance (reference)

`starkdal`'s reported encode throughput is ~**660 MB/s** on a 64 MB slot
(32-core Graviton4), rising to ~700 MB/s at 256 MB. The encoder is
NTT-bound: it runs ~**6×** the base NTT work of a single pass — rate-½ row
encode × rate-½ column encode × **~1.5** for the two proof vectors — so the
proof vectors cost roughly +50% on top of the plain tensor encoding (the
"encoder cost of the proof vectors" the primer describes). These are upstream
benchmark figures, not yet measured in an Octez integration.

## 6. Repair & reconstruction (cell exchange)

Today's DAL self-heals by **whole-slot** reconstruction: a node with the
reconstruction threshold of shards (`1/redundancy_factor`) rebuilds the slot
polynomial and re-broadcasts the missing shards
([current-dal.md](current-dal.md), `amplificator.ml`). ZODA keeps the *idea* —
reconstruct and reseed — but repair becomes **per-line**, which flips both *who*
does it and *how*. (Background: recovery is an "or", §3 and
[zoda-vs-current-dal.md](zoda-vs-current-dal.md).)

### Per-line repair, by every node

**No node reconstructs the whole square for availability.** Each DAL node
repairs the lines it follows and rebroadcasts them on their topics; gossip heals
everyone else. This includes **bakers** — feasible precisely because per-line
repair is *light*, unlike today's whole-slot reconstruction (which is heavy, and
which is why today's attester profile opts out — `controller_profiles.mli`).

Two roles *do* hold the whole slot, but to **produce or consume** the data, not
to keep it available: the **producer** (it encodes the square) and the
**rollup-serving observer** (it must assemble the full slot to serve pages).
They repair per-line like everyone; they just also accumulate everything.

### The mechanism — cells at line intersections

Rows and columns are **independent codewords**, so a missing row's data lives
nowhere except as one cell inside each column. A row `r` is an RS codeword with
data dimension `n` (≈ `m/2` at rate ½), so **any `n` of its `m` cells rebuild
it**. Cell `(r, c)` is the `r`-th element of column `c`, so a holder of column
`c` serves it with a Merkle path to `col_root`. A node missing row `r`:

1. gathers cell `(r, c)` for `n` distinct columns from the nodes collecting them
   (known from the committee assignment, §4 — repair is **targeted**, not
   broadcast);
2. decodes the row, and **verifies** it (codeword + proof-vector consistency +
   `row_root` membership);
3. rebroadcasts it on the row's topic. Symmetric for a missing column.

This is **single-hop**: it assumes the orthogonal dimension is available. The
"no complete line in either dimension" case (mixed erasure) is **out of scope**,
so **no iterative decoder** is built. Bad cells are self-rejecting (a wrong cell
fails its Merkle path), so a node just needs `n` *valid* cells from `n` columns
each held by *some* honest, reachable peer — not `n` specific ones.

### Why cells are unavoidable

This is the §3 OR/AND distinction at the network layer. Availability is
satisfied by serving **one** dimension (reconstruction = OR — `n` columns
suffice), but a validator must **verify both** (proximity test = AND). So it
must verify a dimension that may never be served as whole lines — possible only
by fetching its **cells** from the orthogonal dimension. Without cell repair,
recoverable slots get marked unavailable on ordinary gossip gaps — a regression
on today's amplification. (Worked example: §3.)

### What it needs

- **Line stays the transmission + verification unit.** Per-cell gossip is a
  non-starter — a cell's Merkle proof (`≈ log₂(m²)·32 B ≈ 1 KB`) dwarfs its
  `b = 4 B`. Cells are only for *targeted* repair.
- **Page-level Merkle leaves in *both* dimensions**, so a page of a column proves
  against `col_root` (the row tree already does this for rollup pages, §2; repair
  extends it to the column tree). Cell-level leaves are rejected in both
  dimensions for the same `O(n²)` commit-cost reason (§2).
- **A pull (request/response) repair protocol** under the existing line gossip —
  the **PeerDAS** shape (gossip for bulk, req/resp for targeted fetch), *not*
  gossipsub overloaded for pull. The same protocol is the substrate a future
  light-DAS sampler reuses. Responses should support **batched multiproofs** (a
  peer returns several `(r, ·)` cells under shared `col_root` paths), since
  one-cell-at-a-time pays the ~250× proof overhead repeatedly.

### Cost

Rebuilding one line is **data-light** (≈ half a row of cells) but **fan-out
heavy**: its `n` cells come from the holders of `n` columns ≈ `ρ·v` ≈ half the
committee.

### Repair transport — the pull protocol (WIP, under validation)

> ⚠️ **WIP — design under validation.** Shape from the pull-protocol spike
> ([pull-protocol-spike/](pull-protocol-spike/)); D1/D2/D4 decided 2026-06-04,
> **D3 (fetch engine) resolved → bespoke 2026-06-05** by prototype. Not yet
> detail-reviewed; may change.

Today's DAL node is **push-only** (gossipsub + amplification) — no targeted
peer-pull. The robust result is the **two-plane split**: keep gossip as the push
plane, add **a request/response arm as the targeted-pull plane**, fed by
committee-derived discovery.

- **Transport arm (D4 = wrapper, settled):** `Request_*`/`Response_*` variants,
  added by **wrapping the transport `'msg` as `Gossip of p2p_message | Dal_pull
  of dal_pull_message`** — the shared `lib_gossipsub` type is untouched. Plus
  encoding tags and a demux in the inbound loop (`Gossip` → the GS worker
  unchanged; `Dal_pull` → the repair subsystem; `Request_*` served from the local
  store). **No version-compat work** — brand-new network, pull baked in from day
  one. Targeted send already exists (`P2p.send`); only request↔response
  *correlation* is new.
- **Fetch engine (D3 = bespoke, decided):** a purpose-built scheduler that turns
  "I need these cells" into custodian-targeted requests with
  retry/timeout/cooldown/dedup. `lib_requester` was the alternative but fits
  awkwardly — it retries a *fixed* key against a *global* peer pool, whereas ZODA
  repair needs per-cell **custodian targeting** and **"any `n` of `m`"
  substitutability** (a dead custodian → fetch a *different* column's cell, not
  retry the same one). A throwaway prototype settled it: the bespoke engine is
  **~340 sloc** (mirroring Celestia's `shrex_getter` loop + borrowing
  `lib_requester`'s dedup/read-through ideas) with no drift toward the library,
  whereas the `lib_requester` path would still cost ~275 new lines *and*
  re-implement the substitutability wrapper. The transport arm and the
  repair-layer "any `n` of `m`" policy are the same either way.
  ([pull-protocol-spike/recommendation.md](pull-protocol-spike/recommendation.md) D3.)

Decided parameters:

- **Fetch unit = cell (D1).** Key = a cell; "repair row `r`" = `n` cell fetches;
  cells mapping to one custodian are batched into a single request → one
  **batched multiproof** response, split per cell on receipt.
- **Custodian discovery = subscription table (D2).** To fetch cell `(r,c)`:
  `column c → topic {slot_index, Col_of_Z, π⁻¹(c)} → its subscribers` over
  **all** connected peers (`peers_per_topic_map`, *not* the gossip mesh). Because
  topics are now keyed by line (§4), the holders of column `c` *are* that topic's
  subscribers — no `column → pkh` indirection; the repairer composes the public
  per-level permutation `π` (§4 "Topic stability") to map the physical column to
  its virtual topic. That set is the eligible-peer set; fallback is
  discover-then-connect when no connected peer covers the topic. (With bucketing,
  the topic is `{slot_index, Col_of_Z, bucket(π⁻¹(c))}`.)

Borrowed from PeerDAS/shrex (spike): self-verifying cells (verify before next;
**blacklist** liars vs **cooldown** slow/missing peers); **rate-limit by
withholding, not erroring** + a two-level token bucket + per-request memory
reservation (`lib_p2p` has none — net-new); **random-delayed reconstruction** to
avoid a thundering herd. The same pull plane is the substrate a future light-DAS
sampler reuses. Detail + sources:
[pull-protocol-spike/recommendation.md](pull-protocol-spike/recommendation.md).

### Prior art

- **PeerDAS** ([EIP-7594](https://eips.ethereum.org/EIPS/eip-7594)): gossip +
  req/resp transport, reconstruct-then-cross-seed — the model for our transport
  and reseed-via-gossip. (PeerDAS is 1-D, so its reconstruction is whole-dimension,
  not per-line.)
- **Celestia Fibre** ([fibre.md](fibre.md)): 1-D, **no** peer reconstruction at
  all (clients upload to paid FSPs, decode on read) — the encoding cousin, not a
  repair model.

Both are 1-D, so neither does cross-dimension line repair; but ours is the
*simple* single-hop kind (decode one line from the orthogonal cells), explicitly
**not** the iterative 2-D decoder.

### Consequences & cross-references

- Extends §2's page-level row-tree adaptation to the **column trees too**.
- Adds a **request/response repair subsystem** to the network layer (§4),
  distinct from push gossip — **net-new** (the DAL node has no targeted-pull
  today), with the decided shape (transport arm + a **bespoke fetch engine**,
  not `lib_requester`; see "Repair transport — the pull protocol" above). The
  decode itself is simple (single-hop, no iterative decoder), so the residual
  work is the transport arm + the bespoke fetch engine + rate-limiting.
- The whole-slot `∝ D` RAM cost and the `≈ ρ·v` holders-to-reach attach to the
  **producer / rollup-serving observer**, not the per-line repair fabric — see
  [new-dal-parameters.md](new-dal-parameters.md) §4–§5.
