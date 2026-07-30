# ZODA DAL — Protocol Spec (reverse-engineered from `src/proto_alpha/lib_protocol`)

**Scope.** This document describes two mechanisms of the ZODA (post-quantum) DAL as
implemented in `src/proto_alpha/lib_protocol`, deduced *only* from the code and its
tests (diff against `master`; merge-base `58e241bab1`):

1. **How a slot is declared available** by the protocol.
2. **The line-assignment (committee) algorithm.**

It deliberately does **not** draw on the `dal-pq-notes/` design docs or any external
memory; it is meant to be compared against those in a second step. Where the code's
own doc-comments disagree with what the code actually does, that is flagged in
§9 ("Observed discrepancies").

Primary sources:
`dal_committee_repr.ml(i)`, `dal_committee_storage.ml(i)`, `delegate_sampler.ml`,
`dal_attestations_repr.ml(i)`, `dal_slot_storage.ml`, `dal_apply.ml`, `apply.ml`,
`zodal_slot_repr.mli`, `constants_parametric_repr.ml`, `lib_parameters/default_parameters.ml`,
and the unit/integration tests `test_dal_committee_rebalance{,_consensus,_mainnet}.ml`,
`test_dal_attestations_repr.ml`, `test_attestation.ml`.

---

## 1. Geometry and parameters

ZODA encodes each slot as an **extended square** `Z` at **rate 1/2** (the only
supported rate: `redundancy_factor` is asserted `= 2` in `constants_repr.ml`). The
square has side `m = number_of_rows`, and because the geometry is square,
`number_of_rows = number_of_columns = m`.

The square is committed by **two Merkle roots** (`Zodal_slot_repr.Commitment.t`):

- `row_root` — commits the rows of `Z`;
- `col_root` — commits the columns of `Z`.

Both roots are stored on-chain in the durable slot `Header` so that page proofs
(against `row_root`) and column-line trap denunciations (against `col_root`) can be
verified during the attestation/denunciation windows.

Relevant protocol constants (`constants_parametric_repr.ml`), with their default
values (`default_parameters.ml`, `default_dal`):

| Constant | Meaning | Default |
|---|---|---|
| `lines_per_topic` (`B`) | physical lines carried by one line-topic (bucket size) | `1` |
| `dal_topic_coverage` (`k`) | coverage / redundancy factor of the committee assignment | `4` |
| `attestation_lags` | increasing list of allowed lags; last element `= attestation_lag` | `[1;2;3;4;5]` |
| `attestation_lag` | max lag (`= List.last attestation_lags`) | `5` |
| `attestation_threshold_rows` (`T_row`) | per-dimension availability threshold, row (%) | `80` |
| `attestation_threshold_cols` (`T_col`) | per-dimension availability threshold, col (%) | `80` |
| `attestation_threshold` | legacy single threshold (see §9) | `66` |
| `number_of_slots` | slots per level | `4` (shownet; mainnet-scale was 160) |
| `traps_fraction` | trap rate per held line | `1/15000` |

Derived quantity used throughout:

```
number_of_topics = number_of_rows / lines_per_topic        (= m / B)
```

computed identically in three places (`dal_committee_storage.number_of_topics`,
`dal_slot_storage`, and inline in `delegate_sampler.ml`). At the default `B = 1`,
`number_of_topics = m` and **a topic index is a line index**. With the default
cryptobox geometry `m = 1024`, so `number_of_topics = 1024` (mainnet-data test uses
`8192`).

