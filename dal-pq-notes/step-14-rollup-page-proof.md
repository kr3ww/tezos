# Step 14 — rollup refutation page proof (ZODA, "M5")

**Purpose.** Wire the last missing link so a smart-rollup node can defend a DAL
page during a refutation game against the ZODA node. The *verifier* side
(protocol) is already migrated; only the *producer* side (rollup node fetching a
ZODA page proof) is stubbed out. This note is the operative implementation plan.

Background: [design.md](design.md) §1 (rollup-refutation page mechanism — Merkle
inclusion against `row_root`), [zoda-vs-current-dal.md](zoda-vs-current-dal.md)
(blast radius across node / protocol / rollup),
[attestation-interface.md](attestation-interface.md) (the node↔rollup service
contract this reuses). Follows the *faithful-sibling* discipline of
[zoda-agents.md](zoda-agents.md) §1: locate the KZG anchor, mirror it, name any
divergence.

---

## The one missing link

The refutation proof that an imported DAL page belongs to a published-and-attested
slot commitment has **two layers**:

- **(a) page ↔ commitment membership** — the ZODA-specific crypto (Merkle path in
  the extended square), the part that changes with the KZG→ZODA migration;
- **(b) slot-header inclusion** in the confirmed-slots skip-list — crypto-agnostic,
  unchanged.

The **verifier** is already on ZODA:
`sc_rollup_proof_repr.ml` (`Dal_page_proof {page_id; proof}`, proof typed
`Zodal_slot_repr.History.proof`) → `Zodal_slot_repr.History.verify_proof` →
`Zodal_slot_repr.History.check_page_proof` → `Dal_zodal.verify_page`. Layer (b)
lives in `Zodal_slot_repr.History` (skip-list) and its L1 storage
(`Storage.Dal.Slot.History`, `dal_slot_storage.ml`, `dal_apply.ml`).

The **producer** is stubbed. The rollup node must hand the protocol a
`page_info : (Dal.Page.content * Dal.Page.proof) option`
(`alpha_context.mli:4431`, `Dal_with_history.page_info`), but it only knows how to
fetch a KZG page proof, so the path short-circuits to `return_none`:

