# Step 15 — DAL-page refutation game (ZODA, "M6")

**Purpose.** Make a smart-rollup **actually win a refutation game** whose point of
divergence is a DAL page import, against the ZODA stack, end-to-end: two rollup
nodes disagree on a `reveal_dal_page`, a game is opened on L1, the honest node
produces a `Dal_page_proof`, the on-chain verifier accepts it, the loser is
slashed. Step 14 wired the *producer* side of the layer-(a) page proof; step 15
is about the *game* around it.

This was a scoping/gap document; **step 15 is now implemented** — see
[§7 Implementation status & remaining debt](#7-implementation-status--remaining-debt)
for what was actually done, the decisions taken, and the debt discovered along
the way (§§0–6 below are the original pre-implementation scoping and are kept for
context). It follows the faithful-sibling discipline of
[zoda-agents.md](zoda-agents.md) §1 (locate the KZG anchor, mirror it, name
divergences) and the "a permissive default is a stub — book it" rule (§2).

Background: [step-14-rollup-page-proof.md](step-14-rollup-page-proof.md) (layer
(a), producer side — done), [design.md](design.md) §1 (the two proof layers),
[attestation-interface.md](attestation-interface.md).

---

## 0. TL;DR

The **L1 side is fully real and ZODA-native** — verifier, confirmed-slots skip
list, and game snapshot are all wired and populated for ZODA; nothing there is
stubbed. The blockers live in the **DAL-node / rollup-node data path** and in
**test coverage**:

| # | Gap | Severity | Where |
|---|-----|----------|-------|
| 1 | ZODA node does not serve **layer-(b) skip-list cells** (`commitments_history/hash_content`); the honest node cannot walk the skip list to *produce* the proof | **BLOCKER** | ZODA node / rollup node |
| 2 | Page content **and** proof are served **only by the slot producer** (in-memory cache); a non-producer rollup operator's DAL node can serve neither | **Blocker for arbitrary operators** (depends on step 13) | ZODA node |
| 3 | ADAL `assert false` vs. a still-live `Request_adal_page` verifier branch | Audit / harden | protocol |
| 4 | No ZODA refutation integration test; loser-mode + engine exist and are crypto-agnostic | Deliverable | tezt |
| 5 | ADAL not supported in `Dal_pages_request` (page-content path) | Minor / scope note | rollup node |

The single conceptual novelty of step 15 over step 14 is **layer (b)**: proving
that the disputed slot header is (or is not) included in the confirmed-slots
skip list. Layer (a) (page↔commitment) is done; layer (b) *verification* is done
on L1; layer (b) *production* by the honest node is the missing plumbing.

---

## 1. What the game needs, and who provides each piece

The winning move is `Sc_rollup.Proof.produce` emitting a `Dal_page_proof`
(`Zodal_slot_repr.History.proof`), verified on-chain by `Sc_rollup.Proof.valid`.
Producing it (`refutation_game_helpers.ml:generate_proof`,
`src/proto_alpha/lib_sc_rollup_node/refutation_game_helpers.ml:122`) assembles a
`Dal_with_history` module with three inputs:

- **`page_info : (content * proof) option`** — layer (a). ✅ **Done in step 14**
  (`refutation_game_helpers.ml:95-114` → `Tezos_zodal_node_client.Dal_node_client
  .get_slot_page_proof`). `None` means "slot not confirmed" (a non-confirmation
  proof is then produced).
- **`confirmed_slots_history`** — the skip-list snapshot head, taken from the
  on-chain game state `game.dal_snapshot` (`:139-142`). ✅ Real; comes from L1.
- **`get_history : hash -> cell option`** — resolves each skip-list cell **by
  hash** while walking the list. ❌ Bound to `get_cell_from_hash`
  (`:143-153`), which calls the **DAL node** RPC
  `Dal_proto_client.get_commitments_history_hash_content`
  (`/plugin/<proto>/commitments_history/hash/<hash>`,
  `src/proto_alpha/lib_dal/dal_services.ml:23-51`). **The ZODA node does not
  serve this.** This is Gap 1.

Note the asymmetry the rollup node already relies on: slot **confirmation status**
for `page_content` is read from **L1**, not the DAL node
(`dal_pages_request.ml:202-256` → `Plugin.RPC.Dal.skip_list_cells_of_level`,
`src/proto_alpha/lib_plugin/RPC.ml:3535,3709`), and this path is
crypto-agnostic and already works for ZODA. Only the *by-hash cell walk* during
proof production still points at the DAL node.

---

## 2. What is already real (do not rebuild)

### 2.1 On-chain verifier — real, ZODA-native
`Sc_rollup.Proof.valid` → `Dal_helpers.verify` → `Zodal_slot_repr.History
.verify_proof` → `check_page_proof` → `Dal_zodal.verify_page` (Rust FFI). No
stub in the chain.
- `sc_rollup_proof_repr.ml:394-536` (`valid`; `Dal_page_proof` case `:424-453`).
- `check_page_proof` verifies a **Merkle inclusion against `row_root` only, no
  pairing** (`zodal_slot_repr.ml:1442-1476`) — the intended ZODA divergence, not
  a stub. Backed by `cryptobox.ml:592-615` → `starkdal_verify_page`
  (`src/rust_deps/rust_starkdal/src/lib.rs:648-670`).

### 2.2 L1 confirmed-slots skip list — real, populated for ZODA
`Storage.Dal.Slot.History` **is** `Zodal_slot_repr.History.t`
(`storage.ml:2447-2456`); the KZG `Dal_slot_repr.History` is dead in the active
path. Updated at **block finalization** (not operation application):
`dal_apply.ml:145-170` → `dal_slot_storage.ml:748-861` (`finalize_attestation_
history`) → `update_skip_list` (`:289-432`) → `Zodal_slot_repr.History
.update_skip_list` (`zodal_slot_repr.ml:911-995`). Per-dimension ZODA attestation
(both row and col thresholds) drives `is_proto_attested`
(`dal_attestations_repr.ml:766-787`, `zodal_slot_repr.ml:1478-1494`).

### 2.3 Game snapshot wiring — real
Game start snapshots the skip-list head: `sc_rollup_refutation_storage.ml:390-398`
(`Dal_slot_storage.get_slot_headers_history`) → stored as
`game.dal_snapshot : Zodal_slot_repr.History.t` (`sc_rollup_game_repr.ml:194,
475-500`); threaded into `valid` on each move (`:749-770`,
`sc_rollup_refutation_storage.ml:427-479`).

### 2.4 Cryptographic + verifier unit coverage — real
`test_dal_slot_proof.ml` is already ported to ZODA (`module S = Zodal_slot_repr`,
`Dal_helpers.Make_zodal`): produces and verifies `Dal_page_proof`s including
skip-list insertion, unconfirmed-page proofs, confirmed-page good/missing/bad
data (`src/proto_alpha/lib_protocol/test/unit/test_dal_slot_proof.ml:38,
221-276, 604-636`). So the **proof math is covered**; step 15 adds the *game
orchestration + on-chain resolution* around it, not the crypto.

### 2.5 Divergence-injection machinery — crypto-agnostic, present
`loser_mode` `reveal_dal_page` (`src/lib_smart_rollup_node/loser_mode.ml:170-264`,
`.mli:36-104`) flips page presence/content by `(published_level, slot_index,
page_index, inbox_level)`. It lives in the crypto-agnostic rollup-node library,
so it drives ZODA unchanged. The generic refutation engine
`Sc_rollup_helpers.test_refutation_scenario_aux`
(`tezt/lib_tezos/sc_rollup_helpers.ml:997-1307`) is DAL-flavour independent.

---

## 3. The gaps in detail

### Gap 1 (BLOCKER) — layer-(b) skip-list cell serving for proof production
`generate_proof`'s `get_cell_from_hash` (`refutation_game_helpers.ml:150`) asks
the **DAL node** for a skip-list cell by hash. The ZODA node
(`src/lib_zodal_node/`) has **none** of the KZG node's skip-list subsystem:
- no `block_handler.ml`, no `Skip_list_cells` store (`store.mli` stores only
  lines), no `/plugin` RPC directory, no `commitments_history/hash_content`
  handler (`rpc_server.ml:160-244` registers only the 8 existing services).

The KZG anchor to mirror:
- `src/lib_dal_node/block_handler.ml:322-374,698` (build cells each block via
  `Plugin.Skip_list.cells_of_level`, store via `Store.Skip_list_cells.insert`);
- `src/lib_dal_node/RPC_server.ml:857-882` (`register_plugin` mounts the proto
  plugin dir under `/plugin`);
- `src/proto_alpha/lib_dal/RPC_directory.ml:12-42` +
  `dal_services.ml:23-51` (the `commitments_history/hash_content` handler,
  reading `Dal_store_sqlite3.Skip_list_cells.find_opt`).

**Two implementation strategies (a decision for you):**

- **(1a) Faithful sibling — port the skip-list-cells store into the ZODA node.**
  Track cells each L1 head (the ZODA node can call
  `Plugin.RPC.Dal.skip_list_cells_of_level` over its L1 cctxt, which already
  returns `(hash, cell)` pairs — the same RPC `dal_pages_request` uses), store
  `hash → cell`, and serve `commitments_history/hash_content`. Because the ZODA
  node deliberately does **not** link `proto_alpha`
  (`rpc_context.ml:21-26`), the cells would be stored/served as **opaque bytes**
  keyed by the L1-provided hash — the rollup node decodes them with its own
  `Dal_proto_client`. Heaviest, but matches the KZG node's shape and keeps the
  rollup-node code identical to master.
  Cost: new store (mirror `migrations/000_initial.sql` cells table or an
  in-memory map), new L1-tracking step in `l1_tracker.ml`/`daemon.ml`, new RPC
  service mirroring the `/plugin/.../commitments_history/hash_content` path+wire.

- **(1b) Re-source the walk from L1 in the rollup node.** Change the ZODA
  rollup-node `get_cell_from_hash` to resolve cells from L1 rather than the DAL
  node. L1 only exposes cells **by level** (`skip_list_cells_of_level`), not by
  hash, so this needs a small hash-index built by fetching the bounded range of
  levels around the target published level (the back-path stays within the
  attestation window) and indexing by `Slots_history.Pointer_hash`. Keeps the
  ZODA node lean (consistent with its "read L1 as JSON" philosophy) but diverges
  from the KZG rollup-node code — book it per zoda-agents §1.

Recommendation: **1a** for faithfulness unless the store cost is judged too high
for the PoC, in which case **1b** is a legitimate, lighter divergence. Either
way, once `get_cell_from_hash` returns real cells, the rest of production +
on-chain verification is already wired (§2).

### Gap 2 — producer-only serving (content and proof)
Both `get_slot_pages_handler` and `get_slot_page_proof_handler` serve **only from
the producer's in-memory `Slot_cache`**; a node that merely *received* the slot's
lines `failwith`s (`rpc_server.ml:86-115` and `:134-158`, divergence booked in
step 14). For the step-15 test this is fine if the **honest** rollup's DAL node
is the slot producer (as in `test_rollup_consumes_dal_page`). For a *realistic*
game between independent operators, the honest operator's DAL node must serve
page content/proof for a slot it did not produce → needs **reconstruct-from-lines
serving**, i.e. **step 13 / amplification** must feed the served path. This
couples step 15's "arbitrary operator" story to step 13; the minimal step-15
test can sidestep it (producer = honest), but the limit must be named.

### Gap 3 — ADAL `assert false` vs. live `Request_adal_page` branch
`is_commitment_attested` with `Some attestation_threshold_percent` (an
ADAL/adjustable-DAL proof) hits `assert false` (`zodal_slot_repr.ml:1478-1494`).
ZODA proofs always carry `None`, but `valid` still has a live `Request_adal_page`
branch that plumbs `Some threshold` through (`sc_rollup_proof_repr.ml:514-529`).
Before enabling the game, **guarantee the PVM/reveal layer never emits
`Request_adal_page`** (or never with a `Some` reaching this cell); otherwise a
crafted request drives an `assert false` instead of a clean proof rejection.
Audit item, not necessarily code — but must be settled.

### Gap 4 — the integration test (the deliverable)
No ZODA refutation game exists; `zodal.ml` explicitly defers it to step 15
(`tezt/tests/zodal.ml:1805-1808, 2048-2049`). Mirror the KZG anchor
`test_refutation_with_dal_page_import` (`tezt/tests/sc_rollup.ml:3994-4117`):
- ZODA DAL node (producer profile) wired into **both** rollup nodes — ZODA analog
  of `with_dal_ready_for_echo_dal_reveal_pages` (`sc_rollup.ml:3793-3891`), reusing
  the publish→attest→reveal plumbing already in `test_rollup_consumes_dal_page`
  (`zodal.ml:1800-2074`);
- a kernel that reveals a specific page (ZODA analog of
  `Constant.WASM.echo_dal_reveal_pages`; `zodal.ml` currently uses
  `dal_echo_kernel`);
- a **loser** node with `"reveal_dal_page published_level:<L> slot_index:<i>
  page_index:<p> strategy:flip inbox_level:<n>"` (`sc_rollup.ml:4074-4077`);
- drive through `Sc_rollup_helpers.test_refutation_scenario_aux`
  (`sc_rollup_helpers.ml:997`) and assert what the KZG anchor asserts
  (`:1243-1299`): conflict detected, game created in `…staker_games`, **honest
  keeps full stake**, **loser's frozen bond → 0**, honest node still serves its
  state hash. Optionally the anchor's dimension grid (flip level around
  published/attested/TTL boundaries × attested/unattested × starting player,
  `sc_rollup.ml:4010-4054`).

