# ZODA attestation interface contract

This pins the two seams that let the **attest** work (HLP steps 9-c + 10) proceed
on three parallel tracks without colliding:

- **Track A — DAL node** (`src/lib_zodal_node`, `src/lib_zodal_node_services`):
  verify lines (step 8), subscribe a served delegate to its assigned topics
  (step 9-c), run the proximity test, and **produce** the `attestable_slots` RPC.
- **Track B — protocol** (`src/proto_alpha/lib_protocol`): define the **2-bit**
  `dal_attestations_repr`, the per-dimension accountability, and the split
  threshold (step 10). Independent of the node.
- **Track C — baker** (`src/proto_alpha/lib_delegate`): **consume** the RPC and
  emit the 2-bit attestation. No baker fork — RPC-coupled via
  `--dal-node-endpoint` — but its DAL logic is adapted to both seams below.
  Depends on A (RPC shape) and B (attestation type); it is the join point.

Background: [design.md](design.md) §3 ("Bitset encoding — two bits per slot",
the proximity test), HLP [step 10](HLP-pq-dal-zoda.md).

---

## Seam 1 — `monitor_attestable_slots` RPC (node → baker)

The baker consumes the **streaming** monitor RPC (see
`proto_alpha/lib_delegate/node_rpc.ml`, `monitor_attestable_slots`):

```
GET /profiles/<pkh>/monitor/attestable_slots
```

The per-level pull form
`GET /profiles/<pkh>/attested_levels/<l>/attestable_slots` is **deprecated**
(only older protocols use it); the ZODA node need not provide it.

KZG today streams `Types.Attestable_event.t`:

```ocaml
type t =
  | Attestable_slot of {slot_id : slot_id}
  | No_shards_assigned of {committee_level : level}
  | Slot_has_trap of {slot_id : slot_id}
  | Backfill of {backfill_payload : backfill_payload}
```

ZODA: an attestable event reports *which dimensions* the node can vouch for, so
`Attestable_slot` gains a per-dimension pair (the rest is shards→lines renaming).

```ocaml
(* What THIS delegate's node can vouch for after the proximity test (design §3).
   [row] ⇔ it holds and verified *all* rows assigned to [pkh] for the slot
   (Merkle paths to [row_root] + proof-vector consistency); [col] likewise
   against [col_root]. Independent: all-rows / missing-a-column ⇒
   {row = true; col = false}. *)
type dimension_attestation = {row : bool; col : bool}

type t =
  | Attestable_slot of {slot_id : slot_id; dimensions : dimension_attestation}
  | No_assignment of {committee_level : level}  (* was No_shards_assigned *)
  | Slot_has_trap of {slot_id : slot_id}        (* trap path, step 11 — not in the step-10 happy path *)
  | Backfill of {backfill_payload : backfill_payload}
```

- The node emits `Attestable_slot` once it has run the proximity test on the
  delegate's assignment for a published slot; `dimensions` says whether the row
  side, the column side, or both cleared.
- **Inputs the node computes this from:** the per-delegate assignment `S_pkh`
  from the step-9-a/9-b L1 RPC, the verified lines in its store (step 8), and the
  proximity test (design §3 steps 2–3). For the **first** e2e, reconstruction of a
  missing assigned line from the orthogonal dimension (design §3 step 1 / §6
  repair) is **out of scope** — assume every assigned line arrives over gossip.

