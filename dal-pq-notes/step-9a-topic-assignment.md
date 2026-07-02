# Step 9-a — Per-cycle line-topic assignment (`topic_assignment`)

> Capability: **"The protocol assigns each delegate its per-cycle line-topic
> set."** Protocol-only commit. No node changes, no permutation `π`, no
> subscribe/unsubscribe — those are 9-b and 9-c.

## 1. Where 9-a sits

Step 9 is split into three independently shippable pieces:

| sub-step | concern | timescale | side | RPC |
|---|---|---|---|---|
| **9-a** | **topic assignment** — which virtual line-topics a delegate holds | **per cycle** (stake) | **protocol** | `topic_assignment` |
| 9-b | line assignment — which *physical* line flows through each topic; validation index check | per level (`π = H(commitment)`) | protocol | `line_assignment` |
| 9-c | (un)subscribe — `Join`/`Leave` the assigned topics | per cycle / level | node | — |

Subscription (9-c) depends only on 9-a, not on 9-b: a peer subscribes to its
stable virtual topic set `T_A`; `π` (9-b) only decides which physical line
flows through each topic and gates message validation — it never changes what
is joined/left. So 9-a → 9-c is a complete subscription story on its own;
9-b is orthogonal (routing + validation), and carries the
producer-grinding randomness debt (`π = H(commitment)` is grindable — see
[design.md](design.md) §4 "Topic stability & assignment unpredictability").
**`T_A` does not need to be unpredictable** — sampling-soundness unpredictability
lives entirely in `π` (design.md:632-634), so `T_A` is allowed to be public and
stable. That is what makes a seed-free, maximally-stable assignment legitimate.

### Build dependency

9-a sits directly on **step 6** (a published commitment exists) — it does **not**
need step 7 or step 8. Step 8 (`verify_line`) is node-side and orthogonal to
which topics a delegate holds. 9-a touches only
`src/proto_alpha/{lib_protocol,lib_plugin,lib_parameters}` and is invisible to
the ZODA node (which does not consume `get_committees`/the committee RPC at all).

## 2. The chosen scheme — independent top-`ceil` ranking

Each delegate picks its **own** topic set independently of every other delegate:

```
stake_fraction_d = stake_weight_d / total_stake_weight       (per cycle)
s_d              = min(nb_topics, ceil(k · stake_fraction_d · nb_topics))   (≥ 1)
T_A(d)           = the s_d indices j ∈ {0 .. nb_topics-1} with the
                   smallest H(pkh_d ‖ j)
```

`H` is `Blake2B` (available in the protocol env; see `dal_slot_repr.ml:408`).
The ranking value is the digest of `pkh_d`'s bytes concatenated with the
big-endian index `j`; "smallest digest" is a fixed total order.

Why this scheme (the floor is the deciding factor):

- **Floor ✓** — `ceil(positive) ≥ 1`, so even the minimum-stake baker
  (~6000 against ~700M total ⇒ `stake_fraction ≈ 8.6e-6`) is assigned **exactly
  one** topic. Competition-based schemes (rendezvous, §6) cannot guarantee this:
  a baker too small to win a top-`k` slot anywhere gets zero.
- **Exact size** — `|T_A(d)| == ceil(k · stake_fraction_d · nb_topics)` by
  construction (the HLP step-9 property formula holds exactly).
- **Maximal stability** — `T_A(d)` is a function of `(pkh_d, s_d)` only. Another
  delegate's stake change **never** churns you (sets are independent — no shared
  competition). Your own set changes only when `s_d` ticks, and then by exactly
  one index (top-`s_d` of a fixed ranking is monotone: grow → add one, shrink →
  drop one). This is *stronger* than rendezvous, which churns at every margin a
  neighbour crosses.
- **Stateless / seed-free** — same `(pkh, s_d)` ⇒ same set, recomputed each
  cycle, no protocol state, no seed.

Caveats, documented as known approximations:

- **Coverage is `≥ k`, inflated by the per-delegate ceiling.** Per-index mean
  coverage `= (Σ_d s_d) / nb_topics`. Since `Σ_d stake_fraction_d = 1` and each
  `s_d` is a *ceiling*, `Σ_d s_d ≥ k·nb_topics`, so **mean coverage is always
  `≥ k`** (good for soundness — more checkers, never fewer). The ceiling inflates
  it above `k` by `< v/nb_topics` (`v` = number of delegates): negligible when
  `v ≪ nb_topics`, but substantial when many small delegates each round their
  tiny share up to `1` (e.g. `v=200, nb_topics=64, k=4` ⇒ each `s_d=ceil(1.28)=2`,
  mean coverage `= 6.25`). This is **over-coverage, not under-coverage** — safe.
  The residual concern is *variance*, not the mean: per-index coverage is a
  distribution (concentrated, not exactly its mean), so at large `m` the
  *least-covered* index can dip toward `k`, and the `f^k` bound keys on the worst
  index. **Immaterial at shownet params** (small `m`, few delegates — a mechanism
  demo, not a mainnet soundness margin); the upgrade path if/when exact per-index
  `k` is needed is rendezvous + floor patch (§6). *(Found while writing the
  coverage unit test — the original "mean ≈ k" was only the `v ≪ m` regime.)*
- **`s_d` tracks the *fraction*.** The denominator `total_stake_weight` drifts
  each cycle, so `s_d` can tick ±1 even with your absolute stake fixed — at most
  one index moved, and never triggered by *who else* changed. Sizing by fraction
  is correct: it keeps the coverage budget `Σ s_d ≈ k·nb_topics`. Document the
  ±1.
- **Bandwidth is stake-proportional only below `1/k`.** The `min(nb_topics, …)`
  in `s_d` saturates exactly when `k · stake_fraction_d ≥ 1`, i.e.
  `stake_fraction_d ≥ 1/k` (`= 12.5%` at `k=8`): such a delegate is assigned
  **every** topic and holds the whole slot. So `|T_A(d)| ∝ stake_fraction_d`
  holds in the regime `stake_fraction_d < 1/k`; above it the size caps at the
  full slot — which is the delegate's *capped* proportional share, since
  `k · s ≥ 1` would ask for `≥ 100%` of the lines and you cannot hold more than
  all of them. Two consequences: **(i)** proportionality needs a committee of
  many sub-`1/k` delegates (`committee_size ≫ k`); a committee with `≤ k`
  delegates (or a whale `≥ 1/k`) has everyone at the cap — e.g. 3 equal-stake
  delegates at `k=8` each hold *all* topics. **(ii)** The cap threshold depends
  only on `k` and the stake distribution, **not** on `nb_topics` /
  `lines_per_topic` (the inequality is in stake fractions), so finer granularity
  does not raise it. The only lever is `k`: lowering it raises the proportional
  ceiling (`1/k`) but shrinks the coverage margin (`~e^{-k}` uncovered), which
  then needs per-line repair (HLP steps 13/18) to stay sound. `k = dal_topic_coverage`
  is already a protocol parameter, so a shownet can tune it without code changes.

### Empirical — Mainnet simulation (cycles 1269–1273)

Ran the real `assign_topics` on the actual Mainnet `selected_stake_distribution`
for five consecutive cycles (≈219 active bakers, ≈435M ꜩ, stake spread from a
~9.8%-of-total whale down to ~6.5k ꜩ ≈ 1.5e-5, i.e. ~6500× — the
`sim_topic/` exe; data fetched via the `…/cycle/<n>/selected_stake_distribution`
RPC). Sweeping `(nb_topics, k)` (per-index coverage in `[]`):

| nb_topics | k | floored (=1) | count min/median/max | coverage mean / min / #zero |
|---|---|---|---|---|
| 32     | 4 | **86%** | 1 / 1 / 13     | 9.91 / 5 / 0   |
| 256    | 4 | 67%     | 1 / 1 / 101    | 4.61 / 0 / 1   |
| 1024   | 4 | 48%     | 1 / 2 / 402    | 4.13 / 0 / 12  |
| 8192   | 4 | 15%     | 1 / 10 / 3216  | 4.01 / 0 / **100** |
| 32768  | 4 | 0%      | 2 / 37 / 12862 | 4.00 / 0 / **381** |
| 8192   | 8 | 2%      | 1 / 19 / 6431  | 8.01 / **1** / 0 |

Three findings:

1. **The shownet placeholder `nb_topics=32` is far too small for a Mainnet-scale
   committee.** With `v=219 ≫ k·nb_topics=128` the floor dominates: 86% of bakers
   get exactly one topic, stake-proportionality is destroyed, and coverage
   inflates to ~10 (vs `k=4`). Proportionality only emerges as `nb_topics` grows
   (at 32768: 0% floored, counts span `2..12862`, tracking the ~6500× stake
   spread). **This is the concrete argument for the `nb_topics`-from-`m` TODO** —
   a small constant silently degenerates into "everyone gets one line".