Per zoda-agents §3, prefer parameters that make the mechanism observable and
avoid saturating defaults; and if daemon-vs-`bake_for` shortcuts are taken, name
the uncovered path.

### Gap 5 — ADAL unsupported in `Dal_pages_request` (minor)
`dal_pages_request.ml:200` notes Adaptive DAL is not supported on the
page-content path. Consistent with Gap 3; a scope note, not a step-15 blocker for
plain DAL.

---

## 4. Proposed step-15 plan (draft)

Critical path: **Gap 1 → Gap 4** (the test cannot pass until the honest node can
produce the layer-(b) proof).

1. **Resolve Gap 1** (decision 1a vs 1b), implement, and verify the honest ZODA
   node returns real cells for `get_cell_from_hash` (unit or a targeted
   RPC-level tezt check, as step 14 did for the page proof).
2. **Audit Gap 3**: confirm no `Request_adal_page` can reach the ADAL
   `assert false` on the ZODA path; if it can, convert the `assert false` into a
   proper proof-rejection error.
3. **Write the Gap 4 test** mirroring `test_refutation_with_dal_page_import`,
   honest = producer (sidestepping Gap 2). Assert stake/bond outcomes.
4. **Book Gap 2** explicitly (producer-only serving) as the remaining limit for
   independent operators, tied to step 13.
