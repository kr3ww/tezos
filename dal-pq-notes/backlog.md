# ZODA PoC — backlog (possible, not required)

Improvements that are **not** required for the PoC step deliverables but that a
reader might reasonably expect from the design notes. Each entry names the doc
that motivated it and the current (deliberately simpler) state in the code, so a
"done" step is not mistaken for a gap. Removing an item means either implementing
it or explicitly deciding against it.

---

## 1. `No_assignment` as a first-class monitor-stream verdict (live + backfill)

- **Motivated by:** [attestation-interface.md](attestation-interface.md) Seam 1
  (the `No_assignment {committee_level}` verdict).
- **Current state (as of step 11):** the node emits only `Attestable_slot` on the
  monitor stream. A served delegate that is **not** in a slot's committee produces
  **no stream verdict** — the node stays silent, which the happy-path baker
  already reads as "do not attest". For observability the node **logs** the
  condition once per `(pkh, committee_level)` (deduplicated,
  `src/lib_zodal_node/daemon.ml` `emit_attestable_event`). The `No_assignment`
  constructor exists (it pins the wire shape) but is produced nowhere on the
  stream — see the TODOs at `daemon.ml` (`emit_attestable_event`) and the
  attestable-cache note further down the same file.
- **Improvement:** produce `No_assignment {committee_level}` as a real per-`(pkh,
  committee_level)` stream verdict, deduplicated across heads, and **backfilled**
  to a freshly-subscribing client (mirroring the `Attestable_slot` backfill in
  `emit`). This lets a subscriber positively distinguish "not in committee" from
  "in committee, lines still pending" without scraping logs.
- **Also consider:** whether that condition, once network-visible, should be logged
  at **Notice** rather than **Info** (zoda-agents §4: a network-visible verdict is
  logged at Notice from the step that creates it). Left at Info while it is
  log-only and diagnostic.
- **Why not required:** the baker acts only on positive `Attestable_slot` verdicts,
  so stream silence + a dedup log already covers the operational need.

---

## 2. `number_of_shards` — retire the vestigial reward unit (ZODA)

- **Motivated by:** [new-dal-parameters.md](new-dal-parameters.md) §1
  (`number_of_shards` becomes *derived* under ZODA — the line geometry `m = 2n`
  per dimension is fixed by `(slot_size, redundancy_factor)`, leaving no
  partitioning freedom).
- **Current state:** `number_of_shards` (default `= n`,
  `src/proto_alpha/lib_parameters/default_parameters.ml`) is still a standalone
  protocol constant threaded through the KZG-shaped incentive code. It carries
  **no ZODA meaning** and has **no economic effect**:
  - **Rewards cancel it out.** `delegate_rewards.ml` sets `reward_per_shard =
    dal_block_budget / number_of_shards`, and
    `delegate_missed_attestations_storage.ml`
    (`expected_dal_shards_per_slot_for_given_active_stake`) sets
    `expected_dal_shards = stake_fraction · number_of_shards · blocks_per_cycle`;
    their product (`delegate_cycles.ml`) is `dal_block_budget · stake_fraction ·
    blocks_per_cycle` — **`number_of_shards` divides out**.
  - **The penalty test never uses it.** `is_dal_participation_sufficient`
    compares `attested_slots / attestable_slots` (protocol-attested-*slot*
    counts, `record_dal_participation`) against `minimal_participation_ratio`.
  - **`dal_apply.ml` reads `delegate_to_shard_count` only as a
    committee-membership flag** (`Some n`, `n > 0`), never as a weight.
  - Its only hard constraint is `number_of_shards <= consensus_committee_size`
    (`constants_repr.ml`), a KZG invariant (a shard ≈ a consensus slot).
- **Improvement (the change to make):** drop the fake per-shard unit from the
  reward path and compute the reward directly:

  ```
  dal_rewards = dal_block_budget · (active_stake / total_stake)
                · blocks_per_cycle · participation
  ```

  removing `number_of_shards` from `delegate_rewards.ml`,
  `delegate_missed_attestations_storage.ml`, and `delegate_cycles.ml`, and
  dropping (or replacing) the `<= consensus_committee_size` check. The
  membership/availability side already has the ZODA-native
  `Dal_committee_storage.delegate_to_line_count` (`= topics_owned ·
  lines_per_topic` per dimension) — the honest per-delegate count.
- **Do *not* just retarget the constant to `2·number_of_lines`.** If a *global*
  per-level unit were still wanted, the honest ZODA value is the per-level
  *baker-line-assignment* total — both dimensions, each of the `m` lines owned by
  `k` delegates — i.e. `2 · dal_topic_coverage · number_of_rows` (`= 2·k·m`),
  **not** `2·m` (which drops the `k` coverage factor). But that value **cannot**
  live in `number_of_shards`: `2·4·1024 = 8192 > consensus_committee_size`
  (7000), rising to `16384` once `slot_size` is quadrupled (`m = 2048`) — the
  `<= committee_size` validation would reject it. Another reason to retire the
  constant, not re-point it.
- **Why not required:** it cancels in rewards (zero economic effect) and is
  absent from the penalty decision, so the PoC is correct with the current
  `= n` placeholder. This is a model-clarity cleanup, not a behavioural fix.

---

## Tracked elsewhere (not duplicated here)

- **Availability accounting — stake-weighted sum (done).** The verdict used to
  count a collision-aware **union of distinct topics** (`covered_count`), which
  [availability-accounting.md](availability-accounting.md) shows is **unsound** — a
  single large staker (`σ ≥ 1/k`) is assigned every line and forges availability
  alone. It now tallies the **stake-weighted sum** `Σ_{attesters} σ_a` per
  dimension against `T·Σσ` (`Accountability.stake_sum` / `stake_threshold_reached`;
  see availability-accounting.md, "Migrating the implementation to the stake-sum").
  The default per-dimension threshold is `80%` (a fraction of **stake**, not of
  covered lines). The availability tezt tests bake with `~keys:[]` (all delegates,
  round 0) so the whole committee stake vouches and the default 80% is asserted
  directly; the two-small-bakers tests set a lower threshold (16%) only because
  *there* just the two small bakers are served by the attester node, so only their
  combined stake can vouch (the bootstraps attest without DAL content).
