# The availability predicate: counting attestations under Byzantine attesters

Once encoding-validity is established only at attestation ([design.md](design.md)
§1, §3), the `slot_available` predicate carries the whole safety burden: a slot
it marks available must be *reconstructible by honest parties*, even when a
Byzantine coalition lies. This note fixes **how attestation bits are counted into
that predicate**, and shows the counting rule — not just the threshold value — is
what decides soundness. The upshot: the value `T ≈ 80 %` in
[design.md](design.md) §3 is right, but only under a counting rule that keeps the
per-line coverage factor `k` out of the count. The **distinct-union** rule
written in [design.md](design.md) §3 is *not* such a rule; the `Σ` rule in
[attestation-interface.md](attestation-interface.md) Track B is, but with a
mis-scaled threshold.

Background: [design.md](design.md) §3 (the two-threshold, two-bit predicate),
[appendix-e-soundness.md](appendix-e-soundness.md) (what a passed proximity test
certifies), [current-dal.md](current-dal.md) (KZG assigns each shard to exactly
one attester — the property we recover here). The KZG side of this analysis lives
in two notes:
[*A Data-Availability Layer (DAL) without sampling (temporary for a PoC or a v1)*](https://hackmd.io/g8l2M47eR1eN2WNB-m_6Rg)
(the trust model and the threshold `t` for the 1-D KZG DAL) and
[*Estimating the number of honest attesters*](https://hackmd.io/TbiSNGg9SJiq-x5fU_yg4w)
(the binomial over the committee assignment this note generalises).

## Setup and notation

Work per dimension (rows; columns are symmetric under `n = n'`, `m = m'`). Reuse
from [design.md](design.md)/[appendix-e-soundness.md](appendix-e-soundness.md):

| symbol | meaning |
|---|---|
| `m` | lines in the dimension (`m = 2n` at rate ½) |
| `ρ` | RS rate `= n/m`; **reconstruction floor** — any `ρ·m = n` lines of one dimension rebuild `Z` (the OR of §3). `ρ = ½` at rate ½ |
| `k` | `dal_topic_coverage` — each line sits in ≈ `k` delegates' assigned sets; `|S_pkh| = ⌈k · stake · m⌉` (design §4) |
| `T` | per-dimension threshold (`T_row`, `T_col`) |

New notation for this note:

| symbol | meaning |
|---|---|
| `V = H ⊔ B` | the DAL committee, partitioned into honest (`H`) and Byzantine (`B`) delegates |
| `f, β` | honest stake fraction `f = stake(H)` (the KZG notes' `f`), and Byzantine `β := stake(B) = 1 − f` |
| `assigned(a) ⊆ {1..m}` | delegate `a`'s assigned lines (`rows_assigned(a)` of §3) |
| `M := Σ_{a∈V} \|assigned(a)\|` | total committee assignment `≈ k·m` (design §4) |
| `A ⊆ V` | delegates that set the (row) bit for the slot |
| `count(A) ∈ [0,1]` | the **accounting functional** — a rule's normalised tally; `slot_available ⇔ count(A) ≥ T` for each dimension |
| `λ` | committee-assignment soundness parameter (bits); we require the failure probability `≤ 2⁻λ`. Target e.g. `2⁻³⁰ ≈ 10⁻⁹` (the KZG notes' target), raisable. **Independent of `k`**; driven arbitrarily small by large `m` (below) |

The KZG correspondence (its notation → ours; comparing with the two notes above,
chiefly *Estimating the number of honest attesters*): shards `s ↔ m`, erasure
factor `α ↔ 1/ρ` (so reconstruction floor `1/α ↔ ρ`), threshold `t ↔ T`, honest
fraction `f` unchanged, "min malicious shards" `c ↔ (1−T+ρ)·m`. The only
parameter that changes going KZG→ZODA is the reconstruction floor, `1/8 → ½`.

## The property

> **Availability soundness (safety).** For *any* Byzantine coalition of stake
> `β`: if `slot_available` holds, then honest delegates collectively hold
> `≥ ρ·m` distinct lines of some dimension — hence an observer can pull them and
> reconstruct `Z` — except on a `≤ 2⁻λ` fraction of line assignments.
>
> **Availability liveness (completeness).** If the data is honestly distributed
> (every honest delegate receives its assigned lines), then `slot_available`
> holds.

The *line assignment* is which lines each delegate is accountable for — the
per-cycle topic assignment ([step-9a](step-9a-topic-assignment.md), §4) composed
with the per-slot line permutation ([step-9b](step-9b-line-assignment.md)). It is
not literally random but *pseudorandom* in the on-chain seed, which the adversary
cannot predict or bias (§4 "assignment unpredictability"), so the bound models it
as a stake-proportional draw. A `≤ 2⁻λ` fraction of draws are "bad" — they hand
the coalition enough lines to push the count past `T` on non-reconstructible
data; `λ` is fixed independently of the assignment, and large `m` drives that
fraction below any target (below).

Two remarks tie this to the rest of the design:

- **The reconstruction floor is high under ZODA, so `T` has little room.** The
  *reconstruction floor* is the fraction of one dimension needed to rebuild the
  data — the code rate `ρ`. `T` must sit **above** it: soundness has to force
  enough *honest* lines into the count to reconstruct (`≥ ρ·m`), and a coalition
  can forge a `β`-fraction of the count (below), so the honest part is only
  `T − β` — hence `T ≥ ρ + β`. KZG's floor is `1/8` (`redundancy_factor = 8`),
  leaving wide margin; ZODA's is `½`, so already at `β = 0.2` soundness needs
  `T ≥ 0.7`, close to the ceiling `1` and to the liveness bound `f` (honest
  delegates cover only their own stake share, so `T ≤ f`; below). That
  tightness (`½` vs `1/8`) is the sole reason the threshold is a real
  sub-decision (§3 "tighter under ZODA than today").

- **Availability is the AND; soundness only needs the OR.** `slot_available`
  requires *both* dimensions to reach their threshold `T` (§3), which certifies
  both are *verified*. The soundness statement above only claims *one* dimension
  reconstructs — which the AND grants a fortiori.
  Moreover, for encoding verification the [appendix-e](appendix-e-soundness.md)
  bound needs only `|S| ≈ 193` honestly-verified lines per dimension for its
  crypto-soundness target of `2⁻⁸⁰`, where for availability soundness needs (by
  definition) `≥ ρ·m` honestly-held, verified lines. As `ρ·m ≫ 193` (take for
  instance `n = 16 384`), the binding constraint is the reconstruction floor
  `ρ`, not the verification sample size `|S|`.


## What an attestation bit certifies

- **Honest** `a`, `row_bit = 1` ⟹ `a` holds and verified *all* of `assigned(a)`
  (§3's all-or-nothing bit) ⟹ each of those lines is retrievable from an honest
  node.
- **Byzantine** `a`'s bit ⟹ nothing: it may set `1` on lines it never fetched.

So the only lines *known* available are `⋃_{a∈H∩A} assigned(a)`. The protocol
cannot see the `H`/`B` split, so `count(A)` is computed over the whole `A ⊇ H∩A`.
Soundness is therefore entirely a question of **how much a coalition of stake `β`
can push `count` up on its own**, and liveness of **how far honest delegates can
push it net of Byzantine interference.**

## The accounting must be adversary-proportional

Define two quantities of a counting rule `count` — its **forge** `φ` (what a
Byzantine coalition can fake on its own) and its **reach** `γ` (what honest
delegates alone attain):

```
φ := max over Byzantine strategies of count(B)      (no honest data at all)
γ := min over Byzantine strategies of count(H)      (honest data fully delivered)
```

The two properties then reduce to two inequalities on `T`, per dimension:

```
soundness :  T ≥ ρ + φ      (Byzantine can fake φ; honest must be forced to supply the rest, ≥ ρ)
liveness  :  T ≤ γ          (honest alone must clear the bar)
```

feasible ⇔ `ρ + φ ≤ γ`. The **obvious** coalition strategy — every Byzantine
delegate sets all its bits — already contributes its full stake share, so
`φ ≥ β`; honest delegates alone cover their share, so `γ ≤ f`. A counting rule is
**usable** exactly when the coalition can do no *better* than that obvious
strategy — `φ = β` (and `γ = f`): a coalition of stake `β` moves the normalised
count by `≈ β` and no more (a `β`-Lipschitz functional). `φ`, `γ` are defined as
a max/min over *all* strategies precisely because a badly-chosen rule lets a
cleverer strategy inflate `φ` well past `β` (the distinct-union rule below:
`φ = 1−(1−β)ᵏ ≫ β`). With `φ = β`, `γ = f`, the general `T ≥ ρ+φ`, `T ≤ γ`
specialise to the earlier `T ≥ ρ+β`, `T ≤ f`:

```
                ρ + (1−f) ≤ T ≤ f            feasible ⇔ f ≥ (1+ρ)/2.
```

At **rate ½ (ρ = ½)** the window is `T ∈ [ρ+β, f] = [1.5−f, f]`, non-empty iff
`f ≥ 75 %` (equivalently `β ≤ 25 %`). E.g. `f = 0.8` (`β = 0.2`) gives
`T ∈ [0.70, 0.80]`; its upper end `T = 0.80` is [design.md](design.md) §3's
default — the soundness margin over the floor is then `T − ρ = 30 pp` (§3's
"~30 pp margin at 80 %"), and it sits at the liveness edge `T = f`, so it needs
the honest cohort at ~80 %. Rate ⅓ (`ρ = ⅓`) relaxes the feasibility bar to
`f ≥ 66.7 %` (§3's rate-⅓ option), at a wider square.

**Pick `T` in the interior**, not at an edge. The exact `2⁻λ` constraint is a
binomial tail: with owner-honesty i.i.d., the honest line count `X ~ Binomial(m,
f)`, soundness fails iff `X ≤ (1−T+ρ)m` and liveness iff `X < T·m` — the KZG
*Estimating…* note's `Σ_{i≤c} fⁱ(1−f)^{m−i}\binom{m}{i}` with `c = (1−T+ρ)m`, set
`≤ 2⁻λ`. This is where `λ` (not `k`) enters: it is the committee-assignment
security parameter, and it is *cheap* because `m` is large. For real `m`
(`m = 2n`, `n ≥ 32`; `m = 32 K` at `n = 16 K`) the standard deviation
`√(mf(1−f)) ≈ 72` is sub-percent of `m`, so pushing each tail below `2⁻λ` costs
only ~1 pp of inward margin on `T`, and the mean-field window `[ρ+β, f]` governs.
A midpoint `T ≈ (ρ + 1)/2` (e.g. `0.75` at rate ½) sits ~20 σ inside both tails
— astronomically below any sane `λ` — while `T = 0.80` favours soundness but sits
at the liveness edge for `f = 0.8` (needs honest strictly above 80 %), which is
why §3 says "revisit if the honest cohort is routinely under 80 %."

## Two rules that satisfy it

**Volume-sum (normalise by the total assignment `M`).**

```
count_Σ(A) = ( Σ_{a∈A} |assigned(a)| ) / M          ,   slot_available ⇔ count_Σ ≥ T
```

Byzantine contribute at most their share of `M`: `count_Σ(B) ≤ β`, so `φ = β`.
The soundness bound is not merely "distinct union ≥ T" — it is tighter. Since a
line has `≤ k` assignees, `Σ_{a∈A}|assigned(a)| ≤ k · |covered(A)|`, but more
usefully the *honest* volume lower-bounds the *honest distinct* coverage:

```
count_Σ(A) ≥ T  and  count_Σ(B) ≤ β
  ⟹  honest volume ≥ (T−β)·M      ⟹  |⋃_{a∈H∩A} assigned(a)| ≥ (T−β)·m
```

(each honest-covered distinct line contributes `≤ k` to the honest volume, and
`M ≈ km`, so dividing by `k` turns the volume bound into the distinct bound).
Thus `T ≥ ρ + β ⟹` honest distinct coverage `≥ ρ·m ⟹` reconstructible. `γ = f`
(all honest attest ⟹ `count_Σ = f`). This is the [attestation-interface.md](attestation-interface.md)
Track B `Σ`, **fixed**: its threshold must be `T·M` (≈ `T·k·m`), not the `T·m`
written there — otherwise it fires at `T/k` of the volume (the mis-scaling
[design.md](design.md) §3 rightly flags).

**Single-accountable (multiplicity 1).** Designate one *owner* per line,
`own : {1..m} → V`, and count only owners' bits:

```
count_1(A) = |{ ℓ : own(ℓ) ∈ A }| / m
```

`φ = β` (Byzantine own `β·m` lines), `γ = f`. This is *exactly today's KZG
accounting* — [current-dal.md](current-dal.md): "each shard … is assigned to only
one endorser" — and is the `k = 1` / `M = m` instance of the volume-sum. The
`k − 1` other holders of each line still gossip and repair it (§4, §6); they just
do not vote on it.

Both reduce to the same object — a stake-weighted tally of the attesting
delegates compared to the threshold — and give the same window `[ρ+β, f]`. They
differ in what feeds the tally and how tightly it tracks *distinct* coverage:

- **Volume-sum** reuses the committee's existing `|assigned(a)|`, so no new state
  ([attestation-interface.md](attestation-interface.md) Track B with the
  corrected `T·M` threshold). It recovers distinct honest coverage only through
  `distinct ≥ volume / (max per-line coverage)`, so soundness in fact needs
  `T ≥ ρ·(max/avg coverage) + β` — a minor caveat when coverage is near-uniform
  (whales cover every line), a real one if it is skewed.
- **Single-accountable** makes the tally *equal* the distinct coverage
  (multiplicity 1, no coverage-skew slack), at the cost of a per-slot **owner
  map** `own`. `φ = β`, `γ = f` hold only if `own` (i) picks each line's owner
  from its actual assignees `{a : ℓ ∈ assigned(a)}` (so the owner can verify and
  vote), (ii) is **stake-balanced**, `|own⁻¹(a)| ≈ stake(a)·m`, and (iii) is as
  unpredictable/unbiasable as the assignment itself — a pseudorandom pick among
  `ℓ`'s assignees gives all three. The degenerate map is exactly the failure
  mode you'd expect: send every line to one delegate and a Byzantine owner forges
  the whole slot (`φ = 1`), while an offline honest one sinks it (`γ = 0`).
  Structural cost: each line's vote rests on that single owner — the `k−1` other
  holders still gossip and repair it (§4, §6) but do not vote — so owner
  unavailability bites liveness harder than a volume rule does.

## Rules that do not

Placed here for completeness — the point above is the fix, not these.

At `f = 0.8` (`β = 0.2`), `k = 8`, `ρ = ½`, per dimension:

| rule | `count` | forge `φ` | reach `γ` | window `[ρ+φ, γ]` |
|---|---|---|---|---|
| **single-accountable** | distinct owned, `÷ m` | `β = 0.20` | `f = 0.80` | `[0.70, 0.80]` ✓ |
| **volume-sum** | Σ`\|assigned\|`, `÷ M` | `β = 0.20` | `f = 0.80` | `[0.70, 0.80]` ✓ |
| **distinct-union** (design §3) | `\|⋃ assigned(a)\| ÷ m` | `1−(1−β)ᵏ = 0.83` | `1−(1−f)ᵏ ≈ 1.0` | `[1.33, 1.0]` ∅ |
| **unanimity** ("all `k`") | all-`k`-attested, `÷ m` | `βᵏ ≈ 0` | `(1−f)`… `= fᵏ = 0.17` | `[0.50, 0.17]` ∅ |
| **under-scaled Σ** (interface Track B) | Σ`\|assigned\|`, `÷ m` cmp `T` | fires at `T/k` volume | — | degenerate |

- **Distinct-union counts each line once, and one Byzantine assignee suffices to
  count it.** A coalition of stake `β = 0.2` owning a place in `1−(1−β)⁸ ≈ 83 %`
  of lines drives `count_∪ ≈ 0.83 > T = 0.8` **with zero honest data** — a
  non-reconstructible slot certified available. The functional is not
  `β`-Lipschitz (`0.2` of stake moves it by `0.83`); no `T < 1` rescues it at
  `k = 8`. Contrast the volume-sum on the same input: `count_Σ = β = 0.2 < 0.8`,
  correctly rejected. The distinction is **distinct-vs-volume counting** — union
  credits a whole line to a single attester; volume caps a coalition at its
  stake.
- **Unanimity** inverts the failure: `φ = βᵏ ≈ 0` (great soundness) but any one
  Byzantine-or-offline assignee among the `k` suppresses a line, so
  `γ = (1−β)ᵏ ≈ 0.17` — liveness dies. (This is the direction one reaches for on
  a pure "require the `k`" intuition; it over-corrects.)
- A `q`-of-`k` middle rule needs a per-line honest *majority among `k` random
  assignees* — high variance at `k = 8`, and dominated by `k = 1`
  (single-accountable).

## Consequences

- **The threshold arithmetic (`T ≈ 80 %`, `f ≥ 75 %`) is valid only after the
  count is made adversary-proportional.** Either scale
  [attestation-interface.md](attestation-interface.md) Track B's sum threshold to
  `T·M` (`≈ T·k·m`), or replace [design.md](design.md) §3's distinct-union with a
  single-accountable owner map. Until then the two documents disagree, and the
  union version is unsound at `k > 1`.
- **`k` is a dissemination/repair device, not an accountability one.** Keep it in
  the gossip mesh and per-line repair (§4, §6); keep it out of `count`.
- **Reach `γ = f` assumes honest delegates can actually set their bit.** The bit
  is all-or-nothing per delegate (§3): one missing assigned line ⟹ `row_bit = 0`
  ⟹ that delegate's whole volume drops from the count. So gossip gaps depress `γ`
  below `f` — this is the empty-bitset failure — and per-line repair (§6) is what
  lets a lagging delegate reconstruct its missing line and restore its
  contribution, i.e. what makes the AND-availability track the OR-recoverability.
- **Re-audit target.** Since encoding-validity rests entirely on this quorum (§1,
  §3 "Encoding-validity is established here, not at publish"), the counting
  functional and its threshold are the load-bearing safety check and should be
  reviewed as such — including the whale cap (`stake ≥ 1/k` saturates at `m`,
  §4), which makes assignment sub-proportional and slightly perturbs `φ`, `γ`
  away from `β`, `f` for whale-heavy coalitions.
