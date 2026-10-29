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

The plan is a **flat sequence of thin steps**, delivered demo-first — one
capability at a time, each cutting through crypto / protocol / node together and
ending in a demoable increment. **Each step is named by the user-facing
capability it unlocks** (the quoted sentence), with the implementation detail
listed underneath — so the plan reads as a story of "what the network can now
do", not "what functions change". Early
on the network is allowed to do very little (plenty of
`NotYetImplemented`, no compute optimisation, throwaway UX, placeholder
parameters); each step adds exactly one capability until parity with today's DAL
and beyond.

> **Small steps, strong harness.** The work is **agent-only coding behind a
> strong verification harness** — build, unit tests and the tezt gates kept green
> at every step. Each step is therefore a thin, independently verifiable slice
> that lands in a **short time span**. **De-risking:** the real `starkdal`
> backend is *built and unit-tested* in steps 1–3 — there is no fake/stub
> backend — and *exercised in the node's dissemination hot path* at step 7.

> **Strategy — duplicate, don't replace (the publish-step lesson).** ZODA modules
> land **beside** the KZG ones: a new `lib_crypto_zodal`, a new env `Dal_zodal`
> seam beside the untouched KZG `Dal`, a `Zodal_slot_repr` beside `Dal_slot_repr`,
> and a sibling `octez-zodal-node`. A first spike that *rebound the env `Dal` onto
> ZODA in place* hit a wall: the commitment-type flip cascaded through the shared
> node plugin, slot-tracking, store, gossip and RPC, leaving no green tree beyond
> the publish path. Duplication keeps every step green-by-construction with small
> diffs; the cost is a **mechanical,
> greppable cutover** (repoint the thin wiring `Dal_* → Zodal_*`) — which step 5
> showed is broader than "thin wiring" (see step 5).
>
> **This applies to the node's *operational model*, not just types.** The
> `octez-zodal-node` is a **faithful sibling of `src/lib_dal_node`** — profiles
> (`Controller_profiles`, Bootstrap default), arrival-driven verdicts, window
> sizing (`attestation_lag + slack`) — and the same holds for the remaining
> hardening steps: traps/denunciation reuse the KZG `Dal_entrapment_evidence`
> path (steps 11–12), amplification the KZG observer/reconstruction path
> (step 13), page proofs the KZG `Dal_page_proof`/refutation path (steps 14–15).
> Before building a capability, locate the KZG equivalent and either mirror it or
> **name the divergence**. Re-inventing a mechanism the KZG side already has, in a
> subtly different way, is what cost ~20 commits on the profile / subscription /
> window-sizing path (the node had been treated as greenfield rather than a
> sibling — "diverges from the KZG node" was the smell every time).

> **Demo net — breaking changes are free.** The target is a standalone shownet
> (`proto_alpha`): **no migration and no backwards-compatibility** with today's
> DAL. So checks and code paths that no longer apply to ZODA are **dropped, not
> ported**, and early steps stay deliberately permissive — each later step
> tightens only what it actually needs.

> **Day 1: every DAL-touching protocol surface is stubbed.** From the first
> network, the protocol logic that concerns the DAL is `NotYetImplemented` (or
> permissive), and each later step replaces one stub with a real, non-trivial
> implementation:
> - publish-commitment validation → step 4 (structural / permissive)
> - committee / subscription computation → step 9
> - attestation validation → step 10
> - denunciations (entrapment) → step 12
> - rollup refutation game → step 15
>
> So "stubbed" is the day-1 baseline, not a special case of any one step.

> **Dependencies.** The steps form the DAG drawn at the end of this section.
> Steps 1–8 are a strict prefix; after step 8 the **disseminate / attest /
> refute** branches are largely independent and can be interleaved in any order.


## Hard constraints (true from day 1)

1. **ZODA from the start.** The very first network already encodes slots with the
   ZODA tensor code (`encode` → `Z`, `row_root`, `col_root`, `u`, `u'`). No
   intermediate KZG/stub crypto.
