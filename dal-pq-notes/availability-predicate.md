# The availability predicate: counting attestations under Byzantine attesters

Under ZODA the protocol does not check a slot's encoding when it is published;
both encoding validity and availability are established later, from the
committee's attestations. The rule that turns those attestations into the verdict
"this slot is available" therefore carries the entire safety burden. This note
works out what that rule should be.

The verdict has the form

```
slot_available  ⇔  count(A) ≥ T          (for each of the two dimensions)
```

where `A` is the set of delegates that attested a dimension and `count(A) ∈ [0,1]`
is a normalised tally. Our job is to choose the function `count` and the threshold
`T` so that the verdict is both:

- **sound (safe):** if the verdict says a slot is available, then honest parties
  can actually reconstruct the data — even when a Byzantine coalition attests
  dishonestly; and
- **complete (live):** if the data really was delivered to the honest committee,
  then the verdict says the slot is available.

A slot counts as available only when *both* dimensions clear `T`. Since
reconstruction needs only one dimension, requiring both is a safety margin; we can
reason about a single dimension and treat the two symmetrically.

The same problem was solved for the KZG DAL, and the analysis here follows it
closely; the two KZG write-ups are
[*A Data-Availability Layer without sampling*](https://hackmd.io/g8l2M47eR1eN2WNB-m_6Rg)
and
[*Estimating the number of honest attesters*](https://hackmd.io/TbiSNGg9SJiq-x5fU_yg4w).
The one substantive difference will be that ZODA reconstructs from half of a
dimension rather than from an eighth of the shards, which makes the margins
tighter.

## Setup

We work with one dimension at a time. Write:

- `m` — the number of lines (rows, or columns) of the encoded square.
- `ρ` — the code rate, which is also the **reconstruction floor**: any `ρ·m`
  lines of one dimension suffice to rebuild the slot. At the default rate ½,
  `ρ = ½`.
- `k` — the coverage factor. Each delegate is assigned a set of lines whose size
  is proportional to its stake: a delegate of stake `σ` is assigned `⌈k·σ·m⌉`
  lines, capped at all `m` lines.
- `f` and `β` — the fractions of committee stake that are honest and Byzantine,
  with `f + β = 1`.

A delegate that is assigned a line downloads it, checks it against the published
roots, and folds it against the proof vectors — the proximity test. It attests a
dimension (sets its bit) only if all of its assigned lines pass. Consequently:

- an **honest** delegate that attests genuinely holds and has verified every line
  it was assigned, so each of those lines is retrievable from at least one honest
  node;
- a **Byzantine** delegate's bit means nothing: it may set the bit without holding
  anything.

The protocol cannot tell the two apart. It sees only the set `A` of attesters, and
must compute `count(A)` from it.

## The key fact: coverage amplifies stake by `k`

Because a delegate of stake `σ` is assigned `⌈k·σ·m⌉` lines, a single delegate
covers a fraction `k·σ` of the dimension — and all of it once `σ ≥ 1/k`. Such a
delegate is a *whale* (`1/k = 12.5 %` at `k = 8`). This `k`-fold amplification is
the crux of everything that follows, and it cuts both ways.

On the honest side it helps. If a group of small honest delegates has combined
stake `g`, then between them they cover a fraction

```
cov(g) = 1 − (1 − g)^k
```

of the dimension, because a line is covered whenever at least one of its `k`
assigned delegates is in the group. Since `k` lines are touched per unit of stake,
a small honest cohort already covers a lot: to cover the reconstruction floor `ρ`
takes honest stake only

```
g* = 1 − (1 − ρ)^{1/k} ≈ ρ/k,
```

which is about 8 % at rate ½ and `k = 8`, not 50 %.

On the adversarial side the same amplification is dangerous — and that is what
rules out the first idea one might try.

## Why counting distinct covered lines fails

The natural tally is the fraction of lines that some attester vouches for:

```
count_∪(A) = (number of distinct lines assigned to some delegate in A) / m.
```

This is unsafe. A whale is assigned every line, so if it attests — honestly or
not — `count_∪` is already 1 on its own. A Byzantine whale can therefore have any
slot declared available, including one whose data was never published, simply by
attesting a slot it never downloaded. Even a large sub-whale delegate of stake `σ`
single-handedly pushes the tally to `k·σ` (a 12 % staker reaches 96 %). No
threshold `T < 1` can survive this, and raising `k` only lowers the whale bar
`1/k`, which makes matters worse.

The defect is structural: `count_∪` credits a delegate with its entire assigned
set, whose size grows with `k`. A sound tally must instead cap each delegate's
contribution at its stake.

## The fix: count each delegate by its stake

Weight each attester by its stake, which the protocol already knows from the
committee and which, unlike the assigned-line count, is never capped:

```
count_σ(A) = Σ_{a ∈ A} stake(a),      with   slot_available ⇔ count_σ ≥ T.
```

A Byzantine coalition of stake `β` can now raise the tally by at most `β`, no
matter which lines it was assigned or how it concentrates its stake. A whale
contributes its stake, not the whole slot.

The same effect can be had in a second way, matching today's KZG DAL: make each
line the responsibility of exactly one of its assigned delegates, chosen so that
each delegate is responsible for a stake-proportional share of the lines, and
count the fraction of lines whose responsible delegate attested. This
*single-accountable* rule also caps a delegate at its stake. (Summing the raw
assigned-line counts would work too, but only while there are no whales, because
the cap then distorts the weights; weighting by stake directly avoids that.)

### Why it is safe

Suppose the verdict fires, so `count_σ(A) ≥ T`. The Byzantine attesters contribute
at most `β`, so the honest attesters contribute at least `T − β` of the stake.
Every honest attester holds all of its assigned lines, so together the honest
attesters make available every line they cover — a fraction `cov(T − β)` of the
dimension. As long as this reaches the reconstruction floor `ρ`, an honest party
can pull those lines and rebuild the slot.

How much honest stake does that require? If honest holdings are spread across the
dimension, then `cov(T − β) ≥ ρ` needs only `T − β ≥ g* ≈ ρ/k`, so a threshold as
low as `T ≈ β + ρ/k` is already safe. In the worst case, however, the honest
delegates' lines could all pile onto the same part of the dimension; then their
combined coverage is only about `T − β` of the lines rather than `cov(T − β)`, and
to guarantee `ρ` regardless we need the more conservative

```
T ≥ ρ + β.
```

Which of the two applies depends on whether the line assignment can be steered —
see grindability below.

### Why it is live

If the data is delivered to the whole honest committee, every honest delegate
attests, and `count_σ` reaches `f`. The verdict then fires as long as `T ≤ f`.

### Putting the two together

Safety asks for `T ≥ ρ + β`; liveness asks for `T ≤ f = 1 − β`. Both can hold at
once only if

```
ρ + β ≤ 1 − β,    i.e.   β ≤ (1 − ρ)/2.
```

At rate ½ this means `β ≤ 25 %`: the honest committee must hold a three-quarters
supermajority of stake, and then any threshold in `[ρ + β, f]` works. Taking
`f ≈ 0.8` gives the familiar `T ≈ 0.8`, a 30-point margin over the reconstruction
floor. This is the same shape as the KZG-era analysis; the one change is that
ZODA's reconstruction floor is `ρ = ½` rather than `1/8`, which is why the margin
is tighter and the threshold higher.

### Grindability: why the assignment must be unpredictable

The safe threshold depends on how the `m` lines are assigned to delegates each
level. That assignment is pseudo-random, derived from on-chain data — and the
slot producer, who chooses what to publish, must not be able to influence it.

If the assignment were derived from the published commitment alone, a producer
could try many commitments and keep the one whose assignment suits it best. This
is *grinding*. A grinding producer could, for example, arrange for the honest
delegates' assigned lines to overlap on a small part of the dimension, leaving the
rest covered only by colluders; honest coverage would then fall well below
`cov(g)`, down to the clustered worst case that forces `T ≥ ρ + β`.

If instead the assignment mixes in randomness the producer cannot control — for
instance a chain seed fixed only after the commitment is included — then the
producer cannot steer it, honest coverage spreads out as `cov(g)`, and the tighter
threshold `T ≈ β + ρ/k` becomes available, tolerating a Byzantine fraction as
large as about 46 %. So the assignment's unpredictability is not a detail: it is
exactly what separates the conservative threshold from the tight one.

## Other tallies, briefly

- **Requiring all `k` assigned delegates** of a line to attest before the line
  counts is safe against forgery, but then a single honest-but-lagging or
  Byzantine delegate vetoes the line; with `k = 8` the verdict becomes nearly
  impossible to reach, so this fails liveness.
- **Summing assigned-line counts** against a threshold of `T·m` (rather than `T`
  times their total) makes the verdict fire once only a `1/k` fraction of the
  committee has attested — far too low.

## Appendix: toward a theorem

The argument above becomes a theorem once the hypotheses are explicit. Work per
dimension, with a stake-capped count (`count_σ`, or single-accountable).

**Hypotheses.**

- *(model)* The assignment is `k`-layered: each line is assigned to exactly `k`
  delegates, and a delegate of stake `σ` is assigned `⌈k·σ·m⌉` lines. The total
  assignment is then `k·m` and the maximum coverage of any line is `k`.
- *(serve)* An honest delegate that attests holds and serves every line it was
  assigned. Hence a line is available *if* any of its honest assignees attests
  (the converse need not hold: a line held by an honest delegate that did not
  attest — because it lacks some *other* assigned line — may still be available).
  This is what makes the guarantee independent of the counting rule: a line's
  honest holders serve it whether or not they are the delegate "responsible" for
  it, so single-accountable enjoys the same reconstruction guarantee as `count_σ`.
- *(reconstruct)* Any `ρ·m` distinct lines of one dimension rebuild the slot
  (ZODA's adversarial-decoding property), and an honest attestation certifies that
  the held lines are genuine symbols of the unique data matrix (unique-decoding).
  Together these turn "honest hold `ρ·m` distinct lines" into "the correct slot
  can be rebuilt".
- *(trust)* `β ≤ (1 − ρ)/2`, so that a threshold exists at all.

**Forge.** A Byzantine coalition raises the count by at most `φ = β`. For
`count_σ` this is exact. Summing raw assigned-line counts adds a ceiling slack
`e = O(|V| / (k·m))` — about 0.2 % for a 500-delegate committee and `m = 2¹⁵` —
and additionally requires no whales (`σ_max ≤ 1/k`), or the cap inflates the
Byzantine share. The single-accountable rule draws a random responsible-delegate
map, which adds a statistical margin `δ_λ ≈ √(2λ ln2 · β(1−β)/m)` — about
1.4 points at `m = 2¹⁵`, `β = 0.2`, and `λ = 30` (a `2⁻³⁰ ≈ 10⁻⁹` failure
probability).

**Reconstruction.** From `count ≥ T` the honest attesting stake is `g_H ≥ T − β`,
and the number of distinct lines the honest attesters hold is

- at least `g_H·m` in the worst case (honest holdings clustered), which gives the
  deterministic, grinding-robust threshold `T ≥ ρ + β`; or
- about `cov(g_H)·m = (1 − (1−g_H)^k)·m` with high probability if the assignment
  is *unpredictable and un-grindable*, which gives the tight threshold
  `T ≥ β + g*` with `g* = 1 − (1−ρ)^{1/k} ≈ ρ/k`.

**Windows.** Combining each reconstruction bound with liveness `T ≤ f`:

- deterministic corner: `T ∈ [ρ+β, f]`, tolerating `β ≤ (1−ρ)/2` (25 % at
  rate ½), with no statistical assumption;
- tight corner: `T ∈ [β+g*, f]`, tolerating `β ≤ (1−g*)/2` (about 46 % at
  rate ½), assuming un-grindability and paying a `2⁻λ` tail.

For `count_σ` these windows are attained exactly, and in the tight corner they
rest on un-grindability of the assignment alone. Single-accountable draws on two
*independent* randomness sources — the line assignment (for the coverage spread)
and the responsible-delegate map (for `δ_λ`) — so its tight window is
`[β + δ_λ + g*, f]`; summing raw assigned-line counts shifts the windows by the
ceiling slack to `[ρ+β+e, f−e]`.

**Is `T ≥ ρ + β` necessary?** No: the tight corner shows it is only sufficient. It
is the price of robustness against a grindable assignment. Committing to either
corner is a design choice, and either is far safer than the distinct-union tally,
which no threshold can rescue.