Two load-bearing assumptions hold only at `B = 1` (comment in
`dal_committee_storage.ml`, FIXME #3389): the same `number_of_topics` is used as the
threshold denominator for *both* dimensions (correct only because the square is
square), and the integer division would orphan `m mod B` top lines if `B ∤ m`.

---

## 2. Level terminology

For a slot published at level `published_level` with slot index `index`
(`zodal_slot_repr.mli`, `Header`):

- **`published_level`** — level of the block containing the `Publish_commitment`.
- **`attested_level = published_level + lag`** — the level whose block/metadata
  records the slot's attestation status, for `lag ∈ attestation_lags`.
- **`attestation_level = attested_level − 1`** — the block on top of which the DAL
  attestations are injected.
- **`committee_level = published_level + attestation_lag − 1`** — the level that
  determines *which attesters* are assigned lines for this slot. It is the **same
  for all lags** of a given `published_level` (it uses `attestation_lag`, the max,
  not the per-attestation `lag`). For the maximum lag it coincides with the
  `attestation_level`; for smaller lags it is larger.

The committee level is the pivot that ties §3 (line assignment) to §4/§5
(availability): the committee that vouches for a slot, and the per-delegate stake
used as the availability numerator, are both read *at the committee level*, even
when that crosses a cycle boundary.

---

## 3. Line assignment (the committee)

The assignment answers: *which line indices of slot `(published_level, index)` is
each delegate responsible for fetching/checking?* It is computed in two stages:

1. a **per-cycle topic assignment** (stable across the cycle), then
2. a **per-slot permutation** of the topic space (redrawn from each slot's
   commitment).

At `B = 1`, topics are lines, so stage 1 assigns each delegate a set of line
indices for the cycle, and stage 2 shuffles those into the physical line indices of
each particular slot.

### 3.1 Per-cycle topic assignment — the production path (Option B, stateful min-churn rebalance)

This is what is actually wired in. It is computed once per cycle inside
`Delegate_sampler.select_distribution_for_cycle` (so it covers both genesis and
every cycle boundary, alongside the stake distribution it reads) and stored in
`Storage.Dal_committee_assignment` keyed by cycle. Consumers
(`Dal_committee_storage.topic_assignment` / `delegate_to_line_count`) read this
stored value; they do **not** recompute it.

Inputs at the cycle boundary:

- `number_of_topics` (derived as in §1);
- `delegates` = `(delegate, stake_weight)` for the cycle's selected distribution;
- `v` = number of delegates with `stake_weight > 0`;
- **`k = min(dal_topic_coverage, v)`** — coverage is clamped to the number of
  positive-stake delegates. Exact `k`-coverage needs `k` distinct owners per topic;
  with fewer than `k` delegates the best achievable is `v` (every delegate owns
  every topic). This keeps small nets (sandbox/shownet) from degenerating to an
  empty committee.
- `prev` = the previous cycle's stored assignment (`[]` for cycle 0 / post-migration).

The pure core is `Dal_committee_repr.rebalance_topics ~number_of_topics ~k ~prev delegates`.

**Target sizes (`target_sizes`).** Each positive-stake delegate `d` is apportioned
`t_d` **owner-slots** out of the total `k * number_of_topics`, by a
largest-remainder apportionment of stake:

- start every positive-stake delegate at the **floor `1`** (small-baker floor);
- distribute the remaining `k*number_of_topics − v` slots proportionally to stake,
  breaking remainder ties deterministically (by remainder, then `blake2b(delegate)`,
  then delegate compare);
- **cap** each at `number_of_topics`; redistribute overflow to the largest-stake
  delegates that still have room;
- result: `Σ_d t_d = k * number_of_topics` exactly.

(Conceptually `t_d ≈ ceil(k · stake_d/total · number_of_topics)`, but the concrete
rule is largest-remainder, not per-delegate `ceil`.)

**Exact coverage (the defining invariant).** After the rebalance, **every topic
index is owned by exactly `k` distinct delegates** — no holes and no over-coverage,
for *any* `k`. (Post-condition checked in code; asserted by every
`test_dal_committee_rebalance*` test as `coverage_min = coverage_max = k`.) This is
the key contrast with §3.2: coverage is *exact*, not `≈ Poisson(k)`.

**Minimal-churn rebalance.** Given `prev`, the new assignment is derived by moving a
(near-)minimal number of `(index, delegate)` bindings:

1. *Keep/shed*: warm-start each delegate with the best-ranked `min(t_d, |prev_d|)`
   of its previously-owned indices (ranked by `blake2b(delegate ‖ index)`).
2. *Greedy fill*: most-constrained delegate first, fill freed slots preferring
   lower-covered indices and better rank.
3. *Min-cost repair*: a successive-shortest-augmenting-path search routes each
   still-stranded owner-slot to a free index along a minimum-churn-cost path; the
   cost of displacing an existing owner is `1` if it breaks a *previous-cycle*
   binding, `0` otherwise.

**Determinism / consensus-safety.** The result is **bit-identical across nodes**:
delegates are sorted canonically first (so the output is independent of caller
order), all tie-breaks are deterministic hashes, and index-keyed working state uses
`FallbackArray`. This is required because the assignment is consensus state.

**Feasibility.** `target_sizes` (hence `rebalance_topics`) fails with
`Dal_topic_rebalance_infeasible` when `number_of_topics ≤ 0`, `k ≤ 0`, `v < k`
(fewer positive delegates than the coverage factor), or `v > k*number_of_topics`
(more delegates than owner-slots, so the floor-1 cannot be guaranteed). At the cycle
boundary these benign, parameter-driven cases are absorbed: `k` is already clamped
to `min(k, v)` (so `v < k` cannot arise), and if the geometry is degenerate or
`v > k*number_of_topics`, an **empty assignment `[]` is stored** rather than
aborting block application (the committee is simply empty that cycle). A genuine
*internal invariant* violation (which cannot occur for inputs that pass the
preconditions) instead raises the distinct, non-recoverable
`Dal_topic_rebalance_internal_error` — the boundary caller fails-stop on it rather
than degrade silently.

**Storage lifecycle.** `Storage.Dal_committee_assignment` is `init`-ed per cycle at
`select_distribution_for_cycle` and `remove`-d for outdated cycles in
`clear_outdated_sampling_data` (non-existing tolerated). Encoded with `int31` topic
indices (not `uint16`), so indices `> 65535` round-trip (tested).

**Consumer behaviour (`dal_committee_storage.ml`):**
- `topic_assignment ctxt ~level` — the stored assignment for `level.cycle`; `[]` if
  absent (DAL disabled / pre-feature cycle / migration window).
- `delegate_to_line_count ctxt ~level` — `t_d * lines_per_topic` per delegate. **The
  same count applies to both the row and the column dimension** (symmetric
  assignment), so it is read once per cycle. Delegates with `0` lines are omitted.

### 3.2 Alternative: stateless top-`ceil` assignment (`assign_topics`, present but not wired)

The module also contains a *stateless* scheme (`assign_topics` / `topics_count` /
`topics_of_delegate`): each delegate independently takes the
`min(number_of_topics, ceil(k · stake_d/total · number_of_topics))` topic indices
with the smallest `blake2b(pkh ‖ index)`. Properties: exact per-delegate size,
small-baker floor (`>0` stake ⇒ `≥1` topic), maximal stability (depends only on
`pkh` and size), stateless.

Its weakness — and the reason Option B exists — is that per-index coverage is only
`≈ Poisson(k)`, so some topics can get **zero owners** at small `k`. This scheme is
**not** used by the cycle-boundary path (see §9: two `.mli` doc-comments still credit
it).

### 3.3 Per-slot line permutation (`topic_permutation`)

For a specific published slot, its per-cycle topic set is mapped to physical line
indices through a **per-slot permutation `π`** of `[0, number_of_topics)`:

- `π` ranks topic indices by `blake2b(row_root ‖ col_root ‖ index)` (seeded by the
  **whole commitment, both roots**, matching the DAL node's permutation), assigning
  rank as image → a bijection by construction; out-of-range inputs map to
  themselves. (This was `row_root`-only until the A2 fix; see spec-comparison.md.)
- Redrawn per slot, so the sampled line set is unpredictable until the slot is
  committed.
- At `B = 1` the topic index *is* the line index, so `π` is directly the line
  permutation.

`Dal_committee_storage.line_assignment ctxt ~level ~slot_index`:
1. find the published slot's `commitment` at `level`;
2. build `π` from `commitment.row_root`;
3. read the topic set **at the slot's committee level** (`published_level +
   attestation_lag − 1`) — so it agrees with the per-dimension attestation
   accounting across a cycle boundary;
4. return `(pkh, sort (map π topics))` per delegate. `[]` if no slot published there.

**Symmetric assignment.** A delegate's line set `L_d(slot) = π(T_d)` is the **same
for both dimensions**: it is responsible for **row-line `i` (checked against
`row_root`) and column-line `i` (checked against `col_root`) for each `i ∈
L_d(slot)`**. This is why `delegate_to_line_count` is per-dimension-agnostic.

**Known debt (in code comment).** `π = H(row_root)` is grindable by the producer,
who chooses the commitment; closing this needs an L1 post-inclusion beacon.

---

## 4. Attestation representation (`dal_attestations_repr.ml`)

A DAL attestation is a compact bitset carrying, **per slot, per dimension, per lag,
one bit**:

- Two dimensions: `Row` (offset 0) and `Col` (offset 1). `data_bits_per_slot = 2`;
  a (slot, dimension)'s data index is `2*slot + dimension_offset`.
- Multi-lag: the bitset holds a fixed `number_of_lags = |attestation_lags|`
  sub-attestations, each a bitset of slots at that lag. A low-bit **prefix**
  (`number_of_lags` bits) marks which lags are non-empty; the **data section** packs
  the non-empty lags in order as 8-bit chunks (bit 0 = `is_last`, bits 1..7 = seven
  data bits, i.e. covering 3½ slots × 2 dimensions per chunk).
- `empty` (bitset value 0) = nothing attested. Encoding size is unbounded in general
  but validation bounds it: `expected_max_size_in_bits = number_of_lags +
  number_of_lags · ceil(2·number_of_slots / 7) · 8`.

Core ops: `commit`/`is_attested` (per slot/dimension/lag), `decode` →
`{lag_index; row_slot_indices; col_slot_indices}` per non-empty lag. `commit` is
idempotent; encode/decode round-trips; malformed bitsets (chunk count over
`max_chunks`, spurious high bits beyond the scanned data) fail with
`Dal_invalid_attestation_bitset` (tested).

The intended attester semantics (test helper `dal_helpers.dal_attestations`): to
fully attest a slot, an attester commits **both** its `Row` bit and its `Col` bit
for that slot (see §5's AND rule). The node decides `Row` availability by verifying
its row-lines against `row_root`, and `Col` availability against `col_root`; the
protocol only records the bits.

`Slot_availability` is a sibling type used for the *result* (block metadata): a
**1-bit-per-slot** bitset (no dimension split) marking slots the protocol declared
available at each lag.

---

## 5. How a slot is declared available

Availability is decided at **block finalization**, from attestations accumulated
over a sliding window, by a **stake-weighted, two-dimension AND** rule.

### 5.1 Recording attestations during block application

For each applied attestation carrying DAL content, `apply.ml:record_dal_content` →
`Dal_apply.apply_attestations` → `Accountability.record_number_of_attested_shards`
(`dal_attestations_repr.ml:629`):

- decode the attestation bitset;
- for each non-empty lag → `published_level = attested_level − lag`,
  `committee_level = published_level + attestation_lag − 1`;
- **line-count gate:** look up the delegate's line count at that committee level
  (`committee_level_to_line_count`, derived from `delegate_to_line_count` /
  `Consensus.delegate_to_shard_count`). **Only if `> 0`** are its bits recorded —
  non-committee delegates are ignored.
- for each attested `(slot, Row)` add the delegate to that slot's `row_attesters`
  set; likewise for `(slot, Col)` into `col_attesters`. Recording is into **sets**,
  so re-recording the same attester is **idempotent**.

Validation time (`Dal_apply.validate_attestations`) additionally rejects an
attestation whose non-empty lag comes from a delegate *not* in the committee at that
level (`Dal_data_availibility_attester_not_in_committee`) — but a consensus-committee
member with an assigned line (every one has, by the small-baker floor) is a valid
DAL attester even with no legacy KZG shards (regression test
`test_attester_with_no_assigned_shards`).

### 5.2 Per-dimension stake accounting

For each `(published_level, slot)`, and independently per dimension, the recorded
attester **set** is reduced to an **`attested_stake`**:

```
attested_stake(dim) = stake_sum(attesters(dim))
                    = Σ_{a ∈ attesters(dim)} stake_weight_at_committee_level[a]
```

Crucially, **each delegate counts at its stake weight, not at its assigned-line
coverage** (`~k·σ`). This is what makes the accounting sound: a large staker with
stake `≥ 1/k` is assigned *every* line, so a covered-line-**union** count would let
it single-handedly vouch the whole slot. The regression test `test_whale_cannot_forge`
pins this: a whale with 20% stake (assigned all lines) yields
`is_proto_attested = false` against an 80% threshold; only an honest 80%-stake cohort
flips it true.

Denominator = **total committee stake at that committee level**
(`total_stake_weight` from `Delegate_sampler.stake_info`; varies per cycle). Read
per committee level (cached per cycle) in
`dal_slot_storage.delegate_to_stake_for_levels`.

### 5.3 The dimension threshold and the AND rule

A single dimension **clears** iff its attesters carry at least its threshold percent
of the total committee stake (`stake_threshold_reached`, exact over `Z`):

```
100 · attested_stake(dim) ≥ threshold(dim) · total_stake      (and total_stake > 0)
```

with `threshold(Row) = attestation_threshold_rows`,
`threshold(Col) = attestation_threshold_cols`. A zero-stake committee is never
attested. The two thresholds may differ (independent constants), though the defaults
are equal (`80`/`80`).

A slot is declared **available** (`is_proto_attested = true`) **iff BOTH dimensions
clear** (`mk_status`):

```
is_proto_attested  ⟺  stake_threshold_reached(Row)  AND  stake_threshold_reached(Col)
```

Consequences pinned by tests (`test_split_threshold`, `test_dal_attestation_single_dimension`):
- rows-only or cols-only attestation ⇒ **not** available, even if that one dimension
  reaches 100%;
- both at exactly the threshold ⇒ available;
- one dimension below threshold ⇒ not available.

The `attesters` field is the **union** of row and col attesters (used for
participation/rewards and the skip-list cell). The `attested_shards`/`total_shards`
fields are **informational only** now: `attested_shards = coverage_bps(Row) +
coverage_bps(Col)` in basis points (`total_shards = 2·10000`); the name is kept for
KZG skip-list-cell shape parity but no longer counts shards and does **not** drive
the verdict.

### 5.4 Merging across blocks, the sliding window, and the flip

`dal_slot_storage.finalize_attestation_history` (called at every block
finalization):

1. Unpack the stored `packed_history` (bitset-per-delegate form, indexed by the
   delegate's position in the cycle's stake ordering) into full attester sets,
   recomputing each dimension's stake from that cycle's per-delegate weights.
2. Merge this block's accountability per `(published_level, slot)`: union the new
   row/col attesters into the stored sets, recompute `attested_stake`, recompute
   `is_proto_attested`.
3. A slot is **newly attested** when it transitions `false → true` this block. Once
   `is_proto_attested`, it stays so (attesters only accumulate); a slot is inserted
   into the skip list at most once (guards in `update_skip_list`).
4. `record_participation` for the finalized level: every delegate that attested a
   *proto-attested* slot gets `attested +1 / attestable +1`; committee delegates
   that did *not* attest get `attestable +1` only. Note DAL **rewards track
   per-delegate participation**, independent of the global availability verdict
   (`test_dal_rewards`: three 1/3-stake bakers each attest their slot at different
   lags; the slot never reaches the 50% global threshold, yet all three earn DAL
   rewards).
5. Update the skip list (`Zodal_slot_repr.History`) with newly-attested and
   finalized-level cells; re-pack and store the pruned history; drop old headers.
6. **Prune** the history to the window: keep only `published_level > current_level −
   attestation_lag`. The finalized level (`current_level − attestation_lag`) is the
   last chance to attest; after it the slot's availability is frozen.

**Output.** Finalization returns a `Slot_availability` bitset (1 bit per slot per
lag) of the slots **newly declared available this block**, exposed in block metadata
as `dal_slot_availability`. Integration tests query it via
`Dal.Slot_availability.is_attested(metadata.dal_slot_availability, ~lag_index, slot_index)`;
after the attestation window closes the bitset for that slot is empty
(`test_dal_attestations_skip_list_insertion_scenario`).

---

## 6. End-to-end timing (worked example, defaults `attestation_lag = 5`)

1. Level `L`: publisher includes `Publish_commitment` (row_root, col_root,
   proof_digest). Publish-time check = ZODA structural validity of the bundle.
   `published_level = L`.
2. Committee for this slot is fixed at `committee_level = L + 4`
   (`= L + attestation_lag − 1`), via the *stored per-cycle* topic assignment for
   that level's cycle, permuted by `π = H(row_root)`.
3. For each `lag ∈ {1..5}`, at `attested_level = L + lag` (attestations injected on
   block `L + lag − 1`), committee delegates attest the `Row` and/or `Col` bit of the
   slot. Each recorded attester counts at its **stake at `committee_level`**.
4. At each finalization the stored history merges the new attesters; the slot is
   declared available the first block in which **both** `Row` stake ≥ `T_row·total`
   and `Col` stake ≥ `T_col·total`.
5. After `attested_level = L + 5` (the `finalized_level`) the slot leaves the
   window; its availability is final.

---

## 7. Invariants summary

Line assignment (production, Option B):
- Every topic index owned by **exactly `k`** distinct delegates (`k = min(coverage, v)`).
- `Σ_d t_d = k · number_of_topics`; per-delegate floor `1`, cap `number_of_topics`.
- Deterministic & order-independent (bit-identical across nodes).
- Near-minimal churn vs previous cycle (brute-force optimality gap `≤ 2` on small
  instances; observed overhead `≤ 4` bindings on 5 real mainnet cycles; regression
  guard `expected + 8`).
- Infeasible params ⇒ stored `[]` ⇒ consumers empty ⇒ delegates attest nothing
  (graceful); internal invariant break ⇒ fail-stop.
- `π` a bijection; same line set used for row and col (symmetric).

Availability:
- Per slot, two independent per-dimension stake tallies over **sets** of attesters.
- Stake-weighted (each delegate at its stake, never at line coverage).
- Available ⟺ Row clears `T_row` **AND** Col clears `T_col` (% of total committee
  stake at `committee_level`).
- Monotonic flip within a sliding window of `attestation_lag` levels; frozen after
  the finalized level.
- Participation/rewards are per-delegate, decoupled from the global verdict.

---

## 8. Data flow (one diagram)

```
cycle boundary (Delegate_sampler.select_distribution_for_cycle)
    k = min(dal_topic_coverage, v)
    rebalance_topics ~prev  ──►  Storage.Dal_committee_assignment[cycle]
                                      │  (exact k-coverage, min-churn, deterministic)
                                      ▼
per slot: line_assignment = π_{row_root}( topics_at(committee_level) )   [same set for Row & Col]

publish (level L)  ──►  Header{ id={L,index}, commitment={row_root,col_root} }

attest (levels L+lag-1, lag∈attestation_lags)
    record_number_of_attested_shards  (gate: delegate line-count>0 @ committee_level)
        └─ row_attesters / col_attesters  (sets, idempotent)

finalize (every block)
    merge into sliding history; per dimension attested_stake = Σ stake(attesters)
    is_proto_attested = (Row stake ≥ T_row·total) AND (Col stake ≥ T_col·total)
        └─ newly-attested ──► Slot_availability bitset (block metadata)
                          ──► skip list cell
    prune window: keep published_level > current_level − attestation_lag
```

---

## 9. Observed discrepancies (code vs. its own doc-comments)

These are worth checking against `dal-pq-notes/` in the comparison step:

1. **Stale `.mli` doc-comments credit the wrong assignment scheme.**
   `dal_committee_repr.mli`'s `assign_topics` docstring and
   `dal_committee_storage.mli`'s `topic_assignment` docstring both describe the
   assignment as the stateless top-`ceil` scheme (`ceil(k·stake·N)` smallest
   `blake2b(pkh‖index)`). The actual production path (`delegate_sampler.ml` →
   `Storage.Dal_committee_assignment` → `rebalance_topics`) is the stateful Option B
   min-churn rebalance (§3.1). `assign_topics` is dead relative to the cycle
   boundary.

2. **Size formula wording.** The `dal_topic_coverage` constant comment states the
   assignment size is `ceil(k · stake_fraction · number_of_topics)` (the §3.2
   formula), whereas Option B uses a largest-remainder apportionment of
   `k·number_of_topics` owner-slots (floor 1, cap N). The two agree approximately
   but not exactly.

3. **`attestation_threshold` (legacy, default 66) vs. `attestation_threshold_rows/cols`
   (default 80).** Availability is decided *solely* by the split per-dimension
   thresholds (§5.3). The single `attestation_threshold` still exists in the
   constants; its role in the ZODA availability path appears vestigial (verify
   whether it is still consumed anywhere for ZODA).

4. **`is_threshold_reached` (line-count based) is exported and documented but the
   verdict uses `stake_threshold_reached` (stake based).** The former (`attested_shards
   ≥ threshold·number_of_shards/100`) is retained (possibly test-only); the live rule
   is the exact-`Z` stake comparison.

5. **`number_of_data_bits`/naming.** `attested_shards`/`total_shards` fields and the
   function name `record_number_of_attested_shards` are ZODA misnomers kept for KZG
   skip-list-cell shape parity — they carry basis-point stake coverage, not shard
   counts.