2. **At `k=4` and realistic `nb_topics`, some topics are covered by *nobody*
   (coverage 0)** — 100 uncovered topics at `nb_topics=8192`, 381 at 32768.
   **`k=8` closes them** (min coverage 1, zero uncovered at `nb_topics=8192`).

   ⚠️ **This column conflates two independent things, and only one is a real
   constraint on `k` — the deciding one is scheme-dependent:**

   - **(a) Coverage holes (`#zero`, the `k ≳ ln(nb_topics)` rule) are an artifact
     of the stateless independent-`ceil` ranking, not of `k`.** Because each
     delegate draws its topics independently, per-index coverage is a *random*
     `≈ Poisson(k)`, so the uncovered fraction is `≈ e^{-k}` and `k` must exceed
     `≈ ln(nb_topics)` (coupon-collector) merely to plug the holes. Any
     **exact-`k`** assignment removes this entirely: rendezvous + floor (§6-C3),
     or the **stateful min-churn rebalance (Option B, §6-B)**, gives *exactly* `k`
     distinct owners on *every* topic by construction, so `#zero = 0` for **any**
     `k` and the `ln(nb_topics)` dependence disappears. Under such a scheme this
     whole column says nothing about `k`.
   - **(b) The `f^k` soundness margin is the scheme-independent constraint.** A
     corrupted line is "safe" for a producer only if *all* `k` of its checkers
     collude, prob `≈ f^k` (design.md §4). This is the *actual* lower bound on `k`
     (`f=⅓ ⇒ f^4 ≈ 1.2%`, `f^8 ≈ 1.5e-4`), and it holds regardless of the
     assignment scheme — it is **not** what this table measures.

   So "`k` must exceed `ln(nb_topics)`" is a **stateless-only** requirement, not a
   law of the mechanism. Under exact-`k` (Option B / C3), `k` is chosen purely
   from the `f^k` target and a **smaller `k` (e.g. 4) may suffice** at the same
   soundness — one of the concrete motivations for Option B over the stateless
   scheme.

3. **Stability holds on real stake drift.** Quiet cycle transitions
   (1269→1270, 1271→1272) move ~0 topics total across all bakers, even at
   `nb_topics=32768` (avg ≤0.4 topics/baker). The only sizeable churn is
   1272→1273, where 2 bakers leave and total stake drops ~1%, ticking every
   baker's fraction — concentrated in the large bakers (avg 13 topics/baker at
   32768, but that is ~1% of their ~thousands-sized sets). This is exactly the
   designed behaviour: churn ∝ stake-fraction change, never reshuffling.

## 3. Files & changes

> **Update — the assignment now lives in the protocol.** The first cut put the
> computation in `lib_plugin` (mirroring the KZG `shards` precedent); it was then
> moved into `lib_protocol`, because ZODA's per-dimension attestation accounting
> (step 10) needs the per-attester line assignment *in consensus*. Current shape:
> - **`Dal_committee_repr`** (pure): `assign_topics`, `topic_permutation` (9-b),
>   `topics_count`.
> - **`Dal_committee_storage`** (context): `number_of_topics`, `topic_assignment`,
>   `line_assignment` (9-b) — reads the cycle stake (`Delegate_sampler`), the
>   published commitments (`Dal_slot_storage`), and the cryptobox geometry
>   (`Raw_context.Dal.make_zodal` + env `Dal_zodal.number_of_rows`).
> - Re-exported via **`Alpha_context.Dal.Committee`**; the plugin RPC handlers are
>   thin wrappers calling it.
> - **`nb_topics` is no longer a constant.** It is derived:
>   `number_of_topics = number_of_rows / lines_per_topic`, where `number_of_rows`
>   (= m) comes from the cryptobox (env `Dal_zodal.number_of_rows`, newly exposed)
>   and **`lines_per_topic`** (= the bucket size B, default 1) is the constant.
>   So `number_of_topics = m` at B=1 (≈ 1024 for the default mainnet geometry).
>
> The original plugin-side §§3.1–3.3 below are kept for the design rationale; read
> "the `nb_topics` constant" as "the `lines_per_topic` constant + derived
> `number_of_topics`", and "`Dal_services`" as "`Dal_committee_repr/_storage`".

### 3.1 Constants — `src/proto_alpha/lib_protocol/constants_parametric_repr.ml`

Add two fields to the `dal` record (`type dal = {...}`, L48):

