# DAL node memory growth — investigation summary

## Symptom

The `octez-dal-node` process running with an observer profile grows
indefinitely until OOM. Reproduced on the testnet `ushuaianet` with a node
configured as observer of all 160 slot indices:

```
./octez-dal-node run -d ... --observer 0,1,...,159
                            --publish-slots-regularly 1-9-<key>
```

Observed RSS trajectory before the fix (no profiling):

| Run | RSS @ 2 h | Avg. growth after warmup |
|---|---|---|
| Branch / master, defaults | 18 GB | ~7 GB/h |
| With `OCAMLRUNPARAM='o=20,O=20'` | 13 GB @ 1.9 h | ~4.4 GB/h |

OOM was reached after ~40 h at ~58 GB in a representative run.

## Root cause

**The DAL node's per-peer P2P pipes are unbounded by default**, while the
mesh contains observer-of-all-topics peers that absorb the full broadcast
volume. A slow such peer accumulates one fresh, serialized copy of every
broadcast in its writer pipe — without limit.

Two settings in `src/lib_dal_node/gossipsub/transport_layer_default_parameters.ml`
override Octez's normal `Some (1 lsl 23)` (8 MB) defaults:

```ocaml
let outgoing_message_queue_size = None   (* should be bounded *)
let write_queue_size = None              (* should be bounded *)
```

(Also `None` and worth bounding for symmetry: `read_queue_size`,
`incoming_message_queue_size`, `incoming_app_message_queue_size`.)

### Why this is exposed by observer profiles

A `mesh.json` snapshot from a 12-peer mesh on ushuaianet shows the
asymmetry:

```
peer_id                               topics    slots     pkhs
idrLaYuwEtKXF278KJGEHz4iN4k7ad          1280      160        8   ← slow peer
idsUmMVP3gZmm4KQ6pDLw7kc6QRXZv          1280      160        8
...                                      160      160        1   (×7 attesters)
...                                        8        1        8   (×2)
```

`1280 = 160 slots × 8 pkhs` is the full topic set. Two peers subscribed to
*everything* each receive 160× the broadcast volume of an
`8-topic` attester. If either falls behind for any reason (network
latency, CPU load, disk pressure), its writer pipe is the one that
balloons.

## Evidence the leak is on the writer side, not elsewhere

### Cache instrumentation rules out OCaml caches

A new `dal.cache_sizes` Notice event reports six in-memory caches
(`shards_mem`, `traps`, `statuses`, `finalized_commitments`,
`not_yet_published`, `shards_mem_total_shards`). All bounded, all stable
across many-hour runs:

```
shards_mem=307 slots (151455 shards total); traps=409 levels (541 payloads);
statuses=1920; finalized_commitments=800; not_yet_published=25
```

Even at maximum these account for ≤1 GB; cannot explain multi-GB growth.

### heaptrack attribution

A 30-minute heaptrack run (`/tmp/htrack.zst`) shows the top peak memory
consumer:

```
2.03 GB consumed by  Bytes.create payload  (p2p_socket.ml:86, write_chunk)
                  ↑ called via Writer.send_message loop (line 727)
                  ↑ on Handlers.on_request popping from the per-peer write pipe
```

This is the encrypted on-wire chunk allocated for each outgoing message.
Plus 303 MB from `Data_encoding.Binary_writer.to_bytes` (the encoding step
that runs before the chunk allocation).

### tcmalloc + pprof attribution (independent confirmation)

```
9.63 GB (86%)  large_allocate     ← OCaml major-heap allocs
1.51 GB (13%)  caml_ba_alloc      ← Bigarrays (KZG)
```

Cumulative paths in pprof, with the leaf allocators excluded:

```
 7.65 GB  Tezos_p2p__P2p_socket.loop / fun_6913 / fun_6521  (allocation sites)
 1.55 GB  Data_encoding.Binary_writer.to_bytes
 1.25 GB  Kzg.Degree_check.prove                            (transient KZG)
 0.99 GB  Gossipsub.Gs_callback_worker.handle_p2p_output    (broadcast worker)
```

The retention point is the per-peer writer pipe; the *allocation* site
(P2p_socket reader buffers) is misleading — those bytes flow
read → gossipsub → broadcast → many copies onto each mesh peer's writer
pipe.