5. Verify per [zoda-agents.md](zoda-agents.md) §5 (rebuild + refresh the
   repo-root binaries — `octez-dal-node` = ZODA, `octez-smart-rollup-node`,
   `octez-node`, `octez-client`; unit + zodal tezt).

---

## 5. KZG anchor index

| Concern | KZG anchor | ZODA status |
|---|---|---|
| Verifier `Dal_page_proof` | `sc_rollup_proof_repr.ml:424-453` | ✅ ZODA-native |
| L1 skip-list maintenance | KZG `Dal_slot_repr.History` | ✅ replaced by `Zodal_slot_repr.History`, populated |
| Game `dal_snapshot` | `sc_rollup_refutation_storage.ml`, `sc_rollup_game_repr.ml` | ✅ ZODA-typed |
| Layer (a) page proof (produce) | `Dal_node_client.get_slot_page_proof` | ✅ step 14 (ZODA client) |
| Layer (b) cell-by-hash (serve) | `block_handler.ml` + `register_plugin` + `commitments_history/hash_content` | ❌ **Gap 1** |
| Page content/proof for non-producer | `get_slot_content ~reconstruct_if_missing` | ❌ **Gap 2** (step 13) |
| Divergence injection | `loser_mode reveal_dal_page` | ✅ crypto-agnostic, reusable |
| Refutation engine | `Sc_rollup_helpers.test_refutation_scenario_aux` | ✅ reusable |
| Integration test | `test_refutation_with_dal_page_import` (`sc_rollup.ml:3994`) | ❌ **Gap 4** (deliverable) |
| Proof math coverage | `test_dal_slot_proof.ml` | ✅ ZODA-ported |

