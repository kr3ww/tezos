# The availability predicate: counting attestations under Byzantine attesters

Once encoding-validity is established only at attestation ([design.md](design.md)
§1, §3), the `slot_available` predicate carries the whole safety burden: a slot it
marks available must be *reconstructible by honest parties*, even when a Byzantine
coalition lies. The predicate has the shape

```
slot_available  ⇔  count(A) ≥ T        (per dimension)
```

where `A` is the set of delegates that attested and `count : 2^V → [0,1]` is a
normalised tally. **`count` is the object to be designed** — the whole question of
this note is *which function `count` (and threshold `T`) makes the predicate both
sound and live*:

- **safety / soundness:** `count(A) ≥ T ⟹ the slot is reconstructible from honest
  holders`, for *any* Byzantine coalition;
- **completeness / liveness:** honest data delivered `⟹ count(A) ≥ T`.

The headline result: the natural "**distinct union**" tally of
[design.md](design.md) §3 is **not** a good `count` — a *single* large staker can
drive it past any `T` alone. The fix is a tally in which each delegate contributes
**≈ its stake** (a *stake-weighted sum*, or the KZG-style *single-accountable*
rule); then `T ≈ 80 %` works, as in the KZG era. The coverage factor `k` stays valuable for
dissemination, for honest liveness, and for fault *detection* (§4) — it must just
not enter the availability tally.

> This is the third cut. The first dismissed the union with a loose additive
> bound; the second over-corrected, "rehabilitating" it at a high `T` using the
> *diffuse* coverage `1−(1−β)^k`. Both missed the real point (below): the
> adversary **concentrates**, and a single delegate's coverage is `k·stake`, not
> `1−(1−stake)^k`.

