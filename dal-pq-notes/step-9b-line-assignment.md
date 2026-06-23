# Step 9-b — Per-slot line assignment (`line_assignment`, `π = H(commitment)`)

> Capability: **"For each published slot, the protocol says which physical line
> each delegate's topics carry."** Protocol-only commit, parallel to
> [step 9-a](step-9a-topic-assignment.md). The node-side `Join`/validation that
> consumes this is step 9-c.

## 1. Where 9-b sits

Step 9 splits into three pieces (see [9-a §1](step-9a-topic-assignment.md)):

| sub-step | concern | timescale | what it produces |
|---|---|---|---|
| 9-a (done) | topic assignment `T_A` | per cycle (stake) | virtual topic indices per delegate |
| **9-b (this)** | **line assignment via `π`** | **per slot (commitment)** | physical line indices per delegate |
| 9-c | (un)subscribe + validate | per cycle / level | node `Join`/`Leave` + message validation |

`T_A` (9-a) is **virtual** and stable across a cycle so the gossip meshes stay
warm. Which **physical** line of a given slot flows through each topic is decided
per slot by a permutation `π` of the topic-index space, derived from that slot's
published commitment. A delegate holding virtual topics `T_A` holds physical
lines `π(T_A)` for that slot.

Subscription (9-c) depends only on `T_A` (9-a) — a peer joins its stable virtual
topics. `π` (9-b) decides only *which physical line* rides each topic and gates
*message validation* (a `Line` is valid on topic `t` iff it is the committed line
**and** its physical index is `π(t)`). So 9-b is independent of subscription and
carries the soundness-ordering / unpredictability concern.

## 2. From topics to lines: `π` then `ε`

In the **general case** the line assignment is the composition of two maps over
the index spaces (`nb_topics = m/B` topics/buckets, `m = nb_topics·B` lines per
dimension):

```
π : {0..nb_topics−1} → {0..nb_topics−1}        permutation of the topic-index space
ε : {0..nb_topics−1} → size-B subsets of {0..m−1}    bucket → its lines
```

so topic `t` carries lines `ε(π(t))`, and a delegate holding `T_A` holds
`⋃_{t∈T_A} ε(π(t))`. With bucketing off (**`B=1`, the default**), `nb_topics = m`
and **`ε` is the identity** (`ε(p) = {p}`), so the composition collapses to `π`
alone — topic `t` carries line `π(t)`. **Only `π` is materialised** (named
`topic_permutation`, the `π = H(commitment)` below); `ε` becomes a real function
when `B>1` lands.

```
π = rank topic indices by blake2b(commitment ‖ index)
```

**Domain and codomain of `π`.** `π : {0..nb_topics−1} → {0..nb_topics−1}` is a
**self-map of the topic-index space** — a bijection from that set *onto itself*.
It is **not** a map between a topics set and a differently-sized lines set.

Why the topic-index space *is* the line-index space here: by design
`nb_topics = m` (the number of line indices per dimension), and — square data,
symmetric assignment (9-a) — one index set `{0..m−1}` is shared by both rows and
columns. So per dimension the topic indices and the line indices are the *same*
set, and "topic `t` carries physical line `π(t)`" is a permutation of `{0..m−1}`.
(The slot's *total* topic count is `2·nb_topics+1` — rows + cols + proof-vecs —
but `π` acts per-dimension on `{0..nb_topics−1}`.)

Two cases where topic-count ≠ line-count:
- **Bucketing** (deferred, `B>1`): `nb_topics = m/B < m`, a topic is a bucket of
  `B` lines, so topic→lines is one-to-`B`. `π` is still a bijection — it permutes
  the *bucket* index space `{0..nb_topics−1}`; a separate `1→B` expansion maps
  each bucket to lines. Default `B=1` ⇒ `nb_topics = m` ⇒ `π` is a line
  permutation.
- **Placeholder decoupling (a real constraint):** `nb_topics` is currently a
  standalone constant (8192), *not yet* derived from a slot's actual `m`. `π`'s
  outputs are valid line indices only when `nb_topics = m` — the open 9-a TODO
  ("derive nb_topics from the cryptobox parameters"). No runtime breakage today
  (9-b only computes the assignment), but 9-c validation and step 10 depend on it.

