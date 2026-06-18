# \[DRAFT\] HLP: Post-Quantum DAL (ZODA)

# Context

* **Related roadmap milestone:** future-proof Tezos cryptography against
  quantum adversaries; keep the DAL competitive as a high-throughput DA layer.
* **Related connected goal:** one of:
  * Post-quantum resistance for Tezos' core cryptographic primitives.
  * [Increase DAL bandwidth / scale data availability](https://app.asana.com/0/goal/1210324711181840) (ZODA is the scaling path beyond KZG).
* **Motivation:**
  * Today's DAL is KZG-based: trusted-setup SRS (~800 MB), BLS12-381 pairings —
    **not post-quantum**, and the SRS is an operational burden.
  * ZODA (the paper's tensor variation, as in `starkdal`) replaces this with a
    hash-based 2-D Reed–Solomon construction: no trusted setup, no pairings,
    plausibly PQ, and the sampled data *is* the correctness proof
    ("zero overhead").
  * This is a structural redesign (1-D shards → 2-D rows/columns), not a drop-in
    commitment swap — best done in a clean, standalone deployment.
* **Expected outcomes:**
  * A **standalone "PQ shownet"** on `proto_alpha` with the same end-to-end DAL
    functionality as today (publish → disseminate → attest → rollup page proof)
    but with the entire KZG/SRS/pairing stack removed.
  * A data model that keeps a whole row/column a first-class fetch unit, so
    **data-availability sampling (DAS)** is a natural follow-up, not a rewrite.
* **Execution:** **agent-only coding behind a strong verification harness** — no
  human-written code; the build, unit-test and tezt gates are kept green at every
  step. This is what lets the plan be sliced into many thin steps.

# High-Level Plan

Milestones are **vertical capability slices**: each cuts through crypto /
protocol / node together and ends in a demoable increment. Within a milestone the
work is broken further into **thin steps**, delivered demo-first — one capability
at a time. Early on the network is allowed to do very little (plenty of
`NotYetImplemented`, no compute optimisation, throwaway UX, placeholder
parameters); each step adds exactly one capability until parity with today's DAL
and beyond.

> **Small steps, strong harness.** The work is **agent-only coding behind a
> strong verification harness** — build, unit tests and the tezt gates kept green
> at every step. Each step is therefore a thin, independently verifiable slice
> that lands in a **short time span**. **De-risking:** the real `starkdal`
> backend is *built and unit-tested* in M1 — there is no fake/stub backend — and
> *exercised in the node's dissemination hot path* at M3.

> **Strategy — duplicate, don't replace (the M2 lesson).** ZODA modules land
> **beside** the KZG ones: a new `lib_crypto_zodal`, a new env `Dal_zodal` seam
> beside the untouched KZG `Dal`, a `Zodal_slot_repr` beside `Dal_slot_repr`, and
> a sibling `octez-zodal-node`. A first M2 spike that *rebound the env `Dal` onto
> ZODA in place* hit a wall: the commitment-type flip cascaded through the shared
> node plugin, slot-tracking, store, gossip and RPC, leaving no green tree beyond
> the publish path. Duplication keeps every step green-by-construction with small
> diffs and the KZG module as a reference oracle; the cost is a **mechanical,
> greppable cutover** (repoint the thin wiring `Dal_* → Zodal_*`) — which M2
> showed is broader than "thin wiring" (see M2).

> **Dependencies.** The steps form the DAG drawn at the end of this section. M1
> then M2 are a strict prefix; after M2 the **disseminate / attest / refute**
> branches are largely independent and can be interleaved in any order, with M6
> integrating once they land.

> **Item tags:** **[critical]** = important to get exactly right (consensus /
> crypto correctness); **[heavy]** = large blast radius (many components depend
> on it).

## Hard constraints (true from day 1)

1. **ZODA from the start.** The very first network already encodes slots with the
   ZODA tensor code (`encode` → `Z`, `row_root`, `col_root`, `u`, `u'`). No
   intermediate KZG/stub crypto.
2. **`(slot_index, topic_nb)` topics from the start.** The gossip topic taxonomy
   is fixed on day 1 and never re-keyed. `topic_nb` is kept **abstract** —
   initially instantiated as `Line {kind; index}` (`kind = Row | Col`) plus a
   per-slot `Proof_vecs` topic — so the design's later *bucketing* (`index` =
   bucket) needs no key change.

- [ ] **M1 — Foundation** — the type vocabulary + crypto seam (duplicate)
  - [ ] `zoda` crate (from `starkdal`) vendored under `src/rust_deps/` as an
        in-tree fork we own and patch — not a library dependency, and not the
        whole research repo — with an OCaml FFI binding **[critical]**
  - [ ] **Page-level** row-tree adaptation: whole-page leaves (one per aligned
        `cells_per_page` block), `row_root` = root over the per-row page-trees.
        Cell-level leaves were rejected — they inflate the commitment (the
        dominant, `O(n²)` cost of `encode`, infeasible at GB-class squares);
        pages are the protocol's opening unit anyway. **[critical]**
  - [ ] New `lib_crypto_zodal` (2-D ZODA) alongside the existing KZG
        `lib_crypto_dal`; both coexist **[heavy]**
  - [ ] proto_alpha env (V17) gains the ZODA `Dal` types as an **additive seam**
        — a new `Dal_zodal` module beside the untouched KZG `Dal`, with
        **concrete** `parameters` / `publication_commitment` records (the
        protocol cannot build the verifier from abstract ones) — KZG (≤ V16)
        untouched **[critical]**
  - [ ] The commitment split (durable `row_root` vs. transient publication
        bundle) is defined **here, once** — as a type **[heavy]**
  - [ ] Crypto floor: `encode`, `extract_line`, commitment types are real; the
        rest (`verify_line`, `reconstruct_from_lines`, `open_page`, …) may raise
        `NotYetImplemented` until its milestone

- [ ] **M2 — Publish** ▸ *demo: a two-root + digest slot header on L1, `(u,u')` broadcast*
  - [ ] `Zodal_slot_repr` leaf **beside** `Dal_slot_repr`: `Commitment = row_root`,
        `Publication_commitment = {row; col_root; proof_digest}`, `Header` with a
        **structural** `verify_commitment` (no on-chain encoding proof) **[critical]**
  - [ ] `Publish_commitment` op carries the publication bundle
  - [ ] **Mechanical cutover commit** (`Dal_* → Zodal_*`), kept separate and
        greppable. *Broader than "thin wiring" (M2 finding):* it cascades through
        `dal_slot_storage`, `storage`, `raw_context`, the `sc_rollup_*`
        proof/game modules and `alpha_context`; the KZG `Shard_with_proof`
        entrapment path must be **stubbed in `validate.ml`** (lifted in M4);
        duplicated error-kinds are renamed `zodal_*`; ZODA test-helper bundles
        are needed before the `proto_alpha` test exe builds. **[critical]**
  - [ ] Sibling `octez-zodal-node` — the thin publish/inject path only (encode +
        submit op + broadcast the slot's `(u,u')` on its `Proof_vecs` topic).
        `octez-dal-node` (KZG) left intact and compiling.

- [ ] **M3 — Disseminate** ▸ *demo: rows/columns propagate & self-validate*
  - [ ] **Lines on their topics** — node extracts every line (`extract_line`) and
        publishes it on `(slot_index, Line {kind, index})`; store persists lines.
        This wires the real `encode` into the node hot path (de-risk at volume).
        **[critical]**
  - [ ] **Verify received lines** — `verify_line`: Merkle path vs.
        `row_root`/`col_root` + proof-vec consistency + `H(u‖u') == proof_digest`
        (this is why `(u,u')` ships first, in M2). Subscription is **fixed /
        deterministic** here — an **explicit security debt** (a knowable
        subscription lets a coalition stack a topic and beat the `f^k` bound;
        closed in M4). **[heavy]**
  - [ ] **Amplification (line-level)** — branches off verify, *independent of the
        attest track*: an observer holding ≈ half a dimension's lines reconstructs
        the square and re-publishes under-propagated lines.

- [ ] **M4 — Attest** ▸ *demo: a slot reaches "available"*
  - [ ] **Protocol-driven subscription** — closes the M3 debt: re-point the
        committee machinery to the symmetric index set `S_pkh` that drives which
        line topics a delegate holds (`ceil(k · stake_fraction · nb_topics)`);
        new `nb_topics`, `k` constants; assignment unpredictable and fixed only
        after publication. **[critical]**
  - [ ] **Attestation → available** — two bits/slot (`row_bit`, `col_bit`) set
        independently; split per-dimension threshold
        (`attested_rows ≥ T_row·m AND attested_cols ≥ T_col·m'`); `History`
        skip-list accounting over rows/columns. **[critical]**
  - [ ] **Traps (node-side)** — an honest baker holding a trap line
        (`hash(pkh‖line) < traps_fraction·2^|hash|`) abstains from attesting.
  - [ ] **Denounce a trap-attester** — protocol denunciation reusing the
        `Dal_entrapment_evidence` path (lines for shards); lifts the M2
        `validate.ml` stub. Encoding correctness now rests on the quorum + this
        slashing path. **[critical]**

- [ ] **M5 — Refute** ▸ *demo: a page proof validates in refutation*
  - [ ] `open_page` / `verify_page` — contiguous data-row page, Merkle inclusion
        against `row_root` (the **page-level** tree built in M1) **[critical]**
  - [ ] `Dal_page_proof` + `History` proof wired through the refutation game; the
        protocol maps page bytes ↔ slot bytes itself (a ZODA page is packed
        field bytes, not raw slot bytes). Completes parity with today's DAL —
        protocol-side only, no networking. **[heavy]**

- [ ] **M6 — Launch** ▸ *demo: full publish → attest → refute on shownet*
  - [ ] Parameter decision: (square side, rate, cadence, thresholds) within the
        per-profile hardware envelopes (analysis task; can run from M1) **[critical]**
  - [ ] Env cutover: once every protocol consumer is on `Dal_zodal`, remove the
        legacy KZG `Dal` from `proto_alpha`'s env and rename `Dal_zodal` → `Dal`
        (mechanical; leaves `proto_alpha` KZG-free) **[critical]**
  - [ ] PQ shownet network config (`proto_alpha`, no migration)
  - [ ] Perf validated on the real backend at the chosen parameters
  - [ ] DAL test suite rewritten (crypto unit, protocol unit, tezt)

- [ ] **MR — Repair / cell-exchange** ▸ *demo: a missing line is repaired from the orthogonal dimension and rebroadcast*
  - [ ] **Page-level column** trees (symmetric to M1's row-tree work) **[critical]**
  - [ ] Req/resp **transport arm** on the DAL transport (`Gossip | Dal_pull` wrapper) + a **bespoke fetch engine** (D3 decided; ~340-sloc prototype, no `lib_requester` dep) **[heavy]**
  - [ ] Per-line repair logic (fetch `n` cells → decode → verify → rebroadcast, random-delayed) + rate-limiting
  - *Additional workstream off the main critical path — the heaviest, latest piece (a net-new pull transport); shape decided (detail review pending). Needs M1 + M3.*

- [ ] **Stretch — sampling-readiness validation**
  - [ ] Confirm a light sampler can fetch/verify random lines over the same
        commitment & message format (no schema bump) — DAS is iteration 2

The critical path is **M1 → M2 → M3 → M6**; the attest and refute branches hang
off M2/M3 and the parameter decision overlaps from M1. **MR (repair)** is an
additional workstream off this path — schedulable once M1 + M3 are in place; see
the implementation plan Phase 10 for the per-item breakdown.

## Dependency graph

```
M1 Foundation  (vendor + FFI + page-level row-tree + lib_crypto_zodal
   │            + additive Dal_zodal seam + commitment split)
   │
   └─► M2 Publish  (Zodal_slot_repr leaf + Publish_commitment
          │         + mechanical cutover + octez-zodal-node inject)
          │
          ├─► M3.lines (lines on topics + store)
          │      └─► M3.verify (verify_line; fixed subscription = debt)
          │             │
          │             ├─► M3.amplify (line-level reconstruct + rebroadcast)  [independent]
          │             │
          │             └─► M4.subscribe (protocol-driven; closes the debt)
          │                    └─► M4.attest (2 bits/slot; split threshold;
          │                           │        History over rows/cols)
          │                           └─► M4.trap-node (abstain)
          │                                  └─► M4.denounce (slash; lifts validate.ml stub)
          │
          └─► M5 Refute (open_page/verify_page over the M1 page-level tree;
                 │        Dal_page_proof + History)  [parity track]
                 │
                 └─► MR Repair (page-level column trees + Dal_pull transport
                                + per-line repair)  [off critical path]

M6 Launch integrates: params (from M1) + env cutover (Dal_zodal → Dal)
                      + shownet config + perf + test rewrite.
```

# Risks

## Technical challenges and potential workarounds

`starkdal` not directly usable as a dependency
* The field types live in `starkdal`'s in-repo leanVM `backend` crate, not on
  crates.io — so vendor the small closure (`zoda` + leanVM `koala-bear` +
  `field` + `utils`) as path crates; `concrete-ntt` + `blake3` stay crates.io
  deps. A pure-Plonky3 fallback (`p3-koala-bear`, `p3-dft`, `p3-merkle-tree`) is
  *not* a drop-in: stock Plonky3 has **no degree-5 extension** for KoalaBear
  (only degree-4/8), and `starkdal`'s `|E| = p⁵` quintic is a leanVM-bespoke
  type — a Plonky3 path would still have to vendor/port that extension, at the
  cost of a larger dependency and more glue.

`starkdal`'s flat per-line Merkle tree can't open a sub-row *page* (rollups)
* Additive **page-level** row-tree (per-row page-trees under the same `row_root`);
  keep it isolated to ease rebasing on upstream. Cell-level leaves were rejected:
  they make the commitment the dominant `O(n²)` cost of `encode` (infeasible at
  GB-class squares) and buy nothing, since the page is the protocol's opening
  unit (`cells_per_page` is fixed at commit time).

The duplicate cutover is broader than "thin wiring" (M2 finding)
* Because `Dal_slot_repr` stays KZG, every module threading the durable
  `Header`/`Commitment`/`Page`/`History` type must be repointed to
  `Zodal_slot_repr` (`dal_slot_storage`, `storage`, `raw_context`, the
  `sc_rollup_*` modules, `alpha_context`); the shard-based entrapment path is
  stubbed in `validate.ml` until M4; duplicated error-kinds are renamed. Mitigate
  with one mechanical, greppable cutover commit, then confirm the KZG leaf is
  unreferenced by the active path.

Per-line repair needs a pull protocol the DAL node lacks (shape decided)
* Availability needs **targeted peer-pull** to repair missing lines (design §6),
  which the gossipsub-push-only DAL node lacks. The pull-protocol spike decided
  the shape — a req/resp **transport arm** (`Gossip | Dal_pull` wrapper) + a
  **bespoke fetch engine** (cell keys; subscription-table custodian discovery) —
  now milestone **MR** below. It's a net-new networking subsystem and remains an
  **additional workstream not in the ≈10-week critical-path estimate** (full
  per-item sizing pending).

`starkdal` enters the consensus verification path (env `Dal.verify_page`)
* Same kind of dependency as `blst` today; feature-gate the verify-only build,
  audit and version-pin it. No new hash primitive is added to the environment.

Encoding correctness shifts from publish-time to attestation-time
* The quorum + slashing path carries more weight than today — re-audit the
  attestation/denunciation flow.

Big squares hurt operator/observer RAM (reconstruct-RAM ∝ data size)
* Parameter choice is a constrained optimisation, not a single trade; cap slot
  size to the hardware envelope. Lower the rate or raise thresholds for margin.

# Dissemination Plan

* **Audience:** crypto-curious community + Tezos infra/research teams.
* **Intent message:** "Tezos has a working **post-quantum** data-availability
  layer — no trusted setup, no pairings — demonstrated end-to-end on a dedicated
  shownet, and designed so data-availability sampling is the next step."

# Adoption

* Standalone shownet — no migration for existing users; opt-in participation.
* New hardware/bandwidth envelope to be advertised for operators/observers.