### A core-dump backtrace caught the path live

A memtrace-induced crash captured the moment of a representative
allocation. The crashing thread's stack (truncated):

```
amplificator.ml:186     Binary_writer.to_bytes_exn  (encoding `proved_shards`)
amplificator.ml:243     process_query
amplificator.ml:278     loop  (recursive)
... (Eio worker thread, in lib_eio/unix/thread_pool.ml)
```

A second thread captured at the same moment:

```
gs_callback_worker.ml:125   handle_p2p_output → P2p_pool.find_by_peer_id
                                              → P2p.send (per peer per shard)
```

i.e. the amplificator was producing a reconstructed slot (512 shards) and
the gossipsub callback worker was fan-out-broadcasting each to all mesh
peers — exactly the burst pattern that fills slow peers' writer pipes.

## Why memory is retained even when the burst ends

Memory is retained even when the burst ends because the OCaml runtime
(and the underlying C allocator) treat freed memory as a **reserve**
rather than returning it to the OS. They grow the heap when they need
more space, but rarely give it back — the assumption is that if the
application needed *N* MB once, it will probably need it again soon. So
RSS reflects the highest amount of memory the process has ever needed at
once, not what it's actively using now. A single burst that briefly
pushes live memory to 10 GB will leave RSS at 10 GB indefinitely, even
if the working set drops back to 1 GB. Each subsequent burst can only
ratchet this floor higher.

### Low-level details

Three compounding factors mean RSS doesn't drop back even when queues
drain:

1. OCaml's major heap holds chunks on its own free list; only returns to
   libc when free area exceeds `max_overhead` (default 500% = 6× live).
2. glibc malloc only `sbrk`-shrinks when free space at the heap top
   exceeds `M_TRIM_THRESHOLD` (128 KB). Most P2P chunks are below this.
3. So the high-water mark of past activity sets the floor for current
   RSS.

Aggressive GC tuning (`OCAMLRUNPARAM='o=20,O=20'`) recovers ~40% of growth
(from ~7 GB/h to ~4.4 GB/h); the remainder is true live retention in the
queues themselves.

## Fix (landed)

The implemented fix is **gossipsub P5 application-specific peer scoring**:
the DAL node samples each connected peer's outbound queue depth, and
periodically submits a negative `app_specific_score` for peers that are
chronically saturated. With `app_specific_weight = 10` and a
`score_weight = 1000.0` in the scorer, sustained saturation drives the
peer's *total* score negative (overpowering the `topic_score_cap = 3600`
contribution). Two effects kick in:

- the publish gate (`publish_threshold = 0`) excludes the peer from
  direct publishes;
- the heartbeat's `maintain_topic_mesh` prunes the peer from the mesh
  (which is what actually stops forwarded shards from reaching it —
  mesh forwarding is not gated by score, only mesh membership is).

With the slow peer no longer in any mesh, its queue drains and memory
stays bounded *without* needing any explicit queue size cap.

Detailed walkthrough in "Gossipsub scoring — design and implementation"
below.

### What was tried first and why it didn't work

The investigation went through two earlier attempts before settling on
scoring:

1. **Bounded queues at 8 MB then 16 MB**
   (`outgoing_message_queue_size`, `write_queue_size`). Memory stabilised
   (~5 GB plateau) but introduced *head-of-line blocking*: when one peer's
   writer pipe filled, `P2p.send` blocked the broadcast loop, stalling
   broadcasts to *all* other peers. Result: published slots went
   unattested. Reverted.

2. **Parallel broadcast loop**: N fibers each popping from the gossipsub
   output stream concurrently. Slot attestation broke completely.
   Root cause: the gossipsub `Worker.Stream` is backed by `Lwt_stream`,
   which is not designed for multiple concurrent consumers — items got
   silently dropped. Reverted.

Both attempts taught us something:

- The unbounded queues *can* be safe if a peer never sustains saturation
  long enough to fill them — which is exactly what P5 scoring enforces.
- HOL is fundamental to any approach that back-pressures the broadcast
  loop; the only ways around it are dropping messages (loses reliability)
  or excluding the slow peer (what scoring does).