```ocaml
type dal = {
  ...
  number_of_slots : int;
  ...
  nb_topics : int;            (* m — line indices per dimension *)
  dal_topic_coverage : int;   (* k — coverage / redundancy factor *)
  ...
}
```

- Update the `conv`/`obj`/tuple in `dal_encoding` (the encode/decode tuples around
  L88-119) to carry both fields.
- **TODO (documented inline):** `nb_topics` is an explicit constant for the
  shownet; it should eventually be *derived* from `cryptobox_parameters` (`m` is a
  function of slot geometry) so the assignment math cannot silently disagree with
  the actual line count.

Ripple (all protocol-side, still "purely protocol"):

- `src/proto_alpha/lib_parameters/default_parameters.ml` — the shared
  `default_dal` record (also used by `constants_mainnet`/`sandbox`/`test`).
  Set to **`nb_topics = 8192`, `dal_topic_coverage = 8`** — chosen from the
  Mainnet simulation above so that on a Mainnet-scale committee the assignment
  is stake-proportional *and* every topic is covered (`#zero = 0`); `k = 8`
  clears the `k ≳ ln(nb_topics)` no-holes threshold at `8192` (`ln 8192 ≈ 9`),
  whereas `32768` would need `k ≳ 11`. (Migration defaults in `raw_context.ml`
  / `dal_storage.ml` set to the same.)
- any `Constants.Parametric` accessor surface if one is added for the two fields
  (mirror `dal_number_of_shards`).

### 3.2 Computation — `src/proto_alpha/lib_plugin/dal_services.ml`

Add `topic_assignment` beside `shards` (L33). **Leave `shards` untouched** — it
is still the day-1 committee stub consumed by the KZG `lib_dal_node`,
`get_committees`, `test_dal_entrapment`, `dal_helpers`; removing it forces
shell/node edits and is deferred to 9-c.

```ocaml
(* pure, unit-testable core *)
val assign_topics :
  nb_topics:int ->
  k:int ->
  total_stake_weight:int64 ->
  (Signature.Public_key_hash.t * int64) list ->          (* (pkh, stake_weight) *)
  (Signature.Public_key_hash.t * int list) list          (* (pkh, sorted topic indices) *)

(* RPC orchestration: reads the cycle's stake snapshot *)
val topic_assignment :
  Raw_context.t ->
  level:Level.t ->
  (Raw_context.t * (Signature.Public_key_hash.t * int list) list) tzresult Lwt.t
```

`topic_assignment` obtains the per-cycle stake snapshot via
`Delegate_sampler.stake_info ctxt level` (mli L78), which returns
`Raw_context.stake_info = { total_stake_weight : int64;
delegates : { consensus_pk; stake_weight : int64 } list }`
(`raw_context.mli:312-316`) — the cycle-granular distribution, stable across the
cycle's levels. Map each `delegate_stake_info` to `(consensus_pk.delegate,
stake_weight)` and feed `assign_topics`. `nb_topics`/`k` come from
`Constants.Parametric`. Factoring `assign_topics` out as a pure function keeps
the formula/stability/floor properties unit-testable without an RPC round-trip.

### 3.3 RPC — `src/proto_alpha/lib_plugin/RPC.ml` (`module Dal`, ~L3422)

Mirror the `shards` block (L3457-3480, registration L3561, client L3558):

```ocaml
type topic_assignment = {
  delegate : Signature.Public_key_hash.t;
  topics   : int list;                       (* virtual line-topic indices *)
}

let topic_assignment_encoding =
  conv (fun {delegate; topics} -> (delegate, topics))
       (fun (delegate, topics) -> {delegate; topics})
       (obj2 (req "delegate" Signature.Public_key_hash.encoding)
             (req "topics" (list int16)))

let topic_assignment =                         (* RPC_path: dal/topic_assignment *)
  RPC_service.get_service
    ~description:"Per-cycle virtual line-topic assignment for the given level \
                  (default current) and delegates (default all)"
    ~query:shards_query                        (* {level; delegates} — reuse *)
    ~output:(Data_encoding.list topic_assignment_encoding)
    RPC_path.(path / "topic_assignment")