## 6. Open decisions for you

1. **Gap 1 strategy: 1a (port skip-list store into ZODA node) vs 1b (L1-sourced
   hash index in the rollup node).** Faithfulness vs. node leanness.
2. **Gap 2 scope**: is a producer=honest test sufficient for step 15, deferring
   independent-operator serving to step 13, or must step 15 include
   reconstruct-from-lines serving?
3. **Gap 3**: harden the ADAL `assert false` now, or rely on an audited guarantee
   that `Request_adal_page` never arises on the ZODA path?

---

## 7. Implementation status & remaining debt

**Done.** Step 15 is implemented and green: ZODA unit tests, and the full
`tezt/tests/zodal.ml` suite (24/24), including the new refutation test which
resolves the game (honest wins, loser slashed) reliably (3/3, no flakiness).
Three commits on `zodal-poc-publish`: `ZODA/Node: serve DAL-page refutation
proofs`, `Protocol/Alpha: book the ADAL assert-false choice`, `Tezt/ZODA:
DAL-page refutation game test`.

### Decisions taken (resolving §6)

1. **Gap 1 → strategy 1a** (store skip-list cells in the ZODA node), not 1b.
2. **Gap 2 → producer = honest**, the producer-only serving limit booked (below).
3. **Gap 3 → resolved (fail-safe + unreachability confirmed).** The ADAL branch
   of `is_commitment_attested` no longer `assert false`s: it returns `None`
   ("commitment not attested"), so a forged ADAL request yields a clean
   `dal_proof_error` rejection in `verify_proof_repr` rather than an apply-time
   exception (a liveness hazard, since `valid` runs at refutation apply). The
   audit also settled: ADAL is unimplemented protocol-wide — no WASM host function
   emits `Request_adal_page`, and `is_reveal_enabled_predicate`
   (`sc_rollup_PVM_sig.ml`) itself `assert false`s on it — so a `Some` threshold is
   unreachable on any production path. Documented in `zodal_slot_repr.ml`.