### Validation of the P5 scoring fix

The fix went through two iterations before settling.

**Iteration 1 (`score_weight = 100`):** 12.6 h ushuaianet run.

| Metric | Result |
|---|---|
| RSS plateau (2–11 h) | 15.5 GB stable |
| End-of-run (12 h+) | growth resumed: 15.5 → 20 GB in ~3 h |

That looked great for 10 h but ultimately the leak reappeared. Cause:
even with the scorer firing `score = -100, saturation = 1.0`, the
slow peer's *total* score remained positive (~+2600), so the
heartbeat's mesh-prune step (which fires on negative total score)
never engaged. Mesh-forwarded shards kept reaching the peer; its
scheduler queue grew. We had only blocked the publish path, not the
forwarding path.

The math: `total = min(topic_score_cap, topic_scores) + p5`. In the
DAL config `topic_score_cap = 3600` and `app_specific_weight = 10`,
so `p5 = -100 × 10 = -1000`, and a peer with positive topic-score
(time-in-mesh, first-message-deliveries) reaches +3600 easily —
total stays +2600.

**Iteration 2 (`score_weight = 1000`):** 5+ h ushuaianet run, no
other changes. With the larger weight, P5 contribution is up to
`-10000`, overwhelming the +3600 topic-score cap. The heartbeat
prunes the saturated peer from mesh within one tick (~1 s) once the
scorer submits a negative score in a scoring window.

| Metric | Result |
|---|---|
| RSS warmup (0–2 h) | 1.2 → 5.7 GB |
| **RSS plateau (2–5 h, ongoing)** | **5.5–5.7 GB, stable** |
| Slot attestation | working throughout |
| `dal.gs.peer_scorer_exception` events | 0 |

Compared to master (no fix), where memory grows continuously at ~7
GB/h and reaches OOM around 40–60 h.

**Per-peer scoring dynamics** observed in the second run: the
heavy-observer peer cycles through:

```
saturated -> score -1000 -> heartbeat prunes from mesh -> queue drains
  -> saturation 0 -> score 0 -> peer eligible to re-graft
  -> saturated again -> ...
```

Cycle period roughly matches the `prune_backoff = 60 s` and the
scoring window (30 s). The slow peer briefly receives forwards
between cycles but never accumulates more than a few MB before
being pruned again.

**Saturation signal distribution** (the `max(write_peak,
sched_write)` value reported per peer per scoring window):

- Most windows: signal < 100 (healthy)
- Slow peer occasionally peaks > 1000 (saturating bursts that
  trigger scoring)
- The original ~1 M item peak observed in iteration 1 no longer
  recurs — once the heartbeat actively prunes the peer, the
  scheduler queue stays small

That ~1 M items peak in the I/O scheduler queue (one layer below
the writer pipe) is where the leak actually manifested in iteration
1. The writer pipe peaks were modest (~640 items) because the
writer pipe drained promptly into the scheduler queue; the
scheduler queue was the layer that accumulated. Once the heartbeat
prunes the saturated peer, both layers stay empty.

## Gossipsub scoring — design and implementation

The libp2p gossipsub spec defines seven peer-score components ("P1"
through "P7") that aggregate into a single float per peer. The DAL node
configures all seven (in `gs_default_parameters.ml`), but a critical
subset is **deactivated**. Below is the score landscape as it stands
today.

### Current configuration

| Component | Description | DAL weight | Effect today |
|---|---|---|---|
| **P1** time-in-mesh | rewards peers that stay in mesh | `1.0` | active — small positive contribution |
| **P2** first-message-deliveries | rewards peers that deliver new msgs first | `1.0`, cap 2000, decay 0.5 | active — modest positive |
| **P3** mesh-message-deliveries | penalises peers that *under-deliver* in mesh | **`0.` (disabled)** | **inactive** |
| **P3b** mesh-failure-penalty | penalises peers pruned with delivery deficit | **`0.` (disabled)** | **inactive** |
| **P4** invalid-message-deliveries | strong penalty for bad messages | `-1.0` | active — rare in practice |
| **P5** app-specific | DAL-controlled per-peer score | weight `10.0`, **but `set_application_score` is never called** | **infrastructure present but unused** |
| **P7** behaviour-penalty | penalty for protocol misbehavior | `-10.0` | active — rare |
| `topic_score_cap` | upper bound on the sum of topic contributions | `Some 3600.` | active |

