# ZODA DAL — design summary

## What this is about

The DAL (Data Availability Layer) is the part of Tezos where data *producers*
publish large blobs ("slots"), and the validator committee (bakers) collectively
guarantees the data is retrievable — without any single party having to hold all
of it. We are rebuilding the DAL's cryptography on **ZODA**
([eprint 2025/034](https://eprint.iacr.org/2025/034)), a hash-based 2-D
Reed–Solomon scheme that is plausibly post-quantum, needs no trusted setup, and
carries no separate correctness proof: the bytes a verifier downloads to
reconstruct the data are the very same bytes that prove it was encoded correctly
(hence "zero overhead" — unlike today's KZG, where the proof is a distinct object).
ZODA changes the unit of transfer: instead of a 1-D *shard*, the slot is laid out as a square
and the unit becomes a **row or column** of that square (a "line"). The square has
an asymmetry the rest of this note leans on: the data can be **reconstructed from
any one full dimension** (all rows *or* all columns — an OR), but **checking that
the encoding is correct requires sampling both** (rows *and* columns — an AND).

## Settled decisions

- **Few, large slots.** Per-line overhead amortises best in a big square, so we
  move from today's many small slots to **2–4 large slots**. The cost is RAM on
  operators/observers (reconstruction memory scales with slot size); the
  parameters are picked against the hardware envelope.

- **Topics are numbered, not per-key.** Today a gossip topic is keyed by
  `(slot, baker key)`. Under ZODA each topic must instead carry a roughly equal
  *data rate*, so topics become **numbered** `(slot, topic_no)` and a baker
  subscribes to a stake-proportional *number* of them — not to a topic named after
  its own key. A `topic_no` need not map to a single line: grouping several
  consecutive lines into one *bucket*-topic caps the topic count for large slots,
  where one-line-per-topic would spread the gossip mesh too thin — at the cost of
  some per-baker download waste.

- **Subscriptions are stable for a whole cycle.** Re-subscribing every block would
  force bakers to re-warm gossip meshes constantly and pull far more data than
  they need. The *set* of topics a baker holds is fixed per cycle; only the
  mapping of lines into topics rotates per block (see the trade-off section).

- **Each line is checked by several bakers (coverage `≈ k`).** Coverage is
  redundant, not one-delegate-per-line: a corrupted or missing line has to evade
  *all* of its ~`k` independent checkers to do damage. `k` is the central
  parameter of the topology — it sets the subscription size (next bullet), the
  security margin (a colluding producer must fool all `k` checkers of a line — see
  the trade-off section), and the per-baker bandwidth (each extra unit of `k` is
  one more line every baker downloads). So `k` is itself a
  **security-vs-bandwidth knob**, set centrally; we have not yet pinned a value.

- **Mandatory sampling is proportional to stake; deeper checking is opt-in.** To
  earn its DAL reward a baker must subscribe to `ceil(k · stake_fraction ·
  nb_topics)` topics. Work, vote weight and reward all scale with stake.
  The `ceil` imposes a floor of one topic even for the smallest bakers —
  the irreducible per-line cost. Any node wanting stronger (zero-trust) guarantees
  simply subscribes to more topics, at its own expense.

- **Trap lines retained, unchanged from today.** A small pseudo-random fraction of
  lines are "traps" for a given baker; a baker that attests a slot while holding a
  trap line it should have checked loses its DAL rewards.

## Assignment unpredictability

**Publication latency vs. security against a colluding producer.**

- A slot is available iff each dimension clears its stake threshold (and no trap
  denunciation fires); against a producer that merely **withholds**, that quorum
  already suffices — no extra machinery.
- The hard case is a producer **colluding with a fraction `f`** of the committee.
  To beat it the line→checker assignment must be *unpredictable* and *fixed only
  after the producer commits* — a **post-commitment L1 beacon**, since the cheap
  sources fail (the cycle seed is known before the commit; `H(commitment)` is
  grindable).
- **Cost:** the beacon adds ~one level of publication latency (mild); the only
  beacon-free alternative is a large coverage `k ≈ 50`, a steep permanent
  bandwidth cost.

The rest of this section spells this out.

**Why the timing matters.** The assignment must be **publicly checkable**
(everyone has to agree who was responsible for which line, or the slashing logic
can't fire) and **rotate every block** (load-balancing, and the per-block sample
the soundness bound assumes). Security against a colluding producer turns on *when*
the randomness driving that mapping is fixed, relative to *when* the producer
commits to its data. A corrupted line is "safe" for the coalition only if **every
one of its ~`k` checkers is a colluder** — any honest checker folds the line, sees
it is bad, and withholds its attestation.

- **Assignment knowable before the producer commits.** The producer crafts its data
  so the only corrupted lines are exactly those whose ~`k` checkers all happen to
  be colluders. At realistic coverage such a line is essentially certain to exist
  (the expected count exceeds one once `k ≲ log m / log(1/f)`, where `m` is the side
  of the extended data square — ≈ 9 for `f = ⅓` and `m ≈ 32k`), and a producer who
  knows the assignment can find it — a **deterministic break**.
- **Assignment fixed only after the commitment.** The producer must now corrupt
  *blind*: the odds that any given corrupted line lands entirely on colluders drop
  to `≈ f^k`.

**The bandwidth route, and why it is steep.** At the `k ≈ 9` that merely clears the
deterministic-break line, a blind corruption still hides on an all-colluder line
with probability `f^k = 3⁻⁹ ≈ 2⁻¹⁴` — about 1 in 16,000 — and grinding amplifies
even that. Suppressing it by coverage alone, far enough below the soundness margin,
needs `k ≈ 50`: roughly fifty line-downloads on every baker, the steep permanent
bill.

**The beacon route, and why a modest `k` then suffices.** A post-commitment beacon
— on-chain randomness that only becomes known once the publication block is final —
cannot be ground, because the producer must commit before it ever sees the
randomness. With grinding off the table a modest `k` is enough: to slip even one
blind corruption past the honest checkers, a producer would have to corrupt so many
lines that the per-dimension quorum rejects the slot outright. So the beacon lets
the quorum's own Byzantine margin carry the security, at a coverage the bandwidth
budget can actually afford.

**The cost of the beacon.** A producer cannot start disseminating until the beacon
that fixes its assignment has landed — about one extra level, more only if the
beacon must itself be hardened against grinding (waiting for finality, or a delay
function). One level of added publication latency is mild, so the open questions
here are operational — which beacon to source, and how to harden it — rather than a
fundamental product trade-off.

## Deferred — explicitly not built now, but not foreclosed

- **Per-line repair from the orthogonal dimension.** A baker missing a column can
  rebuild it from cells held by bakers who validated the corresponding rows. This
  is a single-hop pull protocol the DAL node does not have today; it is a separate
  workstream.
- **Sampling by any node (full DAS).** Any node — not just committee members —
  could sample the DAL by pulling a few random lines over the same message format,
  with no change to the commitment. ZODA is fundamentally a sampling construction,
  so every decision above is made to keep this a natural follow-up rather than a
  rewrite.