### What was built (per gap)

- **Gap 1 (BLOCKER) — resolved via 1a.** New `Skip_list_cell_store`
  (in-memory `hash → opaque-cell JSON`, GC on the refutation window); the node
  tracks cells each finalized head via a reconstructed `skip_list_cells_of_level`
  (`L1_tracker.get_skip_list_cells`, raw JSON — the node still does not link
  `proto_alpha`); and serves `GET /plugin/<proto>/commitments_history/hash/<hash>`
  from `Rpc_server`. The cell is served as **opaque JSON**: content negotiation
  lands on JSON (highest quality value) and that JSON *is*
  `Slots_history.encoding`'s JSON, so the rollup's `Dal_proto_client` decodes it
  natively with **no rollup-node change** (the KZG `Dal_proto_client`/`get_cell_
  from_hash` path is untouched — a divergence from the doc's expectation that the
  rollup would change, but simpler and booked here).
- **Gap 3 — resolved: fail-safe `None` + audited unreachable** (see decision 3).
- **Gap 4 — the test.** `test_refutation_dal_page`. Not driven through
  `Sc_rollup_helpers.test_refutation_scenario_aux` (that engine wires a KZG
  `Dal_node.t` and builds its L1 via the KZG `setup_l1`; ZODA needs a `Zodal_node`
  RPC endpoint + `From_protocol 026`): an own driver reuses the publish→attest
  scaffolding of `test_rollup_consumes_dal_page` and asserts the engine's own
  outcomes (conflict in `staker_games`, honest keeps stake, loser bond → 0, honest
  serves its state hash). Uses the tiny **`echo_dal_reveal_pages`** kernel (its DAL
  reveal is crypto-agnostic), not `dal_echo_kernel` — the latter reveals all 256
  pages, making the PVM tick range, and hence the refutation dissection, far too
  deep to resolve in a test's block budget.

  Now covers the **full KZG grid** across three dimensions (parameterized
  `~attestation_status ~import_position ~priority`):
  - **inbox-level sweep** — nine `import_position`s around the publish / attest /
    TTL import-validity boundaries, selecting the honest proof branch:
    `Page_confirmed` inside `[published+lag, published+lag+TTL]`, `Invalid_page_id`
    outside it, `Page_unconfirmed` for an unattested slot;
  - **`attestation_status`** — `attested` / `unattested`;
  - **`priority`** — `Priority_honest` / `Priority_loser`.
  Registered as 9 sweep variants (attested, honest) + 3 covering the other
  dimensions at the `at_attest` position. The attest boundary is meaningful only
  because the lag is **pinned to the max**: plain bakes through the attestation
  window up to `published+lag-1`, then bake-with-DAL, so the first (and only, larger
  lags being out of `attestation_lags`) attestation lands at exactly the max lag —
  ZODA otherwise attests at a *dynamic* lag < max, moving `attested_level`
  run-to-run. The TTL is shrunk via `~dal_attested_slots_validity_lag` so the
  post-expiry positions are reachable, and origination is at `published-2` so the
  earliest flip (`published-1`) is a clean post-origination inbox level. Validated
  green: the three boundary positions (`before_publish` / `at_attest` /
  `after_ttl`, each hitting a distinct branch) and the priority + unattested
  variants; the loser always `Flip`s, so honest always wins and the assertions are
  uniform across the grid.

  **Test bug fixed (this pass):** the attestation-driving bakes lacked `~keys:[]`,
  so only bootstrap1 (~20% stake) attested and the 80% stake-weighted threshold was
  never cleared — the slot never became available and the test aborted before the
  game. Baking with all delegates (as `test_rollup_consumes_dal_page` does) fixes
  it.