Background: [design.md](design.md) §3 (the two-threshold, two-bit predicate) and
§4 (the `f^k` detection margin), [appendix-e-soundness.md](appendix-e-soundness.md)
(what a passed proximity test certifies), [current-dal.md](current-dal.md) (KZG
assigns each shard to exactly one attester — the rule we land on). The KZG analysis
lives in
[*A Data-Availability Layer (DAL) without sampling*](https://hackmd.io/g8l2M47eR1eN2WNB-m_6Rg)
(trust model, threshold `t`) and
[*Estimating the number of honest attesters*](https://hackmd.io/TbiSNGg9SJiq-x5fU_yg4w)
(the binomial).

## Setup and notation

Work per dimension (rows; columns symmetric under `n = n'`, `m = m'`). Reuse from
[design.md](design.md)/[appendix-e-soundness.md](appendix-e-soundness.md):

| symbol | meaning |
|---|---|
| `m` | lines in the dimension (`m = 2n` at rate ½) |
| `ρ` | RS rate `= n/m`; **reconstruction floor** — any `ρ·m = n` lines rebuild `Z` (§3 OR). `ρ = ½` at rate ½ |
| `k` | `dal_topic_coverage` — a delegate of stake `σ` is assigned `\|S_pkh\| = ⌈k·σ·m⌉` lines (design §4) |
| `T` | per-dimension threshold (`T_row`, `T_col`) |

New notation:

| symbol | meaning |
|---|---|
| `V = H ⊔ B` | committee, honest `H` ⊔ Byzantine `B` |
| `f, β` | honest stake `f = stake(H)`; Byzantine `β := stake(B) = 1 − f`. **Beware:** design.md §4's `f` is the *colluder* fraction — that `f` is our `β` |
| `assigned(a) ⊆ {1..m}` | `a`'s assigned lines (`rows_assigned(a)`, §3); `\|assigned(a)\| = ⌈k·stake(a)·m⌉` |
| `A ⊆ V` | delegates that set the (row) bit |
| `count(A) ∈ [0,1]` | the tally to be designed; `slot_available ⇔ count(A) ≥ T` |
| `cov(g)` | `= 1 − (1−g)^k`: distinct-line coverage of a cohort of stake `g` **spread over many small delegates** (used for honest liveness only) |
| `λ` | soundness parameter (bits), where a *random* assignment gives a tail; see the appendix (*Toward a theorem*) |

KZG correspondence: shards `s ↔ m`, erasure factor `α ↔ 1/ρ` (floor `1/α ↔ ρ`),
threshold `t ↔ T`, honest fraction `f` unchanged, "min malicious shards"
`c ↔ (1−T+ρ)·m`. The one parameter that moves KZG→ZODA is the floor, `1/8 → ½`.

## The crux: a delegate's coverage is `k ×` its stake

`|assigned(a)| = ⌈k·stake(a)·m⌉`, so a delegate of stake `σ` is assigned a line
**fraction `min(1, k·σ)`** — *all* lines once `σ ≥ 1/k` (12.5 % at `k = 8`: the
§4 "whale"). This single fact cuts two ways, and the asymmetry is the whole story:

- **Liveness (many small honest delegates).** A diffuse honest cohort of stake `g`
  covers `cov(g) = 1 − (1−g)^k` distinct lines, so covering `ρ` needs honest stake
  only `g* = 1 − (1−ρ)^{1/k} ≈ ρ/k` (the naive `ρ/k`, nudged up for the
  collisions among its `k` assignments). Cheap — good.
- **Safety (worst-case adversary concentrates).** The adversary does *not* spread:
  a *single* Byzantine delegate of stake `σ` already covers `min(1, k·σ)`. A
  **whale** (`σ ≥ 1/k`, i.e. ≥ 12.5 % at `k = 8`, §4) is assigned **every** line,
  so its lone attestation covers **100 %**; a large sub-cap staker still covers
  `k·σ` (e.g. 96 % at `σ = 12 %`). The diffuse `cov(β)` (e.g. 0.64 at `β = 0.12`)
  is the adversary's *best-case* dispersion and is irrelevant; the operative forge
  is set by the *largest* Byzantine delegate.

A `count` is sound only if it does **not** let a delegate's contribution grow with
`k` like its coverage does.

## The property

> **Availability soundness (safety).** For *any* Byzantine coalition of stake `β`:
> if `slot_available` holds, then honest delegates collectively hold `≥ ρ·m`
> distinct lines of some dimension — hence an observer can pull them and
> reconstruct `Z` — except on a `≤ 2⁻λ` fraction of line assignments (the `2⁻λ`
> is deterministically 0 for the stake-sum in the grinding-robust corner; see
> the appendix for exactly when it is needed).
>
> **Availability liveness (completeness).** If the data is honestly distributed
> (every honest delegate receives its assigned lines), then `slot_available`
> holds.

The *line assignment* — which lines each delegate is accountable for
([step-9a](step-9a-topic-assignment.md) ∘ [step-9b](step-9b-line-assignment.md),
§4) — is pseudorandom in the on-chain seed, unpredictable/unbiasable by the
adversary (§4 "assignment unpredictability"). That unpredictability is
load-bearing and shared with the detection axis (below).

Two framing remarks:

- **The floor is high, so `T` is high either way.** The reconstruction floor is
  the code rate `ρ`; `T` must clear it by a margin (below). KZG's floor is `1/8`,
  leaving wide room; ZODA's is `½`, so `T` lands around `0.8` (§3 "tighter under
  ZODA than today").
- **Availability is the AND; soundness only needs the OR.** `slot_available`
  needs *both* dimensions ≥ `T` (§3, so both *verified*); soundness claims only
  *one* reconstructs, which the AND grants a fortiori. Verification is slack next
  to reconstruction: [appendix-e](appendix-e-soundness.md) needs only `|S| ≈ 193`
  verified lines/dimension for `2⁻⁸⁰`, whereas clearing `T` already leaves
  `≥ ρ·m = n` honest verified lines (e.g. `16 384`), `≫ 193`.

## What an attestation bit certifies

- **Honest** `a`, `row_bit = 1` ⟹ `a` holds and verified *all* of `assigned(a)`
  (§3's all-or-nothing bit) ⟹ each of those lines is retrievable from an honest
  node.
- **Byzantine** `a`'s bit ⟹ nothing.

So the only lines *known* available are `⋃_{a∈H∩A} assigned(a)`; the protocol
cannot see the `H`/`B` split, so `count(A)` is over all of `A`. For any candidate,
write **forge** `φ = max_B count(B)` (no honest data) and **reach**
`γ = min_B count(H)` (honest data delivered): safety needs `T ≥ ρ + φ`,
liveness needs `T ≤ γ`, feasible iff `ρ + φ ≤ γ`.

## Why the distinct union fails: one big staker

```
count_∪(A) = |⋃_{a∈A} assigned(a)| / m
```

A lone delegate `a` already makes `count_∪({a}) = |assigned(a)|/m = min(1, k·σ)`.
So its **forge is `min(1, k·σ_max)`**, `σ_max` the largest Byzantine stake: a
single Byzantine **whale** (`σ ≥ 1/k`) drives `count_∪ = 1` with **zero honest
data** (a large sub-cap staker reaches `k·σ`, e.g. 0.96 at `σ = 12 %`). It can
therefore declare *any* slot — even one it never received — available. **No
`T < 1` is safe**, and raising `k` only lowers the `1/k` whale bar, making it
worse. (This one-line refutation dominates the diffuse-coalition `1−(1−β)^k`
argument the earlier cuts fussed over — `cov(β)` is the *least* coverage a stake
`β` can have, not the most.)

The defect is structural: `count_∪` credits a delegate its *whole* assigned set,
which is `k·σ` — so it is not bounded by stake. Any sound rule must cap a
delegate's contribution at `≈ σ`.

## The fix: count each delegate at its stake

Two rules do this; both give `φ = β`, `γ = f`, hence

```
ρ + (1−f) ≤ T ≤ f      feasible ⇔ f ≥ (1+ρ)/2   (⇔ β ≤ (1−ρ)/2).
```

At **rate ½**: `f ≥ 75 %` (`β ≤ 25 %`), and e.g. `f = 0.8 ⇒ T ∈ [0.70, 0.80]` —
the `0.80` endpoint is [design.md](design.md) §3's default (margin `T − ρ = 30 pp`
over the floor; sits at the liveness edge `T = f`). Rate ⅓ relaxes the bar to
`f ≥ 66.7 %`.

**Stake-weighted count.** Weight each attesting delegate by its **stake** `σ_a`
(the committee weight the protocol already holds), *not* by its (capped)
assigned-line count:

```
count_σ(A) = Σ_{a∈A} σ_a ,    slot_available ⇔ count_σ ≥ T
```

Then `φ = Σ_{a∈B} σ = β` and `γ = f` hold **exactly**, whales included — a whale
counts for its stake `σ`, not for the `min(1, k·σ)` lines the union credits it.
Reconstruction follows from `g_H := ` honest attesting stake `≥ T − β`: honest
delegates hold their *full* assigned sets, so honest-held distinct lines are
`cov(g_H)·m` if the assignment spreads (un-grindable) or `≥ g_H·m` in the
worst case (adversarial clustering). This gives **two thresholds** —
`T ≥ β + g*` with `g* = 1−(1−ρ)^{1/k} ≈ ρ/k` (tight, needs un-grindability + a
`λ`), or the grinding-robust `T ≥ ρ + β` (conservative, `λ`-free) — the ends of a
determinism-vs-tightness trade (see the appendix).

*As `Σ|assigned|` (Track B).* [attestation-interface.md](attestation-interface.md)
tallies `Σ_a |assigned(a)|`, which **equals** `count_σ` below the whale cap
(`|assigned|/M = kσm/km = σ`, `M := Σ|assigned|`). Two fixes make it correct:
normalise by `M` with threshold `T·M` (the written `T·m` fires at `T/k` of the
volume); and stay **below the cap**, `σ_max ≤ 1/k` — above it a capped *honest*
whale shrinks `M` and inflates the Byzantine *volume* share to `k·β/(1+k·β)`
(`≈ 0.62` at `k=8, β=0.2`, vs. `β = 0.2`). Whether that inflation actually forges
availability is **rate-dependent**, though: it fires only when the share clears the
safety window `ρ+β` — not merely `β`. At rate ½ (`β ≤ ¼`) it does *not* —
`0.62 < 0.70` — so the whale cap is belt-and-suspenders there; near rate ⅓ it does
— `k·β/(1+k·β) ≈ 0.73 > 0.67` — so the cap is load-bearing at lower rates. (Both
machine-checked in the Lean formalization; the bare `≫ β` framing overstates the
hazard at the shownet rate.) Weighting by `σ_a` directly removes the second fix at
any rate.

**Single-accountable (multiplicity 1).** Designate one *owner* per line,
`own : {1..m} → V`, and count only owners:

```
count_1(A) = |{ ℓ : own(ℓ) ∈ A }| / m
```

Exactly today's KZG accounting ([current-dal.md](current-dal.md)); the tally
*equals* the distinct owned-coverage. `φ = β`, `γ = f` hold only if `own`
(i) picks each line's owner from its actual assignees `{a : ℓ ∈ assigned(a)}`,
(ii) is **stake-balanced**, `|own⁻¹(a)| ≈ stake(a)·m` (so a whale owns `≈ σ·m`
lines, its stake share, not all `m` — no cap issue since `σ·m ≤ m`), and (iii) is
unpredictable — a pseudorandom pick among `ℓ`'s assignees gives
all three. The degenerate map (all lines → one delegate) is the failure to avoid:
a Byzantine owner forges everything (`φ = 1`), an offline honest one sinks it
(`γ = 0`) — the same concentration hazard as the union, now a design constraint on
`own`. Cost: each line's vote rests on that single owner (the `k−1` other holders
gossip/repair it, §4/§6, but do not vote).

Both count a delegate at `≈ σ`; the difference is the stake-sum needs no owner map
(just the committee weights) while single-accountable's tally is exactly the
distinct coverage.

## `k` still helps — just not in the tally

Keeping `k` out of `count` does **not** waste it; `k` earns its place elsewhere,
all via the "**∃ honest assignee suffices**" structure:

- **Reconstruction — via holding, under un-grindability.** Honest attesting
  delegates hold their *full* assigned sets, so `≈ ρ/k` honest stake already makes
  `ρ` of the lines available (`cov(g)` above). This is a *holding* property, not a
  *tally* property — so the forge-safe rules **do** harvest it (`T ≥ β+g* ≈ β+0.08`,
  `β ≤ 46 %`), for both stake-sum *and* single-accountable, and it is orthogonal
  to the forge concentration that kills the union. It is not free: it needs
  an un-grindable assignment (**(H-ungrind)**, appendix) and a `λ`; the
  grinding-robust alternative is the conservative
  `T ≥ ρ+β`. And `k` further aids liveness through **dissemination/repair** (`k`
  holders per line ⇒ more honest delegates complete their all-or-nothing bit).
- **Fault detection (design §4).** A corrupted line is caught unless *every* one of
  its `k` checkers colludes — one honest assignee fold-checks it against `(u,u')`
  and refuses/denounces — so a corruption survives with prob `≈ f^k` per line
  (§4's `f` = colluder = our `β`), `≈ q·f^k` over `q` corruptions, *smaller* as
  `k` grows.

The per-line events:

| event | bad case | prob | `k` |
|---|---|---|---|
| hide a corrupted line (§4) | all `k` collude | `β^k` | helps |
| suppress an honest line | all `k` collude/decline | `β^k` | helps |
| **forge availability via `count_∪`** | **one big staker's set** | `min(1, k·σ_max)` | **hurts — fatal** |

So `k` helps every "∃ honest" guarantee and hurts exactly one thing: a tally that
credits a delegate its whole `k·σ` set. **Both the detection margin and the
availability soundness rest on the same prerequisite** — an unpredictable,
un-grindable assignment (§4's "commit before you see the sample"). §4's open ⚠️
(a grindable `π = H(commitment)`, needing `k ≈ 50` or a post-commit beacon) thus
bounds the availability argument too, not detection alone.

## Rules that do not work

- **Unanimity** ("count a line iff *all* `k` attest"): `φ = β^k ≈ 0` (great
  soundness) but reach `γ = f^k ≈ 0.17` — one Byzantine/offline assignee suppresses
  a line, so liveness dies. The over-correction of a "require the `k`" intuition.
- **Distinct union** — above: `φ = min(1, k·σ_max)`, no `T < 1` safe.
- **Under-scaled `Σ`** ([attestation-interface.md](attestation-interface.md)
  Track B with `T·m` instead of `T·M`): fires at `T/k` of the volume — a scaling
  bug, fixed by normalising to `M`.

## Consequences

- **Design §3's union is unsound and unfixable by threshold.** A single whale
  (`σ ≥ 1/k`) vouches every line alone. Replace the tally with a **stake-weighted**
  one — `Σσ_a` (or `Σ|assigned|` normalised by `M` below the cap), or
  single-accountable — which counts each delegate at ≈ its stake; then `T ≈ 0.8`
  (`β ≤ 25 %`) as in the KZG era. [attestation-interface.md](attestation-interface.md)
  Track B is the `Σ|assigned|` realisation: re-scale to `T·M` and keep it below the
  whale cap (or weight by `σ_a` directly).
- **Keep `k` for dissemination, liveness, and detection (§4 `f^k`); keep it out of
  the tally.** The one thing `k` must not do is amplify a delegate's *vouching
  weight* beyond its stake.
- **`λ`:** deterministic for the stake-sum; the KZG binomial tail (small margin
  `δ_λ`) for single-accountable.
- **Reach depends on honest delegates completing their all-or-nothing bit** (one
  missing assigned line ⟹ `row_bit = 0` ⟹ whole contribution drops — the
  empty-bitset failure); per-line repair (§6) restores it, making AND-availability
  track OR-recoverability.
- **Shared prerequisite:** an unpredictable, un-grindable assignment underpins both
  the availability tally and §4 detection.
- **Re-audit target.** Encoding-validity rests entirely on this quorum (§1, §3
  "established here, not at publish"); the tally and threshold are the load-bearing
  safety check. The **whale cap** is a hazard for the `Σ|assigned|` form (a capped
  *honest* whale inflates the Byzantine share, above) — weight by `σ_a` to avoid
  it — and a design constraint on any `own` map.

## Toward a theorem

*Technical appendix — the explicit hypotheses and formal statement behind the
thresholds and `(H-*)` labels used above; skippable on a first read. The stake-sum
results here are machine-checked in Lean (`safety_card`, `safety_card_real`,
`union_unsound`).*

The claims are stated at the level of `φ`, `γ`, and *mean* coverage. Pinning a
theorem for a **forge-safe** count (stake-sum `Σσ_a`, or single-accountable) needs
explicit hypotheses. Common ones first:

- **(H-model)** a `k`-layer assignment: each line sits in *exactly* `k` delegates'
  sets (`κ := max_ℓ coverage(ℓ) = k`, `M = km`), and `|assigned(a)| = ⌈k·σ_a·m⌉`.
  This is the **baseline** under which (H-nocap) and the regularity `κ = k` coexist;
  the deterministic corner below **relaxes `κ = k`** to a skew bound `κ ≥ k` (at a
  quantified cost, see there).
- **(H-trust)** the window is non-empty (exact form per corner, below).
- **(H-serve)** honest attesting delegates hold and serve their *full* assigned
  sets — so a line is available **if** *any* honest assignee attests it (the ⟸
  direction is all the bridge uses; the converse fails — a held line whose holder
  didn't attest, e.g. because it lacks some *other* assigned line, may still be
  available). This is what makes the reconstruction harvest **rule-independent**
  (it accrues to single-accountable too, not just the multiplicity-`k` tally: an
  owned line's `k−1` non-owner honest holders still serve it).
- **(H-recon, H-valid)** [appendix-e](appendix-e-soundness.md): any `≥ n = ρm`
  distinct lines rebuild `Z` (adversarial decoding, the OR); an honest
  `row_bit = 1` certifies genuine symbols of the *unique* `X̃` (unique-decoding).

The **forge** is `φ = β`: exact for `Σσ_a`; for `Σ|assigned|` it is `β ± e` with
ceiling slack `e = O(|V|/km)` (≈ 0.2 % at `|V| ≈ 500`, `m = 2¹⁵`) and needs
**(H-nocap)** `σ_max ≤ 1/k` (else a capped honest whale distorts it, above); for
single-accountable the random `own` gives `φ = β + δ_λ`, `δ_λ ≈ √(2λ ln2·β(1−β)/m)`
(≈ 1.4 pp at `m = 2¹⁵`, `β = 0.2`, `λ = 30`).

The **reconstruction bridge** — honest attesting stake `g_H ≥ T − β` ⟹ how many
distinct lines honest hold — has two bounds, and this is the real lever:

- **Deterministic corner** (any assignment, incl. adversarial clustering):
  `distinct_H ≥ volume_H/κ`. At exactly-`k` coverage (`κ = k`) this is `g_H·m`,
  giving window `[ρ+β, f]`, tolerating `β ≤ (1−ρ)/2 = 25 %`, **no `λ`**, robust even
  to a grindable `π`. Coverage need not be *exactly* regular, though: for a skew
  bound `κ ≥ k` (some lines held by more than `k` delegates) the same bound gives
  threshold `T ≥ β + ρ·(κ/k)`, so `(H-model)`'s `κ = k` relaxes to a *parameter*.
  This is not free — the window `[β+ρ·κ/k, f]` is non-empty only while
  `β + ρ·κ/k ≤ f = 1−β`, i.e. `κ/k ≤ (1−2β)/ρ`. **Coverage regularity and Byzantine
  tolerance therefore trade off against each other**: the higher the Byzantine stake
  `β` you want to survive, the tighter your assignment's coverage must be to
  exactly-`k`, because a larger skew `κ/k` pushes the safety threshold up until it
  crosses the honest stake `f` and no valid `T` remains. At rate ½ the skew budget
  is `κ/k ≤ 2(1−2β)` — about `1.2` (≤ 20 % skew) at `β = 0.2`, shrinking to exactly
  `1` (**zero skew: `κ = k` forced**) at the maximal `β = ¼`. So the integral model's
  exact-`k` was *not* eliminated outright; it re-emerges as a hard requirement
  precisely at worst-case `β`. (Lean: `safety_card_real`, threshold `β + ρ·κ/k`.)
  The mechanism that delivers `κ = k` *exactly* (no skew, so this window stays
  `[ρ+β, f]` at `β = ¼`) is the stateful minimal-churn committee rebalance of
  [step-9a-topic-assignment.md](step-9a-topic-assignment.md) (Option B); the
  stateless top-`ceil` scheme it replaced gives `κ ≈ Poisson(k)`, skewed above `k`.
- **Un-grindable corner** (adds **(H-ungrind)**: `π` un-grindable, §4 ⚠️): honest
  hold spreads, `distinct_H ≥ cov(g_H)·m` w.h.p. (concentration `λ`), so covering
  `ρ` needs only `g_H ≥ g* = 1−(1−ρ)^{1/k} ≈ ρ/k`. Window `[β+g*, f]`, tolerates
  `β ≤ (1−g*)/2 ≈ 46 %`. This *is* the KZG-style `λ` analysis, and it **harvests
  the `ρ/k` coverage** — the honest cohort needs far less stake.

> **Theorem (informal).** Under (H-model, H-serve, H-recon, H-valid) with a
> forge-safe count, the predicate is **sound** (`slot_available ⟹` honest hold
> `≥ ρm` genuine distinct lines `⟹` reconstructible) and **complete** for
> `T` in — the *deterministic* window `[ρ+β, f]` unconditionally (widening to
> `[β+ρ·κ/k, f]` under coverage skew `κ ≥ k`), or the *tight* window `[β+g*, f]`
> additionally assuming (H-ungrind) and paying a `2⁻λ`
> concentration tail. `Σσ_a` attains these exactly; `Σ|assigned|` shifts them to
> `[ρ+β+e, f−e]` (so (H-trust) tightens to `β ≤ (1−ρ)/2 − e`); single-accountable
> adds `δ_λ` to the forge from a *second, independent* randomness source — the
> owner map `own` (constraints ii/iii), distinct from (H-ungrind) on `π` that the
> `cov` harvest uses — so its tight window is `[β + δ_λ + g*, f]`: **two `λ`s, not
> one** (`δ_λ` from `own`, `g*`'s tail from `π`), where `Σσ_a`'s tight window
> `[β + g*, f]` rests on `π` alone.

**Determinism vs. tightness is a choice, not one-allowed-one-forbidden.** "Is
`T ≥ ρ+β` necessary?" — **no**: the `cov` bound disproves it (`T ≥ β+g* ≈ β+0.08`
suffices under un-grindability). `ρ+β` is *sufficient* and grinding-robust but
conservative (needs `≈ 100 %` of honest stake to attest); `β+g*` is tight,
`β ≤ 46 %`, tolerates wide honest dropout, but leans on (H-ungrind) + `λ`. Commit
to one and label it; both beat the (fatally forgeable) union.

**Reconciling `λ`.** Deterministic corner: `Σσ_a` is fully `λ`-free (so drop the
Property box's `2⁻λ` for it); single-accountable still carries `δ_λ` on the forge.
Tight corner: both rules additionally pay the `cov` concentration `λ`. The whale
bar `1/k = 12.5 %` is **binding** for realistic large stakers, so (H-nocap) is a
real constraint on `Σ|assigned|` — prefer `Σσ_a` or single-accountable.

## Migrating the implementation to the stake-sum

The tally is the **stake-weighted sum** `count_σ(A) = Σ_{a∈A} σ_a ≥ T` (per
dimension, each attesting delegate weighted by its committee stake). An earlier
version of the code implemented the **distinct-topic union** — the `count_∪`
proven unsound above.

> **Done.** The steps below were applied: `Accountability` now sums the attesters'
> committee stake (`stake_sum`) against `T·Σσ` (`stake_threshold_reached`, over
> `Z`); the per-committee-level stake weights and total flow from
> `Delegate_sampler.stake_info` through `dal_slot_storage.ml`; the default
> `attestation_threshold_rows`/`_cols` are `80`. The whale negative-control test
> (`test_whale_cannot_forge` in `test_dal_attestations_repr.ml`) fails on the old
> union and passes on the stake-sum. The section is kept as a record of the change.

It was faithful-sibling work ([zoda-agents](zoda-agents.md) §1): the committee
stake weights already flowed through the DAL path, so no new data source was
needed — only a re-wiring of the tally.

### What the code did before (the union)

Per dimension, per slot (`src/proto_alpha/lib_protocol`):

- `Dal_attestations_repr.Accountability.covered_count ~delegate_to_topics
  ~attesters` returns `|⋃_{a∈attesters} topics(a)|` — the **distinct union** of the
  attesters' per-cycle topic sets (the collision-aware coverage; `count_∪`).
- `bitset_to_attestation_status` sets each dimension's `attested := covered_count …`;
  `mk_status` clears a dimension iff `is_threshold_reached ~threshold:T_row
  ~number_of_shards:number_of_topics ~attested_shards:rows.attested`, i.e.
  `|⋃ topics| ≥ T_row · number_of_topics / 100`. `is_proto_attested` is the **AND**
  of the two dimensions.
- `unpack_history` threads `delegate_to_topics` and `number_of_topics`; the
  per-delegate topic sets and the ordered delegate list are built in
  `dal_slot_storage.ml` from `Delegate_sampler.stake_info` +
  `Dal_committee_repr.topics_of_delegate`.
- `is_proto_attested` (a bool per `(level, slot)`) is consumed in
  `dal_slot_storage.ml` (`merge_slot` / `update_skip_list`) and stored in the
  `Zodal_slot_repr` skip-list `Published` cell (with informational
  `attested_shards` / `total_shards`).

### Target (the stake-sum)

```
rows.attested := Σ_{a ∈ rows.attesters} σ_a          (Σσ_a, not |⋃ topics|)
is_proto_attested := rows.attested ≥ T_row · Σσ / 100
                  AND cols.attested ≥ T_col · Σσ / 100        (Σσ = Σ_a σ_a)
```

### Steps

1. **Stake source — no new fetch.** `dal_slot_storage.ml` already calls
   `Delegate_sampler.stake_info ctxt level`, which yields each committee delegate's
   `stake_weight` and their total — the same numbers the committee uses for
   `topics_count = ⌈k·σ·number_of_topics / total_stake_weight⌉`. Build, per
   committee level, a `delegate_to_stake : _ Implicit_account_repr.Map.t` and a
   `total_stake`, alongside (eventually **instead of**) `delegate_to_topics` /
   `number_of_topics`.
   - **Use the direct stake weight, not `delegate_to_shard_count`** (the
     `Σ|assigned|` proxy already threaded to `record_number_of_attested_shards`):
     the assigned count is capped at the whale bar `1/k`, so a capped honest whale
     distorts the Byzantine share — the **(H-nocap)** hazard above. Direct `σ_a`
     avoids it and is `λ`-free.

2. **New tally function** in `dal_attestations_repr.ml`, replacing `covered_count`
   on the availability path:
   `stake_sum ~delegate_to_stake ~attesters = Σ_{a∈attesters} delegate_to_stake[a]`
   (0 for a delegate absent from the map). Keep `covered_count` only if some other
   consumer still needs distinct-topic coverage; the availability tally must not
   use it.

3. **Threshold denominator → total stake.** `mk_status` /
   `bitset_to_attestation_status` take `total_stake` in place of
   `number_of_topics`. *As implemented,* the per-dimension check is a dedicated
   `stake_threshold_reached` (the line-count `is_threshold_reached` is retained
   for other uses, off the availability path): `attested_stake · 100 ≥ threshold ·
   total_stake`, evaluated over `Z` so mutez-scale weights (total ~10¹⁵) cannot
   overflow.

4. **Thread `delegate_to_stake` / `total_stake`** through `unpack_history`,
   `bitset_to_attestation_status`, `mk_status`, `empty_status` (`.ml` + `.mli`),
   replacing `delegate_to_topics` / `number_of_topics` on the **protocol**
   accountability path. Verify no other protocol consumer of `delegate_to_topics`
   remains (the DAL **node** keeps its own topic-assignment path — unaffected).
   Update the `dal_slot_storage.ml` callers to pass the stake map they now build.

5. **Skip-list cell** (`Zodal_slot_repr` `Published`): the `attested_shards` /
   `total_shards` int fields are **kept by name** (encoding unchanged). *As
   implemented,* they were repurposed to an informational basis-point stake-
   coverage summary — `attested_shards = coverage_bps(rows) + coverage_bps(cols)
   ∈ [0, 20000]`, `total_shards = 2·10000` — not the raw stake. Only
   `is_proto_attested` drives availability; these stay informational (design §3).

6. **Threshold defaults / semantics.** After the switch the percentage is a
   fraction of **stake**, not of covered lines. Realign the defaults from the
   current `attestation_threshold_rows = attestation_threshold_cols = 66`
   (`default_parameters.ml`) to the ≈ 80 % shownet target (design §3 "Threshold
   value"; window `[ρ+β, f]`, `β ≤ 25 %` at rate ½). Update the "attested …
   coverage" wording in `constants_parametric_repr.ml` to "attested … stake".

### Tests — make the fix observable ([zoda-agents](zoda-agents.md) §2/§3)

- **Negative control (the whale forge).** Build a committee where one Byzantine
  delegate has stake `1/k ≤ σ < T`: under the *old* union it is assigned every
  line, so its lone attestation clears the threshold; under the stake-sum its
  stake alone (`σ < T`) must **not**. Assert the slot is *not* available. This
  test **fails on the current union code** — exactly the permissive-default
  trip-wire the agent rules mandate. (Mirrors the Lean `union_unsound` refutation.)
- **Positive + boundary.** Attesters with summed stake `≥ T·Σσ` in both dimensions
  ⇒ available; just below in either ⇒ not; a single dimension only ⇒ not (the AND
  still holds).
- Update the existing DAL accountability unit tests in
  `src/proto_alpha/lib_protocol/test/unit/` that assert `covered_count` /
  distinct-topic numbers, and the ZODA committee tezt (the `k = 4 ⇒ 52 < 64`
  selection test) to stake fractions.
- Rebuild + refresh the repo-root `octez-*` binaries and run the zodal tezt + the
  ZODA unit suites ([zoda-agents](zoda-agents.md) §5).

### Not changing

- The **two-bit, split per-dimension AND** (row/col bits independent, both
  thresholds must clear) is orthogonal to the tally and stays (design §3).
- `k` (`dal_topic_coverage`) keeps its role in dissemination, liveness and `f^k`
  detection — it is removed only from the *tally*.