```

- `register_topic_assignment ()` — same shape as `register_shards`
  (L3561): resolve `level` from `q.level`/`Level.current`, call
  `Dal_services.topic_assignment`, filter by `q.delegates`. Add it to the
  registration list (next to `register_shards ()` ~L3664).
- `dal_topic_assignment ctxt block ?level ?(delegates=[]) ()` client
  (mirror `dal_shards`, L3558).
- `shards_query` (L3449, `{level; delegates}`) is reused verbatim.

## 4. Test layout / harness (HLP "Step 9 — property")

Two layers:

- **Unit (pure `assign_topics`)** — fastest, asserts the algebra directly:
  - exact size: `|T_A(d)| == ceil(k · stake_fraction_d · nb_topics)` for every `d`;
  - **floor:** the minimum-stake delegate gets `≥ 1` topic;
  - stability: perturb one delegate's `stake_weight` → every *other* delegate's
    set is bit-identical, and the perturbed delegate's set changes by `≤ 1` index
    when only `s_d` ticks;
  - coverage: `mean_j cov(j) ≈ k`; assert concentration (and explicitly *not*
    exact-`k`) — a regression guard, not a hard bound;
  - determinism: same input ⇒ same output (sorted indices).
  - **planted fault:** drop the `k` factor (or the `ceil`) → the size/floor
    assertions must go red.
- **Integration (RPC)** — a proto integration test (alongside
  `test/integration/consensus/test_dal_entrapment.ml`, using `dal_helpers.ml`)
  calls the `topic_assignment` RPC over a bootstrapped chain and re-checks size +
  floor + determinism end-to-end through the encoding.

## 5. Explicitly out of scope for 9-a

- `π` / `H(commitment)` / per-level rotation (9-b);
- the `line_assignment` RPC (9-b);
- the producer-grinding randomness debt note (lands with 9-b, where `π` appears);
- any node `Join`/`Leave` (9-c);
- removing the `shards` RPC / reshaping `get_committees` (9-c, when the node stops
  consuming the shard-shaped committee).

---

## 6. Alternatives considered

The chosen scheme (§2) trades *exact per-index coverage* for *exact size + floor
+ maximal stability*. The alternatives below were evaluated and rejected **for
9-a / shownet scale**, but several remain live upgrade paths.

### A — Stateless recompute each cycle (sampler / partition)

- **A1, sampler-based** (reuse `Delegate_sampler`/`baking_rights_owner` like
  today's `shards`): for each `(index, replica)` draw a stake-weighted owner.
  Gives only *expected* size and coverage; `|T_A|` is a random variable, so the
  exact-size/floor property fails. A new cycle seed reshuffles everything →
  heavy churn. ❌ floor, ❌ stability.
- **A2, contiguous partition**: lay `{0..nb_topics-1}` on a ring, give each
  delegate a stake-proportional arc, repeat `k` times with rotated offsets for
  coverage `k`. Near-exact sizes and exact coverage, but one delegate's stake
  change shifts every delegate downstream on the ring → mass GRAFT/PRUNE. ❌
  stability (defeats the whole reason `T_A` is per-cycle).

### B — Stateful incremental rebalance

Store the previous cycle's assignment as **protocol state**; on a stake change,
move the *minimum* set of index→delegate bindings to restore proportionality
(min-cost rebalancing with a deterministic, consensus-agreed rule).

- ✓ exact on every axis (size, floor, coverage) **and** provably minimal churn.
- ✗ it is now consensus state: every node must agree on the stored assignment and
  the rebalancing algorithm, plus initialization/migration. Heavyweight for a
  subscription hint, and it pulls 9-a out of "thin protocol commit".
- **When relevant:** if a *future* requirement demands simultaneously exact
  size, exact per-index coverage `k`, and provably-minimal churn — i.e. the
  approximations of §2 and §6-C both become unacceptable. Not the shownet.

### C — Stateless stability-by-construction hashing

Re-run from scratch each cycle, but use an assignment whose output is a
continuous function of the inputs (small input change ⇒ small output change).
The chosen scheme (§2, independent top-`ceil` ranking) is the *floor-preserving*
member of this family. The other variants:

- **C1 — Rendezvous / HRW.** For each index `j`, every delegate scores
  `u^(1/stake_d)` with `u = H(pkh_d ‖ j) ∈ (0,1)`; the `k` highest-scoring own
  `j`. **Exactly `k` owners per index** (best coverage / soundness), size ∝ stake
  in expectation, smooth load, stable at the margins. ✗ **no floor** — a baker
  too small to win any top-`k` slot gets zero topics. This is exactly why it was
  rejected for 9-a. `O(nb_topics · v)` per cycle (cache per cycle if `m` ~32K).
- **C2 — Consistent hashing.** `∝ stake` virtual nodes per delegate on a ring;
  index `j` → next `k` distinct delegates clockwise from `H(j)`. Same exact-`k`
  coverage and stability as C1, **cheaper compute** (`O(m log·)`), slightly
  lumpier load. Same ✗ no floor.
- **C3 — Rendezvous + additive floor patch.** Start from C1 (every index exactly
  `k`), then for each delegate with `|T_A| < ceil(...)` (in particular `= 0`),
  add its best-ranked not-yet-owned indices up to the target. Crucially it only
  ever **adds** owners, so per-index coverage stays `≥ k` (soundness floor
  preserved) *and* the small-baker size floor holds. The floor patch is itself
  stable (a tiny baker's forced index = `argmax_j score(d,j)`, a function of its
  own hash). ✓ floor, ✓ coverage `≥ k`, ✓ stateless/stable. Cost: sizes are
  `≥ ceil` rather than `== ceil` (slight over-service), and more machinery than
  the shownet needs.
  - **When relevant:** the recommended **upgrade from §2** once large-`m`
    soundness margins make §2's coverage dip unacceptable. It buys exact-`k`
    coverage back while keeping the floor, without Family-B state.

#### Implementing C3 — difficulty & comparison harness

How much harder than §2 (for a separate spike, possibly another agent):

- **Cost/shape:** same `O(v·m)` order, inverted — per *index*, score every
  delegate and take the top-`k` (heap/partial-sort), vs §2's per-*delegate*
  top-ceil.
- **The hard part — deterministic weighted scoring (the real risk).** The
  committee assignment must be **bit-identical across every node** (a `Line` is
  valid on topic `t` iff its index is in the committed assignment). Rendezvous's
  weighted score `u^(1/stake)` / `-ln(u)/stake` is floating-point/transcendental,
  so a naive implementation is a cross-platform determinism hazard. It must be
  done with an **integer-exact** comparison — e.g. compare
  `stake_b · ln(u_a)` vs `stake_a · ln(u_b)` in fixed-point with a *proven*
  precision bound, or another integer-only weighted-rendezvous formulation. This
  is the main engineering burden; §2's plain `blake2b` integer compare has no
  such issue.
- **The floor patch** is straightforward bookkeeping: after rendezvous, any
  delegate below its `ceil` target (esp. the 0-topic small bakers) gets its
  best-ranked not-yet-owned indices added; only ever *adds* owners, so coverage
  stays `≥ k`.
- **Tradeoff to measure:** C3 buys exact-`k` per index (no holes, no
  `k ≳ ln(nb_topics)` requirement ⇒ a *smaller* `k` may suffice ⇒ less
  bandwidth), at the cost of more cross-cycle churn (rendezvous reshuffles at
  every margin a neighbour crosses, unlike §2's near-zero quiet-cycle churn) and
  the determinism complexity above.
- **Comparison harness:** expose the variant as `assign_topics` with the **same
  signature** (`~nb_topics ~k ~total_stake_weight delegates → (pkh * int list)
  list`). Then the committed Mainnet fixture + the sweep/metrics in
  `test_topic_assignment_mainnet.ml` drop in unchanged — apples-to-apples on
  `cov_min`/`#zero`, count distribution, and especially **churn**. Headline
  question: does C3's exact-`k` let us run a smaller `k` (e.g. `4`) at the same
  soundness, beating §2's required `k=8` on total bandwidth — and what does it
  cost in stability?

### Summary

| scheme | exact size | floor | coverage | stability | state |
|---|---|---|---|---|---|
| A1 sampler | ✗ (expected) | ✗ | expected `k` | ✗ | none |
| A2 partition | ≈ | ✗ | exact `k` | ✗ | none |
| **§2 top-`ceil` (chosen)** | **✓** | **✓** | **≈`k` (concentrated)** | **✓✓** | none |
| C1 rendezvous | ✗ (expected) | ✗ | exact `k` | ✓ | none |
| C2 consistent hash | ✗ (expected) | ✗ | exact `k` | ✓ | none |
| C3 rendezvous + floor | `≥ ceil` | ✓ | `≥ k` | ✓ | none |
| B stateful | ✓ | ✓ | exact `k` | ✓✓ (minimal) | **protocol state** |

§2 is chosen for 9-a because the **floor for small bakers is a hard
requirement** and shownet scale makes the coverage approximation immaterial.
C3 is the documented upgrade path if exact coverage later becomes load-bearing;
B is the fallback only if exact-everything-plus-minimal-churn is ever required.