### New finding surfaced while implementing (a real bug, fixed)

- **Producer retention.** The honest node's refutation move first failed with
  `ZODA DAL node has seen no slot published at level 15, index 1`: the producer had
  GC'd the slot's publication bundle from `Published_commitments` at
  `finalized_level − bundle_retention` (~`attestation_lag` levels), but a
  refutation game reaches back ~a challenge-window later. `Slot_cache` (the prover
  handle for pages/proofs) is never GC'd, so only the `(level,index)→commitment`
  map was missing. **Fix:** `Published_commitments.gc` now takes `~keep`, and the
  daemon keeps a bundle as long as the node still holds the slot's `Slot_cache`
  handle. This is the ZODA counterpart of the KZG `operator_slot_storage_period`.
  Not in the original scoping — the doc assumed layer (a) was fully done in step
  14, but step 14 only exercised serving *inside* the attestation window.

### Remaining debt (booked, out of step-15 scope)

- **Unbounded producer retention → RESOLVED (Gap 4).** `Slot_cache` is now GC'd:
  each entry is stamped with its slot's published level (by the daemon when it
  first sees the slot on L1, or at add time for a reconstructed entry) and evicted
  once that level falls below the `Window.slot_cache_retention` floor (sized like
  `line_retention`/`skip_list_cell_retention`, ≈150 levels — the refutation
  window), the counterpart of KZG's `operator_slot_storage_period`. The `~keep`'d
  bundles follow the (now bounded) cache, so they are bounded too. Memory is thus
  capped at ~one refutation-window of produced squares instead of growing for the
  node's lifetime. Test: `test_prune_old_slot_cache` (a produced slot's handle is
  evicted past the floor, event `slot_cache_gc`). A tighter bound (small hot cache
  + reconstruct older slots from the on-disk line store, now that Gap 2 is wired)
  remains a possible follow-up.
- **Gap 2 — producer-only serving → RESOLVED.** Page content/proof (layer a) is
  now served by any node that holds enough of the slot's lines, not just the
  producer: on a `Slot_cache` miss the serving path reconstructs the prover handle
  from the stored lines (`Amplificator.reconstruct_entry`, shared with the
  amplifier) and caches it, mirroring the KZG node's `get_slot_content
  ~reconstruct_if_missing`. Covered by `test_non_producer_serves_slot_pages` (a
  subscriber that only *received* the lines serves pages + a page proof identical
  to the producer's). A node holding neither the handle nor enough lines still
  fails cleanly (it must have amplified first, step 13). The step-15 refutation
  test still uses honest = producer (sufficient), but the independent-operator case
  is now supported and tested at the node level.
- **Gap 5 — ADAL not supported in `Dal_pages_request`** (page-content path);
  consistent with Gap 3, a scope note, not a blocker for plain DAL.

### Test-environment notes (for whoever runs it next)

- The rollup nodes must start **close behind the L1 head**: a long catch-up over
  the single-process sandbox node dies with `Did not find service: …/blocks/
  <hash>~1/hash`. The test originates the rollup late (just before publish) to keep
  catch-up short (mirrors `test_rollup_consumes_dal_page`).
- The **daily-log attester verdict is unreliable** (a known display bug); the
  ground truth for "is the slot confirmed?" is the on-chain skip-list cell
  `is_proto_attested` via `skip_list_cells_of_level`. Slots can attest at a
  *dynamic* lag < max (observed: published 15, `is_proto_attested` cell at block 18
  = lag 3, not the max lag 5).
- Some baker-**daemon** tests in the suite are separately slow/flaky (a daemon
  stall was observed hanging the full run); the step-15 test itself uses
  `bake_for`, not a baker daemon.