Aggregate score thresholds:

| Threshold | Value | Effect at score below threshold |
|---|---|---|
| `publish_threshold` | `0.0` | local node does **not publish** to that peer |
| `gossip_threshold` | `0.0` | local node does **not gossip** with that peer |
| `accept_px_threshold` | `0.0` | local node does **not accept peer-exchange** from that peer |

So a peer whose score drifts negative is *already* excluded from our
publishes. The mechanism is there. **The problem is that nothing today
drives the slow peer's score negative**: P3/P3b are disabled, and
P5 (the application channel) is plumbed but unused.

### Why P3 ("mesh-message-deliveries") is disabled

The comment in `gs_default_parameters.ml:50-52` reads:

```
(* This part of the score is deactivated because we cannot predict a
   delivery weight. *)
```

P3 works by counting how many messages a mesh peer delivers per topic per
unit time, comparing against `mesh_message_deliveries_threshold`, and
penalising shortfalls. The libp2p reference assumes roughly uniform
traffic per topic, which doesn't hold for DAL — different topics have
very different message rates (the topic `(slot_index=9, pkh=X)` for an
active baker carries a shard every L1 level; the topic
`(slot_index=42, pkh=Y)` may be essentially silent if no baker publishes
on it). Setting a single per-topic threshold across all DAL topics would
penalise peers on quiet topics unfairly.

P3 *could* be made to work with `Topic_score_limits_family` (already
supported by `tezos-gossipsub`, see `gossipsub_intf.ml:185-195`), which
lets each topic carry its own parameters. But this requires:

- estimating per-topic message rates at runtime, or
- hard-coding rate categories (baker-active vs. observer-only)

Either is a research project. And it would only catch *per-topic*
laggards, not the actual situation we're seeing: a peer subscribed to
all 1280 topics, each of which it *can* deliver, but whose aggregate
throughput exceeds its line/CPU capacity. From any single topic's
viewpoint that peer looks fine.

So P3 is not the right hook for this specific failure mode.

### Why P5 ("app-specific") is the right hook

P5 is, literally, "DAL gets to put a number on each peer for whatever
reason it likes." The infrastructure is in place:

```ocaml
(* src/lib_gossipsub/gossipsub_intf.ml:423-425 *)
val set_application_score : t -> float -> t
```

…and the worker accepts a `Set_application_score` input
(`gossipsub_intf.ml:892`). The DAL has the signal (per-peer writer-queue
saturation, observable directly from `P2p_socket.queue_sizes`). What's
missing is the glue.

The proposed signal is **fraction of time a peer's writer queue exceeds
some saturation threshold**, computed in a rolling window:

```
sample every heartbeat (1 s):
  if Lwt_pipe.Maybe_bounded.length writer_pipe ≥ 0.8 × cap
  then near_cap_counter += 1

every N heartbeats (say, 30):
  fraction = near_cap_counter / N
  near_cap_counter = 0
  set_application_score peer (- K × fraction)
```

With `K = 1000`:

- A peer at 100% saturation for the whole window gets `app_score = -1000`
- Multiplied by `app_specific_weight = 10` ⇒ contribution `-10000` to
  the total score
- The other positive contributors (P1, P2) are capped at
  `topic_score_cap = +3600`
- Net total score reaches ~`-6400`, below zero, so
  *(a)* the peer is excluded from direct publishes
  (`publish_threshold = 0`) and
  *(b)* the heartbeat's `maintain_topic_mesh` prunes the peer from
  every mesh it was in (mesh forwarding is not directly gated by
  score, but mesh membership is).
- Result: no more shards reach the peer, its writer queue drains.

Why `K = 1000` rather than `K = 100`: an earlier iteration of the fix
used `K = 100`, giving P5 contribution `-1000`. That dropped the peer
below `publish_threshold` but the total score stayed *positive*
(~+2600 because of the +3600 topic cap), so the heartbeat never
pruned the peer from mesh and forwarded shards kept arriving. The
memory leak reappeared after ~10 h. `K = 1000` makes the total score
negative on saturated peers, engaging the mesh-prune path.