> **`No_assignment` is log-only (as of step 11).** The node emits only
> `Attestable_slot` (the per-dimension verdict) on the monitor stream. When a
> served delegate is not in a slot's committee, the node stays **silent on the
> stream** rather than emitting a `No_assignment {committee_level}` verdict: the
> happy-path baker attests only slots it is positively vouched for, so stream
> silence already means "do not attest". Since step 11 the node additionally
> **logs** the condition once per `(pkh, committee_level)` (deduplicated, in
> `daemon.ml`'s `emit_attestable_event`) so operators can distinguish "not in
> committee" from "in committee, lines pending". The `No_assignment` constructor
> is wired (it pins the wire shape) but is **not produced on the stream**;
> promoting it to a first-class stream verdict with live+backfill dedup is a
> possible future improvement, not required for the PoC — see
> [backlog.md](backlog.md).

---

## Seam 2 — the 2-bit on-chain attestation (`dal_attestations_repr`)

Today one bit per slot per attester; ZODA doubles it.

```
per attester, per slot:
  row_bit = 1 ⇔ all my assigned rows of Z verified
  col_bit = 1 ⇔ all my assigned columns of Z verified   (set independently)
```

- `dal_attestations_repr.{ml,mli}`: the per-slot bitset width doubles. Keep
  `row_bit` / `col_bit` adjacent per slot (e.g. bit `2*slot` / `2*slot+1`), or a
  per-dimension sub-bitset — Track B's call, but the **layout must be documented
  here once chosen** so Track C encodes to it.
- **Baker mapping (Track C):** the baker accumulates the streamed
  `Attestable_slot` events for the attested level and, per slot, sets
  `row_bit := dimensions.row` and `col_bit := dimensions.col`. No other source.
- **Accountability + threshold (Track B, protocol):** the tally is a
  **stake-weighted sum** of the attesters (mandated by
  [availability-accounting.md](availability-accounting.md), design §3), *not* a
  line-count:

  ```
  count_rows[slot] = Σ_{a : row_bit set} σ_a
  count_cols[slot] = Σ_{a : col_bit set} σ_a
  slot_available[slot] ⇔ count_rows ≥ T_row·Σσ AND count_cols ≥ T_col·Σσ
  ```

  where `σ_a` is the delegate's committee stake weight and `Σσ = Σ_a σ_a` the
  total committee stake (both already held by the protocol via the step-9
  committee / `Delegate_sampler.stake_info`). New constants `T_row`, `T_col`
  (defaults ≈ 80% at rate ½; see new-dal-parameters.md); update
  `Accountability.attestation_status` and its `is_proto_attested` verdict
  (computed via `stake_threshold_reached`, over `Z`). Files:
  `dal_attestations_repr.{ml,mli}`, `constants_parametric_repr.ml`.

  > **Implemented as the stake-sum.** An earlier version tallied the **distinct
  > union** of covered topics (`Accountability.covered_count`, denominator
  > `number_of_topics`), which [availability-accounting.md](availability-accounting.md)
  > shows is unsound (a single large staker forges availability); the
  > `Σ rows_assigned(a)` line-sum first written here was *also* wrong (over-counts
  > coverage by ≈`k`×). Both were replaced by `Accountability.stake_sum` against
  > `T·Σσ` (`stake_threshold_reached`, over `Z`).

---

## First-e2e shortcut (defer 9-c)

A minimal happy-path test can exercise Seam 1 + Seam 2 **without** step 9-c: run a
single DAL node serving one attester with the current fixed/full slot-0
subscription, let every line arrive over gossip, verify (step 8), have the
proximity test pass, the RPC report `{row = true; col = true}`, the baker emit the
2-bit attestation, and the protocol count it to `slot_available`. The
committee-driven subscription (9-c) is then the second e2e, where the assignment —
not a fixed full subscription — decides which bits a delegate can set.

---

## Crawl timing & where block attestations are (not) used (divergences from KZG)

The KZG node splits the two Tenderbake finality boundaries: it reads **published
slot headers at the payload-final level** (HEAD−1) but reads **attestations at the
block-final level** (HEAD−2) — `src/lib_dal_node/block_handler.ml`,
`finalized_payload_level = level + 1`, comment *"If L = HEAD~2, then HEAD~1 is
payload final."*

The ZODA node collapses both into a **single** boundary. The head loop sets
`finalized_level = head_level − 2` (`daemon.ml:1096`) and reads *everything* at it:
published headers (`read_published_headers`, `daemon.ml:759-762`), publication
bundles (`:786`), skip-list cells (`:917`), and attestations for the accuser
(`get_dal_attesters ~attested_level:finalized_level`, `:1022`). Consequence for
dissemination: **a slot whose commitment is in the block at level n has its proof
vectors and lines broadcast at head = n+2** (i.e. when `finalized_level = n`), via
`disseminate_local ~finalized_level ~headers` (`daemon.ml:942-985`, matching the
node's own produced slots by commitment in `Slot_cache`) — one block later than
KZG's payload-final dissemination. Block-final ⊃ payload-final, so this is safe and
simpler, but it is a divergence from the sibling, not a design choice — name it as
such (§1 faithful-sibling rule).

> **Block DAL attestations feed only the accuser, never availability or
> retention.** ZODA reads the per-delegate `dal_attestation` bitsets from L1
> (`l1_tracker.ml:407-442`) and uses them in exactly one place: `run_accuser` →
> `Accuser.candidates` (trap denunciation, HLP step 12; `daemon.ml:1013-1088`).
> There is **no** "read bitset → mark slot Attested/Unattested → drop unattested
> shards" path (the KZG `update_slot_header_status` /
> `remove_unattested_slots_and_shards`). Retention is purely level-window-driven
> (`line_floor`, `payload_floor`, `slot_cache_floor`, `attested_data_floor`,
> `daemon.ml:842-904`), and the availability verdict is computed **independently
> and arrival-driven** (`emit_attestable_event`, the proximity test on
> gossip-received lines). Nothing cross-checks the on-chain bitset against the
> node's own verdict. The flow is **node → baker → protocol** (Seams 1+2); the
> bitset flows back into the node only as denunciation evidence, inverting KZG's
> "node consumes attestations to set slot status".