> `src/proto_alpha/lib_sc_rollup_node/refutation_game_helpers.ml:85-92`
> — FIXME (issue #3389): `Dal_node_client.get_slot_page_proof` still returns a KZG
> `page_proof`; until "M5" the rollup node produces no DAL page reveal for
> refutation.

## KZG anchor (state before the migration)

`git show master:src/proto_alpha/lib_sc_rollup_node/refutation_game_helpers.ml`,
in `page_info_from_pvm_state`, `Request_dal_page` branch:

```ocaml
let* page_proof =
  Dal_node_client.get_slot_page_proof
    dal_cctxt {slot_level; slot_index} page_index
in
return_some (content, page_proof)   (* page_proof : Cryptobox.page_proof, directly Dal.Page.proof *)
```

The node's `Cryptobox.page_proof` is used **directly** as `Dal.Page.proof` — no
conversion. We reproduce exactly this, against the ZODA node.

## What exists / what is missing

| Concern | KZG (anchor) | ZODA (current) |
|---|---|---|
| Compute proof | `Cryptobox.prove_page` | `Cryptobox.open_page` returns `(page, page_proof)` but **the proof is discarded** (`lib_zodal_node/rpc_server.ml:111`) |
| RPC service | `get_slot_page_proof` (`lib_dal_node_services/services.ml`) | **absent** |
| RPC handler | `lib_dal_node/RPC_server.ml:142` | **absent** |
| Client | `Dal_node_client.get_slot_page_proof` (in `tezos-dal-node-lib`) | **no ZODA client** — added as a new dedicated lib `tezos-zodal-node-client` (`src/lib_zodal_node_client/`), *not* in `tezos-zodal-node-lib`; see step 3 divergence |
| Proof encoding | `Cryptobox.page_proof_encoding` | already exists (`lib_crypto_zodal/cryptobox.mli:268`) |
| Page fetch (content) | `get_slot_pages` (`bytes list`, crypto-agnostic) | already served (`lib_zodal_node_services/services.ml`, path identical to KZG) |

## Plan

### Step 1 — ZODA RPC service `get_slot_page_proof`
`src/lib_zodal_node_services/services.ml`. Mirror the KZG service (path
`GET /levels/<level>/slots/<index>/pages/<page_index>/proof`), with
`~output:Cryptobox.page_proof_encoding` (ZODA). Anchor: the `get_slot_pages`
declaration just above (same `((unit * int32) * int)` shape) and the KZG
`get_slot_page_proof` in `lib_dal_node_services/services.ml`.

### Step 2 — Handler in the ZODA node
`src/lib_zodal_node/rpc_server.ml`. Add `get_slot_page_proof_handler`, near-clone
of `get_slot_pages_handler` (same `Published_commitments.find` +
`Slot_cache.find` lookups), calling `Cryptobox.open_page entry.encoding
~page_index` and **returning the `page_proof`** instead of discarding it. Register
it in `directory` alongside `get_slot_pages`.

> **Divergence to book (permissive-scope limit, [zoda-agents.md](zoda-agents.md)
> §2).** The handler serves only from the **producer** cache
> (`rpc_server.ml:80-85`): a node that merely *received* the slot cannot serve its
> page proofs until reconstruction-from-lines serving is wired (step 13 /
> amplification). Sufficient for the producer-node case exercised by tests; must
> be named in the commit and revisited for a plain rollup operator's DAL node.

### Step 3 — ZODA client `get_slot_page_proof`
Faithful sibling of `src/lib_dal_node/dal_node_client.ml`: add
`dal_node_client.ml` exposing
`get_slot_page_proof : cctxt -> slot_id -> int -> Cryptobox.page_proof tzresult
Lwt.t` (ZODA crypto). The crypto-agnostic `get_slot_pages` call already reaches the
ZODA node through the existing KZG-typed client unchanged, so only the proof call
needs a ZODA-typed sibling.

> **Divergence from the plan-as-written (as built).** The client lives in a
> **new dedicated library** `tezos-zodal-node-client`
> (`src/lib_zodal_node_client/`), *not* inside `tezos-zodal-node-lib` as first
> sketched. Reason: `tezos-zodal-node-lib` links the ZODA gossipsub, whose
> `Internal_event` names (`section = ["dal"; "gs"]`, e.g. `dal_gs_heartbeat`) are
> a faithful sibling of — and therefore **collide with** — the KZG DAL gossipsub
> already linked into the rollup node. Linking the full node lib makes the rollup
> node abort at startup with a duplicate-event-registration `Invalid_argument`.
> The client needs only the RPC surface (services + crypto-zodal + rpc-http), so
> the dedicated lib links neither gossipsub nor p2p and sidesteps the clash
> without renaming the (deliberately KZG-mirrored) ZODA gossipsub events.

### Step 4 — Unstub the rollup node
`src/proto_alpha/lib_sc_rollup_node/refutation_game_helpers.ml`. Replace the
`return_none` stub with the KZG-anchor code, but via the **ZODA** client from step
3: `return_some (content, page_proof)`. The KZG anchor reads
`node_ctxt.dal_cctxt` directly; that field is the abstract *KZG* client type, so
here we build a ZODA cctxt from the same `node_ctxt.config.dal_node_endpoint`.
Add the `tezos-zodal-node-client` dependency (alpha-only, guarded by
`String.equal name_underscore "alpha"`) to the rollup node in
`manifest/product_octez.ml` (**not** the generated `dune`), then `make -C
manifest`. Leave it **unopened** so its `Dal_node_client` does not shadow the KZG
one already opened in that library.

**No encoding round-trip needed** — see the type chain below; `open_page`'s
`page_proof` *is* `Alpha_context.Dal.Page.proof`. Only condition: the rollup node
must link the same `tezos-crypto-zodal` crate the V17 environment binds `Dal_zodal`
to (guaranteed once the ZODA client/services dep is added). Confirmed by this
step's compilation.

### Step 5 — Verify ([zoda-agents.md](zoda-agents.md) §5)
1. `make -C manifest` (and `make -C manifest check` — but note `check` is a
   working-tree-**cleanliness** gate: it fails on the new untracked
   `src/lib_zodal_node_client/` + `opam/tezos-zodal-node-client.opam` until they
   are staged; that is not a generated-file mismatch).
2. Rebuild + refresh the repo-root binaries tezt uses: `octez-dal-node` (= ZODA
   node), `octez-smart-rollup-node`, `octez-node`, `octez-client`.
3. Unit tests: `dune runtest src/lib_crypto_zodal src/lib_zodal_node` + the
   `dal_*` / `sc_rollup_*` unit tests in
   `src/proto_alpha/lib_protocol/test/unit/`.
4. Integration: `dune exec tezt/tests/main.exe -- --file zodal.ml`. Target:
   `test_rollup_consumes_dal_page` — **extended** to exercise the producer proof
   path over the wire: after the page-reading assertion it drives the new
   `get_slot_page_proof` RPC against the producer node for two distinct pages and
   asserts the served proofs **differ** (a canned stub would return identical
   ones), so the handler is shown to compute a real per-page `open_page` proof
   and round-trip its wire encoding. The proof's **cryptographic validity** and
   the protocol **verifier** are already covered by unit tests
   (`test_cryptobox.ml` open/verify round-trip; `test_dal_slot_proof.ml`); the
   **full refutation game** (producer proof accepted by the on-chain verifier) is
   step 15, so this note does not add it.

Critical path: step 2 (handler returns the `open_page` proof) → step 1 (service) →
step 3 (client) → step 4 (rollup wiring + manifest dep).

---

## Appendix — type-identity check (de-risks step 4)

The producer proof flows into the protocol with **no conversion**, because the
type equality is transparent from outside the protocol:

| Link | File | Equality |
|---|---|---|
| `Alpha_context.Dal.Page.proof` | `alpha_context.mli:3220` | `= Dal_zodal.page_proof` (manifest, externally visible) |
| `Zodal_slot_repr.Page.proof` | `zodal_slot_repr.mli:220` | `= Dal_zodal.page_proof` |
| `Dal_zodal.page_proof` | `environment_V17.mli:134` | `= Tezos_crypto_zodal.Cryptobox.page_proof` |

Hence `Alpha_context.Dal.Page.proof = Tezos_crypto_zodal.Cryptobox.page_proof`,
which is exactly what `Cryptobox.open_page` returns. Cleaner than KZG, whose
equality routed through the `.Verifier` sub-module
(`Tezos_crypto_dal.Cryptobox.Verifier.page_proof`, `environment_V17.mli:122`);
ZODA uses the top-level type directly.