2. **`(slot_index, topic_nb)` topics from the start.** The gossip topic taxonomy
   is fixed on day 1 and never re-keyed. `topic_nb` is kept **abstract** —
   initially instantiated as `Line {kind; index}` (`kind = Row | Col`) plus a
   per-slot `Proof_vecs` topic — so the design's later *bucketing* (`index` =
   bucket) needs no key change.

## Incremental implementation plan

*Two halves: steps **1–10** stand up the happy-path DAL (publish, then honest
bakers attest what they see); steps **11–15** harden it against dishonesty — one
defence per adversary.*

- [ ] **Step 1 — "One can encode a slot into a ZODA square and read back its two roots."**
  - `zoda` crate (from `starkdal`) vendored under `src/rust_deps/` as an
    in-tree fork we own and patch — not a library dependency, and not the
    whole research repo — with an OCaml FFI binding;
  - New `lib_crypto_zodal` (2-D ZODA) alongside the existing KZG
    `lib_crypto_dal`; both coexist;
  - Crypto floor: `encode`, `extract_line`, commitment types are real; the
    rest (`verify_line`, `reconstruct_from_lines`, `open_page`, …) may raise
    `NotYetImplemented` until the step that needs it.

- [ ] **Step 2 — "The commitment's Merkle trees have pages at their leaves, so a single page can later be proven on its own."**
  - `starkdal`'s tree puts **one whole line per leaf** (great for sampling, but
    you can only open an entire row/column). Rebuild it as a **page-level**
    row-tree: whole-page leaves (one per aligned `cells_per_page` block, a page
    ≈ 4 KiB), `row_root` = root over the per-row page-trees — same `row_root`
    semantics, but now a single page Merkle-includes against it;
  - Stop at *page* leaves, not cells: cell-level leaves make the Merkle commit
    the dominant `O(n²)` cost of `encode` (infeasible at GB-class squares) and
    nothing opens sub-page anyway.

- [ ] **Step 3 — "The protocol learns the ZODA commitment type and accepts it."**
  - proto_alpha env (V17) gains **concrete** ZODA `Dal` types — `parameters`,
    `publication_commitment`, and the commitment split (durable `row_root` vs.
    transient publication bundle) defined **here, once** as a type.

- [ ] **Step 4 — "A publisher can post a ZODA slot header (two roots + a digest) to the Layer 1."**
  - `Zodal_slot_repr`: `Commitment = row_root`,
    `Publication_commitment = {row; col_root; proof_digest}`;
  - `Publish_commitment` op carries the publication bundle.

- [ ] **Step 5 — "Every protocol consumer of the slot header now reads the ZODA one."**
  - **Mechanical cutover commit** (`Dal_* → Zodal_*`), separate and greppable:
    repoint the durable plumbing that stores/tracks the header — `dal_slot_storage`,
    `storage`, `raw_context`, `alpha_context` — from `Dal_slot_repr` to
    `Zodal_slot_repr`. The DAL surfaces with no ZODA logic yet (refutation,
    entrapment, …) stay stubbed — that's the day-1 baseline, see the note above,
    not work for this step;
  - Duplicated error-kinds renamed `zodal_*`; ZODA test-helper bundles needed
    before the `proto_alpha` test exe builds.