A peer briefly saturated (one burst of 30 seconds, then idle) gets a
transient score dip but recovers as the score decays back.
`mesh_message_deliveries_decay = 0.5` is the decay multiplier per
heartbeat cleanup; using the same for app score gives roughly 1-minute
half-life on score recovery.

### Implementation

The scoring is wired up across two layers, ~200 lines total:

1. **`tezos-gossipsub` library extension.** The gossipsub automaton
   already exposes `set_application_score`, but the Worker's `app_input`
   variant only accepted `Publish_message | Join | Leave`. Added a fourth
   variant `Set_application_score of {peer; score}` in
   `gossipsub_intf.ml` and `gossipsub_worker.ml`, and a handler in
   `apply_app_event` that delegates to the existing automaton primitive.

2. **`Peer_scorer` module in `gs_callback_worker.ml`.** A detached fiber
   started alongside the gs callback worker. Every second it samples each
   connected peer's saturation signal; every 30 samples it submits a score:

   ```ocaml
   saturation_signal = max(writer pipe peak, I/O scheduler write queue depth)
   if saturation_signal ≥ saturation_threshold then
     state.near_cap_count <- state.near_cap_count + 1
   state.total_samples <- state.total_samples + 1
   if state.total_samples ≥ window_size then
     fraction = near_cap_count / total_samples
     score    = - score_weight * fraction
     Worker.app_input gs_worker (Set_application_score {peer; score})
     reset counters
   ```

3. **Per-pipe peak tracker in `P2p_socket`.** A `mutable peak : int ref`
   on each Reader.t and Writer.t, updated after every push. The reader of
   `queue_sizes` reads-and-resets the peak, so successive samples partition
   time into windows and a transient burst that drains between two
   instantaneous samples is still caught.

4. **`P2p_io_scheduler.write_queue_length`** exposed via `P2p_socket`,
   `P2p_conn`, and `P2p` so the scorer can see the scheduler queue
   (the layer below the writer pipe). Without this signal the scheduler
   queue's accumulation was invisible — and was the actual leak point.

5. **`dal.gs.peer_app_score` Notice event** fired once per peer per
   scoring window, reporting `(peer, score, saturation_fraction,
   max_saturation_signal)`. Lets us see scoring decisions and saturation
   signal sizes in the daily log.

### Tunables

| Constant | Value | Rationale |
|---|---|---|
| `saturation_threshold` | 300 items | Just above the natural-burst high end (~640 items observed); peers in this range get partial penalty. |
| `sample_interval_s` | 1.0 s | One sample per second. Cheap. |
| `window_size` | 30 | A score decision every 30 s per peer. |
| `score_weight` | 1000.0 | Max negative app_score = -1000; with `app_specific_weight = 10`, P5 contribution = -10000. This must exceed `topic_score_cap × 1 = 3600` so the *total* score becomes negative and the heartbeat's mesh-prune step engages — otherwise the slow peer keeps receiving mesh-forwarded shards even though we've blocked publish. See "Validation" section above. |

A peer at 100% saturation for the whole window gets `score = -1000`;
P5 contribution `-10000`. Combined with the +3600 topic-score cap,
the *total* score is at most `-6400`, below zero, so the heartbeat's
mesh-prune step removes the peer from mesh on the next tick. Per-peer
recovery time depends on `prune_backoff` (60 s in the DAL config) and
gossipsub's score decay.

### Risks and caveats

1. **Score thrashing.** A peer whose saturation is bursty rather than
   sustained can oscillate around `publish_threshold` — excluded
   briefly, then re-included. Gossipsub's mesh-graft / prune dynamics
   smooth this somewhat. Not observed at problematic levels in the
   12.6 h run, but worth keeping an eye on under different workloads.

2. **Self-DoS under network-wide pressure.** A naively-tuned scorer can
   mass-exclude legitimate but modestly-slow peers during a network
   spike, leaving the mesh thin and harming reception. The constants in
   place are conservative; bears monitoring on busier nets.