- **Bijection by construction** — `π(t)` is the rank of `t` in the hash order, so
  the image is exactly `{0..nb_topics−1}` (no aliasing). Measure-preserving,
  hence coverage (9-a) is invariant under `π`.
- **Redrawn per slot** — each commitment differs, so the sampled physical-line
  set is **unpredictable until the slot is committed**. This is the "commit
  before you see the challenge" ordering the proximity-soundness bound needs
  (design.md §4, "assignment unpredictability"): corruptions are fixed at commit
  time, then `π` decides who checks which line, so a corrupted line is
  colluder-covered only with probability `≈ f^k`.
- **Deterministic / stateless** — pure function of `(commitment, nb_topics)`,
  integer hash compare (no floats), so every node agrees.

### Known debt — producer grinding

`π = H(commitment)` and the **producer chooses the commitment**, so it can grind
encodings until `π` steers its corruptions onto colluding attesters (lifting the
success probability to `≈ G·q·f^k`). A commitment-only source therefore secures
`π` only against **non-producer** adversaries (external targeted DoS, attesters
acting on foreknowledge). Defending the **colluding producer** needs an **L1
beacon/seed fixed *after* the commitment is included**, mixed into `π` — at the
cost of the assignment not being known until a later block (a timing/liveness
tradeoff). Deferred, as decided for the shownet; documented in code and in
design.md §4 ("Randomness source — open"). This debt lives entirely in 9-b.

## 3. Files & changes (all `src/proto_alpha/lib_plugin/`)

- **`dal_services.{ml,mli}`** —
  - `topic_permutation : commitment -> nb_topics:int -> (int -> int)` — `π` as a
    function `topic index → topic index` (the line index at `B=1`), via the
    sort-by-hash above (reuses 9-a's
    `compare_ranked`; serialises the commitment through
    `Dal.Slot.Commitment.encoding`, since `to_bytes` is not re-exported in
    `Alpha_context`).
  - `line_assignment ctxt ~level ~slot_index` — looks up the slot's on-chain
    commitment (`Dal.Slot.find_slot_headers`), computes `π`, and returns each
    delegate's physical lines `ε(π(t))` over `t ∈ T_A(pkh)` (`T_A` from
    `topic_assignment`, 9-a). At `B=1` `ε = id`, so this is `{ π(t) : t ∈ T_A }`;
    the `ε` expansion is added when `B>1` lands. Empty list if no slot is
    published there.
- **`RPC.ml`** — `dal/line_assignment/<slot_index>` GET service (reuses
  `shards_query` for `level`+`delegates`; output reuses the 9-a
  `{delegate; topics}` shape, where `topics` are now **physical line indices**),
  plus handler and client.

Notes:
- **Plugin, not protocol** — like 9-a's `assign_topics`. Step 10 (attestation
  accounting) may relocate `π` into `lib_protocol` if the on-chain attestation
  predicate needs the physical-line set; deferred until then.
- **Committee level** — `line_assignment` uses the same `~level` for both the
  slot lookup and `T_A`. Aligning `T_A` to the slot's *committee* level
  (`published_level + attestation_lag − 1`) is an attestation (step 10) concern,
  not needed for the 9-b/9-c plumbing.

## 4. Tests (`lib_plugin/test/test_topic_assignment.ml`)

Pure `topic_permutation` properties (HLP step-9 "different for each publication"):
- **bijection** — the image of `π` over `[0, nb_topics)` is exactly that set;
- **deterministic** — same commitment ⇒ same `π`;
- **differs per commitment** — two distinct commitments ⇒ different `π` (the
  per-publication unpredictability).

`line_assignment` is the trivial composition `π ∘ T_A`; its parts are covered by
the `π` tests above and the 9-a `assign_topics` tests. A chain-level RPC
integration test is deferred (same stance as 9-a).

## 5. Out of scope for 9-b

- node `Join`/`Leave` and message validation against `π` (step 9-c);
- the L1-beacon fix for producer grinding (kept as documented debt);
- relocating `π`/physical-line assignment into `lib_protocol` for the on-chain
  attestation predicate (step 10).
