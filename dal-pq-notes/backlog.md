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