3. **Asymmetric scoring.** Our scorer only knows about *our* view of the
   peer's slowness. If many nodes implement the same scorer and converge
   on excluding the same heavy-observer peer, that peer can be
   effectively partitioned. In our case the correct outcome (the heavy
   observer cannot sustain the load anyway), but worth flagging if
   heavy-observer profiles are expected to be supported as
   first-class.

4. **No config knobs yet.** `saturation_threshold`, `sample_interval_s`,
   `window_size`, `score_weight` are hardcoded constants. Should be
   moved into the gossipsub config so operators can tune without
   rebuilding.

5. **Long-term: P3 (per-topic mesh-delivery) is still disabled.**
   Resurrecting it with `Topic_score_limits_family` parameters would
   add a complementary signal that catches *per-topic* laggards (peers
   slow on some topics but not others). Lower priority now that P5
   covers the aggregate case.

## Open issues / suggested follow-ups

1. **Make the scoring constants config-tunable.** Currently hardcoded:
   `saturation_threshold = 300`, `sample_interval_s = 1.0`,
   `window_size = 30`, `score_weight = 1000.0`. These should be
   exposed in the gossipsub config so operators can adjust them
   per-network.

2. **Confirm long-term stability.** Iteration 2 was observed stable
   for 5+ h at ~5.7 GB RSS. A 24+ h run would confirm there is no
   slow drift.

3. **`no_connection_for_peer` is still elevated.** Was ~10³/day on
   master, ~7.6×10⁴/day under the bounded-queue attempt. With the
   final P5-scoring fix it should be back near baseline; worth
   verifying.

4. **`publication_failed` warnings carry the pre-existing
   L1-mempool-conflict issue.** Not regressed by this work; mentioned
   for completeness so reviewers don't get distracted by it.

5. **P3 (per-topic mesh-delivery) reactivation.** P3 is currently
   disabled across all DAL topics because of mixed message rates per
   topic. With `Topic_score_limits_family` parameters it could be
   reactivated as a complementary signal to P5. Larger project; not
   needed for the current case.

6. **Heavy observer profiles.** A node running `--observer 0..159`
   is, by design, the heaviest possible DAL workload. The investigation
   was triggered by such a node; the fix makes it survivable. Whether
   this configuration should be encouraged as a supported pattern, or
   whether the protocol should make it harder to set up, is a separate
   design question.

## File / commit references

Patches live on branch `eugenz@p2p-queue-sizes-event`.

### Commits that constitute the proposed fix

| Commit | Summary |
|---|---|
| `13dfb75f51` | Periodic `dal.cache_sizes` Notice event |
| `bae59acf81` | Periodic `dal.p2p_queue_sizes` Notice event |
| `8ac756af0f` | Per-pipe peak-length tracking in `P2p_socket` |
| `b5fe5cf521` | gossipsub/DAL: implement P5 application-specific peer scoring |
| `c415aafe7f` | DAL: emit `dal.gs.peer_app_score` Notice event |
| `057e349149` | DAL: Peer_scorer should sample peak queue length, not instantaneous |
| `0cfd651940` | DAL: lower `Peer_scorer.saturation_threshold` 1000 → 300 |
| `1c5892cecf` | P2P + DAL scorer: include I/O scheduler queue depth in saturation signal |
| `01631f1367` | DAL: drop the unused parallel-loop scaffolding |

### Commits that documented dead ends, then reverted

These commits represent the bounded-queue and parallel-loop approaches
that were tried and found inadequate. Kept in the branch history for
the record; would be squashed away or omitted from a clean RFC branch.

| Commit | Summary |
|---|---|
| `a5bf453d41` | Bound `outgoing_message_queue_size` to 8 MB |
| `78a75673c7` | Bound `write_queue_size` to 8 MB |
| `8c5b106348` | Double both bounds to 16 MB (HOL mitigation attempt) |
| `1d93fc46c3` | Parallelize the gs_callback_worker output loop |
| `63642d28bb` | Fix sender_fiber state-access bug |
| `ed2efb07b3` | Disable parallel sender fibers (Lwt_stream multi-consumer issue) |
| `2b0f620cf4` | Revert the queue bounds |
| `a839fde4cb` | Revert the temporary disabling of Peer_scorer |
| `9257be9053` | Temporary disable of Peer_scorer (reverted) |