- [ ] **Step 6 — "A publisher node encodes a slot, submits the publish op, and broadcasts the slot's `(u,u')`."**
  - Publish/inject path only (encode +
    submit op + broadcast the slot's `(u,u')` on its `Proof_vecs` topic).

- [ ] **Step 7 — "Anyone can receive every row and column of a published slot on its own topic."**
  - **Lines on their topics** — node extracts every line (`extract_line`) and
    publishes it on `(slot_index, Line {kind, index})`; store persists lines.

- [ ] **Step 8 — "A node rejects any line that does not match the on-chain commitment."**
  - **Verify received lines** — `verify_line`: Merkle path vs.
    `row_root`/`col_root` + proof-vec consistency + `H(u‖u') == proof_digest`
    (this is why `(u,u')` ships first, at step 6). Subscription is **fixed /
    deterministic** here — an **explicit security debt** (a knowable
    subscription lets a coalition stack a topic and beat the `f^k` bound;
    closed at step 9).

- [ ] **Step 9 — "A baker registers to the line topics the protocol assigns it."**
  - **Protocol-driven subscription** — closes the step-8 debt: re-point the
    committee machinery to the symmetric index set `S_pkh` that drives which
    line topics a delegate holds (`ceil(k · stake_fraction · nb_topics)`);
    new `nb_topics`, `k` constants; assignment unpredictable and fixed only
    after publication. Sub-parts:
    - **9-a / 9-b (protocol)** — the committee emits the per-cycle, then
      per-slot, line assignment `S_pkh`.
    - **9-c (node)** — the node consumes `S_pkh` for the delegate(s) it serves
      and subscribes them to exactly their assigned line topics, replacing the
      fixed slot-0 subscription. Needs a new **attester profile**
      (`--attester <pkh>`, currently absent from the ZODA node).

- [ ] **Step 10 — "A slot becomes 'available' once enough of its rows and columns are attested."**
  - **Attestation → available** — two bits/slot (`row_bit`, `col_bit`) set
    independently; split per-dimension threshold, **stake-weighted**
    (`Σ_{row-attesters} σ_a ≥ T_row·Σσ AND Σ_{col-attesters} σ_a ≥ T_col·Σσ`,
    per availability-accounting.md — not a line-count); `History`
    skip-list accounting over rows/columns.
  - **Node ↔ baker interface** — the two bits originate in the **DAL node**: it
    runs the proximity test over its assigned lines and exposes per-dimension
    attestability over an `attestable_slots` RPC. The **baker** is *not* forked
    — it stays RPC-coupled via `--dal-node-endpoint` — but its per-protocol DAL
    logic (`proto_alpha/lib_delegate`) must be adapted to the per-dimension RPC
    and the doubled 2-bit attestation. RPC + bitset contract:
    [attestation-interface.md](attestation-interface.md).

- [x] **Step 11 — "An honest baker holding a trap line abstains from attesting that slot."**
  - **Traps (node-side)** — an honest baker holding a trap line
    (`hash(pkh‖line) < traps_fraction·2^|hash|`) abstains from attesting.
  - **Carry-over from step 10:** wire the deferred `No_assignment {committee_level}`
    emission (a served delegate not in the committee). Step 10 left a `TODO` in
    `lib_zodal_node/daemon.ml` (`emit_attestable_event`); the trap path is the
    first consumer that must tell "not in committee" from "lines still pending".

- [x] **Step 12 — "One can denounce a baker that attested while holding a trap line."**
  - **Denounce a trap-attester** — protocol denunciation reusing the
    `Dal_entrapment_evidence` path (lines for shards); lifts the step-5
    `validate.ml` stub. Encoding correctness now rests on the quorum + this
    slashing path.

- [x] **Step 13 — "An observer holding ≈ half a dimension rebuilds the square and re-publishes the missing lines."**
  - **Amplification (line-level)** — *branches off step 8, independent of the
    attest steps*: an observer holding ≈ half a dimension's lines reconstructs
    the square and re-publishes under-propagated lines.
  - **Divergences from the KZG anchor (named per zoda-agents §1):**
    - Crypto: `reconstruct_from_lines` now decodes from *either* dimension — a
      new `decode_cols` was added to the vendored `zoda` crate rather than
      assuming the square's row/column symmetry stays stable as the proto evolves.
    - Node: the amplificator runs **in-process** (a single erasure-decode), not
      in the KZG's separate reconstruction process; noted for a later move if the
      decode latency ever blocks the daemon on large squares.
    - Retention: unlike the KZG operator's long refutation-window storage, no
      profile-dependent GC floor is needed — reconstruction fires on line arrival,
      within the existing `bundle_retention` window (the `daemon.ml` TODO's floor
      is for steps 14-15, not 13).
  - **Test infra:** a P2P ban RPC (`PATCH /p2p/peers/by-id/<peer_id>`) was added
    to the ZODA node so the amplification tezt can withhold part of a slot from
    an observer under gossipsub peer-exchange; it also serves the repair steps
    (16-18).

- [ ] **Step 14 — "A rollup can open a page of a slot and prove it against the on-chain root."**
  - `open_page` / `verify_page` — contiguous data-row page, Merkle inclusion
    against `row_root` (the **page-level** tree built at step 2).

- [ ] **Step 15 — "A DAL page proof is accepted inside a refutation game."**
  - `Dal_page_proof` + `History` proof wired through the refutation game; the
    protocol maps page bytes ↔ slot bytes itself (a ZODA page is packed
    field bytes, not raw slot bytes). Completes parity with today's DAL —
    protocol-side only, no networking.

Steps 16–19 below are off the scope of the project, but remain potential extension:

- [ ] **Step 16 — "The column tree gets pages at its leaves too, so a single page of a column can be proven on its own."**
  - The **step-2 treatment, now applied to `col_root`**: rebuild the column
    Merkle tree with page-level leaves (symmetric to the row tree). Needed so
    that a peer serving a slice of a column during repair can prove it against
    `col_root`.

- [ ] **Step 17 — "A node can request a specific page from a peer that holds it."**
  - Req/resp **transport arm** on the DAL transport (`Gossip | Dal_pull`
    wrapper) + a **bespoke fetch engine**.

- [ ] **Step 18 — "A missing line is repaired from the orthogonal dimension and rebroadcast."**
  - Per-line repair logic (fetch `n` cells → decode → verify → rebroadcast,
    random-delayed) + rate-limiting.

- [ ] **Step 19 — "A light client can sample and verify random lines without any schema change."**
  - Confirm a light sampler can fetch/verify random lines over the same
    commitment & message format (no schema bump) — DAS is iteration 2.

**Steps 1–10 are the happy path** (publish, then honest bakers attest what they
see); within it **steps 1–8 form a strict chain** (encode → publish → disseminate
→ verify) and the rest hangs off it. **Steps 11–15 harden against dishonesty**,
one defence per adversary: **traps + denounce (11–12)** vs. an attester who skips
the crypto check, **amplification (13)** vs. a producer withholding a dimension,
**refutation (14–15)** vs. a dishonest rollup operator. The three hardening
tracks are largely independent and can be built in any order.

## Dependency graph

```
Step 1  encode (vendor + FFI + lib_crypto_zodal)
   ├─► Step 2  page-level row-tree
   └─► Step 3  additive Dal_zodal env seam + commitment split
          └─► Step 4  publish slot header on L1
                 └─► Step 5  mechanical cutover (Dal_* → Zodal_*)
                        └─► Step 6  octez-zodal-node: encode + inject + (u,u')
                               └─► Step 7  lines on their topics + store
                                      └─► Step 8  verify_line (fixed subscription = debt)
                                             ├─► Step 13 amplification               [independent]
                                             └─► Step 9  protocol-driven subscription (closes the debt)
                                                    └─► Step 10 attest → available
                                                           └─► Step 11 traps (baker abstains)
                                                                  └─► Step 12 denounce (lifts the step-5 stub)

Step 2 ─► Step 14 open_page / verify_page over the page-level tree
             └─► Step 15 Dal_page_proof + History through refutation     [parity]

Step 2 ──────────► Step 16 page-level column trees
Steps 2 + 7 ─────► Step 17 Dal_pull transport ─► Step 18 per-line repair  [off critical path]

Step 19 (sampling-readiness) reuses the same commitment & message format.
```

# Agent harness

> The harness is the set of **executable specifications** an agent's output is
> forced through. The agent writes almost everything — implementation *and* tests,
> the
> **human review surface is small and high-level**. A human reads the test, the
> **list of files the step touched** (to confirm it stayed within its declared
> seams and left the frozen protocol and KZG modules untouched), and — where it
> matters — the `.mli` signature a function exposes, and satisfies themselves that
> *it asserts what was intended* — without ever reading how the implementation
> achieves it. Three oracle kinds carry the whole build, applied per step below:
>
> - **(a) Differential vs `starkdal` (Rust).** For crypto we port *faithfully*, the
>   OCaml/FFI output must match the native crate byte-for-byte on shared inputs,
>   frozen as **golden vectors**. Valid because it is the *same algorithm*.
> - **(b) Algebraic soundness properties + adversarial vectors.** Invariants that
>   need no reference (round-trip, decode-from-`n`-rows, Merkle inclusion,
>   `H(u‖u')==proof_digest`). Their teeth are the **negative** vectors: a verifier
>   that returns `true` passes every positive test and dies only on a forged one.
> - **(c) Behavioral capability tests (tezt).** Phrased over *observable* effects
>   (op accepted/refused, availability bit, slashing, refutation won/lost), never
>   over data.
>
> Because the agent writes the tests as well as the code, two cross-cutting checks
> keep "green = done" honest:
>
> - **Planted-fault ("test the tests").** Each step injects a known fault — a
>   corrupted cell, a `verify` stubbed to `true`, a falsified threshold — and
>   *requires* a test to go red. We never read the implementation to trust it; we
>   confirm the suite catches the bugs it must.
> - **Stub ledger.** The day-1 stub table is tracked: each step must *remove* its
>   named stub, checked mechanically (the `NotYetImplemented` / permissive marker
>   is gone from the active path), so a passing test cannot hide a real path left
>   stubbed elsewhere. **The ledger also covers *permissive defaults*** — any
>   behavior simpler or more permissive than production that passes only because
>   the test setup is easy. These are more dangerous than `NotYetImplemented`
>   because tests stay green: the "first-e2e shortcut" (full slot-0 subscription +
>   node-global verdict, see attestation-interface.md) survived ~20 commits because
>   at the default `dal_topic_coverage = 8` every delegate holds the *full* topic
>   set, so a subscribe-to-everything node was indistinguishable from a correctly
>   profiled attester. Each permissive default names the step that removes it, and
>   — where possible — a test uses parameters under which the shortcut would
>   **fail** if still active (e.g. low `dal_topic_coverage` so an assignment is a
>   strict subset), driven through the **real** production path (the baker daemon
>   worker, not synchronous `bake --dal-node-endpoint`, which bypasses it) whenever
>   feasible.
>

- **Step 1 — (a).** `encode`, `extract_line`, the two roots and `(u,u')`: run the
  same inputs through the OCaml/FFI path and the native `starkdal` crate and assert
  equal `Z`, `row_root`, `col_root`, `u`, `u'` and `extract_line`. Pin a handful as
  golden vectors so any later refactor that moves a byte is caught.

- **Step 2 — (b).** Take one original slot, one page, and a Merkle proof that the
  page sits in the slot; check the proof verifies against `row_root`, that the page
  is exactly `cells_per_page` and the slot exactly its declared size, and that a
  tampered page is rejected. Here `starkdal` is *not* a byte-oracle — the
  page-level tree deliberately diverges — so golden vectors + the inclusion
  property stand in.

- **Steps 3–4 — (c) + shape.** A ZODA commitment reaches and is accepted by L1: a
  simple integration test injects a ZODA commitment via RPC and the protocol
  accepts it (step 3); the `octez-zodal-node` RPC that computes the commitment
  returns a well-formed `{row; col_root; proof_digest}`, and the
  `Publish_commitment` op carrying it is accepted and readable back from the chain
  (step 4).

- **Step 5 — no-regression + grep.** The mechanical cutover is verified *without
  reading it*: the entire prior gate set stays green after the repoint, and a
  `grep` proves no active path still references the KZG leaf (`Dal_slot_repr`). The
  diff is mechanical, so absence-by-grep is the check, not review.

- **Steps 6–7 — (c) + cross-check.** Start a publisher node: it encodes, the
  publish op lands on L1, and the slot's `(u,u')` appears on its `Proof_vecs` topic
  (step 6); a subscriber then receives every row and column on its `Line` topic and
  the store persists them (step 7). Cross-check that each received line equals
  `extract_line` of the square.

- **Step 8 — (b), adversarial — the keystone.** `verify_line` is the first place a
  silent stub would pass everything, so it is gated by negative vectors: an honest
  line is accepted; a line with a corrupted cell, a forged Merkle path, an
  inconsistent proof-vec, or a wrong `proof_digest` is each rejected. Soundness =
  "rejects the bad", so the negative battery *is* the test.

- **Step 9 — property + unpredictability.** The topic set a delegate holds matches
  the spec formula `ceil(k · stake_fraction · nb_topics)` over the symmetric index
  set `S_pkh`; and the assignment is checked to be *different for each
  publication*.

- **Step 10 — (c), threshold + negative.** Attesting just below threshold leaves
  the slot unavailable; meeting *both* per-dimension thresholds
  (stake-weighted `Σσ_a ≥ T·Σσ` over each dimension's attesters) flips it to
  available; rows-only or cols-only (a single bit set) must *not* — the two bits
  are independent.

- **Steps 11–12 — (c), planted trap; positive + negative.** Plant a trap line for a
  known `pkh` (`hash(pkh‖line) < traps_fraction·2^|hash|`): the honest baker
  abstains from that slot (step 11); a baker that attests anyway is denounced and
  slashed, while denouncing a baker that held *no* trap is rejected (step 12).

- **Step 13 — (b) + (c).** Give an observer ≈ half a dimension's lines; it
  reconstructs the full square (equal to the original via the
  decode-from-any-`n`-rows property), and the lines it republishes then pass
  `verify_line`.

- **Steps 14–15 — (b)/(c), adversarial.** `open_page`/`verify_page` accept a valid
  page against the on-chain `row_root` and reject a wrong page or root (step 14 —
  the step-2 machinery wired to the chain); inside a refutation game a valid
  `Dal_page_proof` is accepted and one whose page bytes don't map to the slot bytes
  is rejected, exercising the page↔slot byte mapping (step 15).

Steps 16–19 reuse the same three oracle kinds: step 16 is the step-2 property
applied to `col_root`; steps 17–18 are behavioral transport/repair tests; step 19
re-runs the step-8 verify vectors from a light sampler, asserting no schema change.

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

The duplicate cutover is broader than "thin wiring" (step-5 finding)
* Because `Dal_slot_repr` stays KZG, every module threading the durable
  `Header`/`Commitment`/`Page`/`History` type must be repointed to
  `Zodal_slot_repr` (`dal_slot_storage`, `storage`, `raw_context`, the
  `sc_rollup_*` modules, `alpha_context`); the shard-based entrapment path is
  stubbed in `validate.ml` until step 12 (lifted there — `check_dal_entrapment_evidence`
  is now a full line-based validation, not a stub); duplicated error-kinds are renamed. Mitigate
  with one mechanical, greppable cutover commit, then confirm the KZG leaf is
  unreferenced by the active path.

Per-line repair needs a pull protocol the DAL node lacks (shape decided)
* Availability needs **targeted peer-pull** to repair missing lines (design §6),
  which the gossipsub-push-only DAL node lacks. The pull-protocol spike decided
  the shape — a req/resp **transport arm** (`Gossip | Dal_pull` wrapper) + a
  **bespoke fetch engine** (cell keys; subscription-table custodian discovery) —
  now **steps 16–18** below. It's a net-new networking subsystem and remains an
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
