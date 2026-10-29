# ZODA-based PQ DAL — Implementation Plan

> **Agent-facing working doc.** This is the detailed, component-level plan for
> implementing agents. Humans should read [HLP-pq-dal-zoda.md](HLP-pq-dal-zoda.md)
> — the milestone-level plan — instead; this file is free to be exhaustive and to
> reorganise as the work proceeds.

## Context

Today's Octez DAL crypto is a 1-D KZG design: each slot becomes one polynomial,
committed with a single BLS12-381 G1 point, Reed–Solomon-evaluated into shards,
each shard carrying an amortized KZG proof, plus KZG page proofs for rollup
refutation. It depends on an ~800 MB Zcash powers-of-tau SRS and on pairings,
so it is **not post-quantum**.

This plan migrates the DAL to **ZODA** (the paper's Appendix E "tensor
variation", as implemented by [`starkdal`](https://github.com/murbard/starkdal)):
each slot becomes an `n×n` data square, RS-encoded in both dimensions into an
extended square `Z = G·X̃·G'ᵀ` over the small **KoalaBear** field; the
commitment is **two Merkle roots** (rows and columns of `Z`) **+ two
extension-field proof vectors** `(u, u')`; rows/columns self-certify, so no
per-sample proof rides the wire; pages become Merkle inclusions of `X̃` cells.
No SRS, no pairings, hash-based ⇒ plausibly PQ.

**Goal (iteration 1):** reproduce *today's end-to-end DAL functionality*
(publish → disseminate → attest → rollup page proof) on a **standalone "shownet
for PQ"** built on `proto_alpha`, with no dual-scheme support and no on-chain
migration. **Non-goal:** data-availability *sampling* — but every data-model
and network choice keeps a whole row/column a first-class fetch unit so sampling
(iteration 2) is a natural extension, not a second rewrite.

The full design is settled in this directory (`design.md` §1–§5 is the
authority; `zoda-vs-current-dal.md` is the concept map; `new-dal-parameters.md`
§4–§5 holds the one remaining numeric decision). This plan sequences those
decisions into grounded code changes.

### Scope decisions (confirmed)

- **`starkdal` integration is in-scope:** vendor the crate under
  `src/rust_deps/`, build the OCaml FFI binding, and implement the additive
  **page-level row-tree** adaptation (design §2, §5).
- **Parameters `(n, ρ, cadence)` stay a gated sub-task** (Phase 2): the plan
  builds against *symbolic* runtime parameters and does not bake numbers in;
  the constrained optimisation of `new-dal-parameters.md` §4–§5 must conclude
  before the shownet launches.
- **Full end-to-end:** crypto lib + DAL node + protocol + rollup + tests.

### Cross-cutting principles

- **No fixed `number_of_shards` in types.** It becomes *derived* (`m = n/ρ` per
  dimension). Keep the line (row/column) a first-class, independently fetchable
  and verifiable unit (`new-dal-parameters.md` §5).
- **Prover/verifier split survives** even though there's no SRS: a verifier must
  never need the full square (`zoda-vs-current-dal.md` §1).
- **New library alongside the old, not a rewrite-in-place.** The ZODA crypto
  lands in a *new* sibling library `src/lib_crypto_zodal/`; `src/lib_crypto_dal/`
  (KZG) stays intact. This is not optional: frozen protocols' environments
  (V7–V16) bind `Dal.*` to `Tezos_crypto_dal.Cryptobox.Verifier.*` and the
  test/plugin libs depend on `octez_crypto_dal` for all protocols `>= 016`, so
  the KZG lib **cannot** be deleted. The switch to ZODA happens at the
  **protocol-environment V17 binding** (alpha-only) — see Phase 3 — so the two
  crypto stacks coexist in the tree with no runtime dual-scheme.
- **Each phase must compile — kept green by *additive seams*, not stubs.** The
  real `starkdal` backend is built first (Phases 0–1), so every later phase
  builds against real crypto; there is **no fake/stub backend**. What keeps the
  tree green at each step is additivity: the ZODA crypto is a *new* lib beside
  the KZG one, and the env gains a *new* `Dal_zodal` module beside the KZG `Dal`
  (Phase 3). The single env `Dal` signature is what the whole protocol compiles
  against, so reshaping it *in place* would break every consumer at once;
  consensus code is therefore never stubbed with `assert false`.
- **Generated files:** never hand-edit `dune`/`.opam`/CI files. Edit
  `manifest/product_octez.ml` then `make -C manifest` (per AGENTS.md).

### Replace vs. duplicate — and why duplication is the agent-safer default

The crypto-lib and env principles above are one instance of a broader choice:
*replace* DAL code in place, or *duplicate* it (ZODA modules beside KZG ones).
The decision differs by layer, and it tracks the **coupling type** — loose (RPC)
vs. tight (protocol-linked):

- **Node data plane → duplicate.** A sibling `src/lib_zodal_node/` +
  `octez-zodal-node` binary (reusing `octez_gossipsub`, `octez_p2p`, and
  `lib_crypto_zodal`) isolates cleanly and leaves `octez-dal-node` (KZG)
  untouched. The baker reaches it over RPC (`--dal-node-endpoint`), so for the
  testnet it just repoints at the ZODA node — no baker fork.
- **Rollup libraries → do *not* duplicate.** The smart-rollup node is an RPC
  client of the DAL node (`configuration.ml` `dal_node_endpoint`,
  `node_context_loader.ml`): it fetches slots as opaque `bytes list`, never
  reconstructs, never verifies page content, and its core doesn't even link
  `octez_crypto_dal`. Point it at the ZODA node and it runs unchanged (provided
  the RPC contract + page byte format hold). The *only* rollup-adjacent crypto
  code is the protocol refutation path (`sc_rollup_proof_repr`, `dal_slot_repr`
  `verify_page`) and the per-proto plugin (`proto_*/lib_sc_rollup_node`), which
  are retyped against ZODA's `page_proof` **in place** — part of the protocol
  change below, not a library fork.
- **Protocol → duplicate the substantially-changed *leaf* modules, rewire in
  place.** We can't fork the whole protocol (only one mutable `lib_protocol`,
  and a forked snapshot would be rebase-hostile), but we *can* add
  `Zodal_slot_repr` beside `Dal_slot_repr` etc. Both compile at once:
  `Dal_slot_repr → env Dal` (KZG), `Zodal_slot_repr → env Dal_zodal` (ZODA, the
  additive V17 binding of Phase 3). This **relocates** rather than removes the
  in-place edits: the thin wiring (`operation_repr`, `apply`, `alpha_context`,
  `services`, `constants_repr`) is still rewired from `Dal_*` to `Zodal_*`, and
  the KZG leaf goes dead-but-compiling (fine for unfrozen alpha). No
  dual-scheme: a single chain verifying both KZG and ZODA slots would need
  variant commitment/proof types and per-slot page sizes (kernels assume uniform
  `page_size` tiling) — explicitly out of scope.

**Why duplication is the agent-safer default.** The criterion that matters for an
agent is not fewest lines but *stay green at every step, with small verifiable
diffs and a reference oracle*:

- **Green-by-construction.** Additive files keep the build compiling while the
  new module is written and unit-tested in isolation; replacement works "in the
  red" across large hot files (`dal_slot_repr.ml`, `apply.ml`) with cascading
  type errors until every edit lands — exactly where an agent drops a match case
  or alters an unrelated path.
- **Oracle + template.** The KZG module is a correct reference to copy from and
  diff against; producing a parallel is lower-risk than surgically mutating a
  ~1.4k-line module. New files also review cleanly and roll back by deletion.
- **The catch (the real duplication risk for an agent):** incomplete/inconsistent
  **rewiring** — a missed reference yields a mixed KZG/ZODA path that typechecks
  but is wrong — and **copy drift**. Mitigation is agent-friendly: do the cutover
  as a *separate, mechanical, greppable commit* (`grep` every `Dal_slot_repr`
  reference, flip atomically, confirm the KZG leaf is now unreferenced).
- **Leaf-vs-wiring rule (don't duplicate blindly):** duplicate modules whose
  delta is *large*; edit in place modules whose delta is *trivial* — a
  near-identical copy hides the real change from git history and is a rebase
  liability. Duplicate where the delta is big, edit where it's small.

---

## Phase 0 — `starkdal` Rust crate: vendor, bind, adapt

**Why first:** the whole stack sits on the ZODA primitives. Model the binding
on the existing thin-crate pattern in `src/rust_deps/rust_igd_next/`
(`ocaml-rs` macros `#[ocaml::func]`/`#[ocaml::sig]`, `build.rs` →
`ocaml-build::Sigs`, generated `ocaml-api/*_gen.mli`), declared in
`manifest/product_octez.ml` next to `octez_rust_igd_next` (lines ~584–593) and
linked through `octez_rust_deps` (lines ~535–582).

1. **Vendor the `zoda` crate (two-crate split, mirroring vendored Wasmer).**
   "Vendor" = copy upstream source into the tree as a committed snapshot, built
   as a Cargo **path** dependency — the established Octez pattern
   (`src/rust_deps/wasmer-3.3.0/` is a full in-tree copy of upstream Wasmer; the
   repo has *no* git deps, only path-vendored or crates.io-pinned). Split into:
   - `src/rust_deps/starkdal/` — the vendored `zoda` crate source plus the
     minimal leanVM field crates it needs (see below); path crates, ours to
     modify;
   - `src/rust_deps/rust_starkdal/` — the thin `ocaml-rs` binding we write
     (lib.rs + `ocaml-api/`), depending on the vendored crate by path.

   **Vendor the field closure too — not just `zoda`.** A source check
   contradicts the tempting "field stays a crates.io dep": `zoda` (upstream
   package `zoda-bench`) gets its field types from the **in-repo leanVM
   `backend` crate** (`pub use backend::*`), not crates.io. `KoalaBear` comes
   from leanVM's own fork of `p3-monty-31`, and the **degree-5 quintic extension
   `E`** (`|E| = p⁵`, fixed in §5) is a **leanVM-bespoke type** — stock crates.io
   Plonky3 ships only degree-4/8 binomial extensions for KoalaBear, so `E` is
   unavailable there and is tightly coupled to leanVM's `field` fork. The
   self-contained closure to vendor is therefore `zoda` + leanVM's `koala-bear`
   + `field` + `utils` (~13k LOC), flattening their leanVM workspace
   inheritance. `concrete-ntt` (FFT-RS) and `blake3` remain ordinary
   version-pinned crates.io deps (the `rust_igd_next` → `igd-next` pattern). Add
   the binding crate to the workspace `Cargo.toml` and the `octez_rust_deps`
   aggregator `src/lib.rs`.

   **Provenance discipline (so re-vendoring stays tractable):** land the upstream
   snapshot as **one verbatim import commit** recording the source repo + exact
   commit SHA (`VENDORED.md`), keep starkdal's license headers, and put every
   local change (step 2) in *separate* follow-up commits — so the
   delta-from-upstream is always visible. Vendored code is typically excluded
   from the repo's lint/format gates.
2. **Page-level row-tree adaptation (design §2 "⚠️ Merkle leaf granularity", §5
   "Adaptation needed"):** `starkdal` commits one whole line per Merkle leaf
   (flat tree over `m` row-hashes) — ideal for sampling but cannot open a
   sub-row page. Add an *additive* nested layout: per-row inner Merkle tree whose
   **leaves are whole pages** (one leaf per aligned `cells_per_page` block),
   `row_root` = root over the `m` per-row roots. Same `row_root` semantics; a
   full-row open is still one path, and a page is one inner leaf + an in-row path
   (`O(log m')`) + a row-to-`Z` path (`O(log m)`). Cell-level leaves were
   rejected — they make the Merkle commit the dominant `O(n²)` cost of `encode`
   (infeasible at GB-class squares) and buy nothing, since the page is the
   protocol's opening unit. Leave the flat-tree path available for the future
   sampling fetch. Keep this as isolated patch commits on the vendored crate (per
   step 1) — possibly upstreamable to `starkdal` later so we eventually track a
   release rather than a fork.
3. Expose a narrow C-ABI surface via `ocaml-rs`, shaped to feed Phase 1:
   `encode` (→ `Z`, `row_root`, `col_root`, `u`, `u'`), `extract_row`/
   `extract_col` (+ Merkle path), `verify_line`, `open_cells`/`verify_cells`
   (page openings against `row_root`), `reconstruct_from_lines`, and the FS
   `expand(H(row_root ‖ col_root))` helper.
4. Add the manifest stanza for `octez_rust_starkdal` (generated OCaml API dir),
   regenerate with `make -C manifest`, confirm `cargo build` + `dune build`.

**Files:** `src/rust_deps/starkdal/**` (vendored crate + `VENDORED.md`),
`src/rust_deps/rust_starkdal/{Cargo.toml,build.rs,src/lib.rs,ocaml-api/}`,
`src/rust_deps/{Cargo.toml,src/lib.rs}`, `manifest/product_octez.ml`.

### Where the page-level tree lives — all roads lead to `starkdal`

The page-level row tree is built and verified by **one implementation**:
`starkdal` (Rust). Both the node and the protocol reach it through OCaml
bindings — the protocol transitively, through the environment `Dal` binding,
exactly as today's KZG `Dal.verify_page` reaches `blst`.

| Operation | Home | Reached via |
|---|---|---|
| Build the nested tree, compute `row_root`, **produce** page proofs (page leaf + in-row path + row-to-`Z` path) | **`starkdal` (Rust)** | encoder; the additive tree-builder change (design §5) |
| **Node-side** open/verify (serving, gossip validation) | **`lib_crypto_zodal.Cryptobox`** | direct FFI to `starkdal` |
| **Protocol** page-proof verification (rollup refutation) | **env `Dal_zodal.verify_page`** → `Cryptobox.Verifier` → `starkdal` FFI | the environment binding (Phase 3, Phase 6) |

This follows the **KZG precedent**: a pre-built verifier exposed through the
environment `Dal` module, backed by the crypto lib. Because verification is
`starkdal`'s own code (not a re-implementation), there is **no second
Merkle-walk to keep byte-compatible** and **no new hash primitive in the
environment** — the protocol never hashes; `verify_page` does the BLAKE3
internally. (Consequence accepted by design: `starkdal` enters the consensus
verification path of every validating node — the same kind of dependency as
`blst` today. Feature-gate `starkdal` so a verify-only build doesn't pull the
prover's NTT/encoding code, preserving the prover/verifier split at the crate
level.)

**Rejected alternative — protocol re-implements the Merkle walk in OCaml**
(borrowing only a `Blake3` hash from the environment). More auditable in
principle, but it adds a permanent BLAKE3 primitive to the environment, a second
implementation, a mandatory byte-for-byte conformance test, and forces us to
replicate `starkdal`'s exact node-hashing convention (plain `BLAKE3(tag ‖ l ‖ r)`
vs. BLAKE3 keyed/tree mode — a real trap if it's the latter). The chosen
FFI-backed approach moots all of that.

---

## Phase 1 — New `cryptobox` over ZODA (new lib `src/lib_crypto_zodal/`)

**Why:** every consumer talks to `Cryptobox`. Create a *new* sibling library
`src/lib_crypto_zodal/` (internal name `tezos_crypto_zodal`, library
`octez_crypto_zodal`) exposing a `Cryptobox` module — **leave
`src/lib_crypto_dal/` (KZG) untouched** so frozen protocols keep building. Mirror
the *module name and rough shape* of today's `cryptobox.mli` (so consumers port
with minimal churn), but swap the type vocabulary from 1-D/KZG to 2-D/tensor
(`zoda-vs-current-dal.md` §1 correspondence table). There is no SRS to delete —
the new lib simply never has one; the old lib keeps its `srs.ml`/`zcash_srs.ml`.

1. New `cryptobox.mli` API in `src/lib_crypto_zodal/cryptobox.mli`:
   - `type parameters` — drop `number_of_shards`; keep `slot_size`,
     `page_size`, add `redundancy_factor` (= `1/ρ` per dimension) and derive
     `n`, `m` internally. `number_of_shards`-style values become *derived*
     accessors, never stored constants.
   - `type commitment = Merkle.root` (the `row_root`; design §1
     `Commitment.t`).
   - `type publication_commitment = { row : commitment; col_root : Merkle.root;
     proof_digest : Hash.t }` (design §1 `Publication_commitment`).
   - `type proof_vectors = { u : EF_vector.t; u' : EF_vector.t }`.
   - `type line_kind = Row | Col`, `type line` (cells + Merkle path),
     `type cell`, `type page`, `type page_proof` (in-row + row-to-`Z` paths).
   - Functions: `matrix_from_slot` / `slot_from_matrix` (these own the
     **byte → field-element packing**: data capacity is `< 31` bits per
     KoalaBear cell — `2³⁰ < p < 2³¹`, so e.g. 30-bit packing — and the
     pair must be mutually inverse on padded slots; follow whatever packing
     `starkdal` uses rather than inventing one), `encode`
     (→ `Z` handle + `publication_commitment` + `proof_vectors`),
     `extract_line ~kind ~index`, `verify_line` (Merkle path + proof-vector
     consistency under re-derived `(r̄,r̄')`; **no** RS-codeword or
     intersection checks — omitted by design, test-only invariants; primer
     "Sampling soundness" ⚠️),
     `reconstruct_from_lines`, `open_page` / `verify_page` (cell Merkle
     inclusion against `row_root`, **no** codeword check — design §2),
     `verify_publication_commitment` (structural only — design §1 "No on-chain
     validity check at publish"), `proof_digest`/`check_proof_digest`.
   - Keep a **`Verifier`** sub-signature (no `Z`, no proof vectors needed for
     `verify_page`); this is what the env `Dal_zodal` (Phase 3) restricts to.
   - **No SRS:** the prover/verifier split stays (a verifier needs no full
     square) but neither side loads anything — there is no `srs`/`zcash_srs`/
     `trusted_setup` in this lib at all.
2. `cryptobox.ml` is a thin OCaml shim over `octez_rust_starkdal` (Phase 0)
   + data-encoding for the new wire types.
3. New `src/lib_crypto_zodal/dal_config/` (`tezos_crypto_zodal_dal_config`):
   `parameters` record without `number_of_shards`, with `redundancy_factor`
   semantics; its own `parameters_encoding`. (Don't reuse the KZG
   `octez_dal_config` — its shape differs and it's shared with frozen protos.)
4. Manifest: add `octez_crypto_zodal` (+ its `dal_config` sub-lib and test
   stanza) depending on `octez_rust_starkdal`, **not** on `octez_kzg` /
   `octez_bls12_381_polynomial`. Leave the existing `octez_crypto_dal` stanza
   alone. `make -C manifest`.

**Files (all new):** `src/lib_crypto_zodal/cryptobox.{ml,mli}`,
`src/lib_crypto_zodal/dal_config/dal_config.{ml,mli}`,
`src/lib_crypto_zodal/test/`, `manifest/product_octez.ml` (additive).
**Untouched:** the whole of `src/lib_crypto_dal/`.

---

## Phase 2 — Parameter selection (gated sub-task; no code freeze)

**Why deferred but tracked:** `new-dal-parameters.md` §4–§5 frames this as a
constrained optimisation (maximise sustained `D/T` inside per-profile hardware
envelopes; binding constraint = observer reconstruct-RAM `∝ D`), not a single
trade. Code in all other phases reads these as **runtime/protocol parameters**,
so this can conclude in parallel and land as a parameter file, not a rewrite.

- Deliverable: chosen `(n, ρ, cadence)` + `number_of_slots` + thresholds
  `(T_row, T_col)`, respecting: `n` a power of two ≥ 32 (`concrete-ntt`);
  page constraints (multiple of `b=4`, `cells_per_page | n'`,
  `page + proof + skip-list path ≤ 32 KiB` — design §2); rate-½ default with
  `T_row=T_col ≈ 80%` margin (design §3).
- Lands in `src/proto_alpha/lib_parameters/default_parameters.ml` and the
  shownet network config (Phase 8b). Until decided, use placeholder values
  flagged `(* SHOWNET-TBD *)`.

---

## Phase 3 — Protocol environment V17: add the ZODA `Dal_zodal` seam

`proto_alpha` (the shownet protocol) uses environment **V17**
(`TEZOS_PROTOCOL: expected_env_version: 17`; `dune` → `V17.Make`). V17 is the
alpha-only dev environment — frozen protocols are on ≤ V16 — so it can change
freely without disturbing them. This phase establishes the V17 seam through
which the protocol will switch from KZG to ZODA.

**Add, don't reshape — `Dal_zodal` beside `Dal`.** The env exposes a *single*
`Dal` signature that the *whole* protocol compiles against (`dal_slot_repr`,
`dal_operations_repr`, `dal_errors_repr`, `validate`, `alpha_context`, …).
Reshaping that signature *in place* — dropping `share`/`shard`/`commitment_proof`
etc. — would break **every** one of those consumers in a single step, i.e. it
would pull all of the M2/M4/M5 protocol work into M1; the env change cannot be a
standalone, compilable increment. So instead this phase is **purely additive**:
add a new `Dal_zodal` env module *alongside* the untouched KZG `Dal`. The
protocol does not use `Dal_zodal` yet; nothing breaks, and no consensus code is
stubbed.

`Dal_zodal` binds to `Tezos_crypto_zodal.Cryptobox` and its `sigs/v17/`
signature restricts it to the **verifier-side surface**:

- types: `commitment = row_root` + `Commitment`; the commitment-split types
  `col_root`, `proof_digest`, `publication_commitment`; ZODA `parameters`;
  `page`, `page_proof` (cell + two Merkle paths);
- the **pre-built verifier** `verify_page` (Merkle inclusion against `row_root`)
  and the structural `verify_publication_commitment` (design §1 "no on-chain
  encoding check at publish"), backed by `Cryptobox` → `starkdal` FFI — the KZG
  precedent (cf. KZG's `Dal.verify_page`/`verify_commitment`, which bottom out in
  `blst`);
- **no** KZG-only vocabulary (`verify_shard`, `verify_commitment`-as-degree-proof,
  `share`/`shard`, SRS). The attestation proximity test runs in the DAL node
  off-chain (design §3), not in-protocol, so it is **not** part of the env.

The protocol is then migrated onto `Dal_zodal` incrementally — publish at
Phase 4 (M2), attestation accounting at Phase 5 (M4), refutation page proofs at
Phase 6 (M5) — each a working, green slice. Only once every consumer is on
`Dal_zodal` is the legacy KZG `Dal` removed from `proto_alpha`'s env and
`Dal_zodal` renamed to `Dal` (the **M6 launch cutover** — mechanical). Frozen
protocols keep their KZG `Dal` via V16 and below throughout — this is what lets
the two stacks coexist.

**No new hash primitive in the environment.** Exposing `verify_page` as a
pre-built verifier means the protocol never hashes Merkle nodes itself —
`starkdal` does the BLAKE3 internally behind the FFI. So, unlike an earlier draft
of this plan, **no `Blake3` functor / `Raw_hashes.blake3` is added** to the
environment; Blake2B stays for the skip list (design §1) and the environment
gains no permanent hash primitive. (See Phase 0 "Where the page-level tree
lives" for the rejected protocol-side-walk alternative and why this is simpler.)

**Files:** `src/lib_protocol_environment/sigs/v17/dal_zodal.mli` (new),
`sigs/v17.in.ml` (one `[%sig …]` line; `v17.ml` is regenerated by `dune build`),
`environment_V17.ml` **and** `environment_V17.mli` (both carry the `module type
T` constraint chain — the `Dal_zodal` type equalities and the binding go in
both), `manifest/product_octez.ml` (env dep on `octez_crypto_zodal`).

**Note:** `Dal_zodal` pulls `starkdal` into the consensus verification path (the
foreign archive carrying the FFI symbols is already linked via the riscv/wasm
deps, so it is an OCaml-level dep) — flag for audit review in the MR description
(AGENTS.md "Protocol modifications → ask").

---

## Phase 4 — Protocol slot representation (`dal_slot_repr.{ml,mli}`)

**Why:** the on-chain commitment type, the slot header, the page concept, and
the skip-list content all change shape (design §1, §2; concept map §5).

1. **Commitment split (design §1 "a typed split"):**
   - `Commitment.t = Merkle.root` (the `row_root`, 32 B) — the slot's
     *persistent* identity; this is what `Header`, skip-list cells, and the
     rollup `Dal_page_proof` carry.
   - `Publication_commitment.t = { row : Commitment.t; col_root : Merkle.root;
     proof_digest : Hash.t }` — on-chain only during the attestation window.
   - The type system enforces durable code can only obtain `Commitment.t`, so it
     cannot depend on `col_root`/proof vectors that no longer exist
     post-attestation.
2. **`Header.verify_commitment` becomes structural** (design §1 "No on-chain
   validity check at publish"): parses as two roots + a digest; real encoding
   correctness moves to attestation (Phase 5). Update `dal_slot_repr.ml:130`
   region.
3. **`Page` → cell chunk + `page_proof` = Merkle inclusion** against `row_root`
   (design §2): page = contiguous `X̃` cells from a data row; proof = in-row
   path + row-to-`Z` path; verifier calls the new `Cryptobox.verify_page` (no
   pairing). Rewrite `check_page_proof` (`dal_slot_repr.ml:1465` region) and the
   `Page.proof` type/encoding.
4. **`History` skip-list content** keeps Blake2B hashing but its `Published`
   payload changes from `attested_shards/total_shards` to the 2-D accounting
   from Phase 5 (`attested_rows/attested_cols`-style). `valid_proof` /
   `produce_proof` / `verify_proof` reuse the same skip-list inclusion machinery
   but the embedded page check is the new Merkle one.

**Files:** `src/proto_alpha/lib_protocol/dal_slot_repr.{ml,mli}` (Commitment,
Commitment_proof→removed/repurposed, Header, Page, Shard_with_proof→Line check,
History).

---

## Phase 5 — Operations & attestation accounting

1. **`Publish_commitment`** (`dal_operations_repr.{ml,mli}`): payload carries the
   full `Publication_commitment.t` (row_root, col_root, proof_digest) instead of
   `{commitment; commitment_proof}`. Protocol verification becomes the
   structural check (design §1). Update encoding (`obj3` region,
   `dal_operations_repr.ml:33`).
2. **Attestation predicate (design §3):** two bits per slot per attester —
   `row_bit` (all assigned rows verified) and `col_bit` (all assigned columns
   verified), set **independently**. Update `dal_attestations_repr.{ml,mli}`:
   bitset width per slot doubles; `Accountability.attestation_status` tracks
   `attested_rows`/`attested_cols` against `m`/`m'`.
3. **Split per-dimension threshold (design §3), stake-weighted:**
   `slot_available ⇔ Σ_{row-attesters} σ_a ≥ T_row·Σσ AND Σ_{col-attesters} σ_a ≥ T_col·Σσ`
   — each attester counts at its committee **stake** `σ_a` (not its covered-line
   count), `Σσ` the total committee stake; a combined ratio is rejected (closes the
   90%-rows/10%-cols gap). Defaults rate ½, `T_row=T_col=80%`. **Implemented:**
   `Accountability.stake_sum` / `stake_threshold_reached` (over `Z`), stake fed from
   `Delegate_sampler.stake_info` via `dal_slot_storage.ml`; see
   [availability-accounting.md](availability-accounting.md) "Migrating the
   implementation to the stake-sum". Replaced the unsound distinct-union tally
   (`covered_count`).
4. **Trap mechanism → trap rows/columns (design §3):** same predicate as
   today's trap shards (`src/lib_crypto_dal/trap.ml`), lines substituted for
   shards — `hash(pkh ‖ line) ≤ traps_fraction · 2^|hash|` (the serialized `line`
   in the preimage is slot- and position-bound
   `row_root ‖ col_root ‖ kind ‖ index ‖ cells`, see design §3 "Trap
   mechanism"); denounced via the same `Dal_entrapment_evidence` path.
5. **Encoding-correctness now lives at attestation** — note in the MR that the
   quorum + slashing path carries more weight than today (design §3 final note).

**Files:** `dal_operations_repr.{ml,mli}`, `dal_attestations_repr.{ml,mli}`,
`constants_parametric_repr.ml` (cryptobox_parameters shape, thresholds).

---

## Phase 6 — Rollup refutation page proof

**Why:** `Dal_page_proof` must verify a ZODA cell opening against `row_root`
instead of a KZG `verify_page` (concept map §4; design §2). Conceptually
simpler (Merkle + hash, no pairing). The check is the **environment's
`Dal_zodal.verify_page`** (Phase 3), backed by `starkdal` over FFI — the same shape as
today's KZG `verify_page`, so the protocol code is a one-line call with no
Merkle-walk logic of its own.

1. `sc_rollup_proof_repr.{ml,mli}`: the `Dal_page_proof of { page_id; proof }`
   variant's `proof` becomes the new `Dal_slot_repr.History.proof` whose
   embedded page check is the Merkle inclusion. `Dal_parameters_proof` reveal
   carries the new `parameters` shape.
2. `page_id_is_valid` / `verify` / produce paths
   (`sc_rollup_proof_repr.ml:290–361` region) call the new
   `Dal_slot_repr.History.verify_proof`/`produce_proof`.
3. Page size remains a runtime `Dal.parameters` field read by kernels via the
   `Dal_parameters_proof` reveal — no baked-in constant; default ≈ 4 KiB
   (design §2 "Kernel impact").

**Files:** `sc_rollup_proof_repr.{ml,mli}`, plus the `constants.ml`
DAL-parameter structural checks (page-size constraints, design §2).

---

## Phase 7 — DAL node (`src/lib_dal_node/`)

**Dependency switch:** repoint the DAL-node libraries (`octez_dal_node_lib`,
`octez_dal_node_services`, gossipsub) from `octez_crypto_dal` to
`octez_crypto_zodal` in `manifest/product_octez.ml` (these are shell code, built
once for the shownet — no per-protocol gating needed). Then adapt each
`Cryptobox` consumer from shard-world to line-world:

1. **`slot_production.ml`** — `produce_commitment_and_proof` becomes
   "encode → `publication_commitment` + `proof_vectors`"; emits the
   `Publish_commitment` (roots + digest) and hands `(u,u')` to gossip (Phase 8).
2. **`slot_manager.ml`** — `polynomial_from_slot`/`commit`/`shards_from_polynomial`/
   `prove_shards` → `matrix_from_slot`/`encode`/`extract_line`;
   `polynomial_from_shards` → `reconstruct_from_lines`; `verify_commitment` →
   structural + (at attestation) proximity test. Page serving uses
   `open_page`.
3. **`amplificator.ml`** — reconstruct from ≈ half the lines of one dimension,
   re-encode, re-disseminate missing rows/columns (replaces shard re-proving).
4. **`message_validation.ml`** — replace `verify_shard`/`verify_shard_multi`
   with: a `Line` checks its cells against `row_root`/`col_root` via Merkle
   path; a `Proof_vecs` checks `H(u‖u') == proof_digest` (design §4 "Message
   validation"). Self-validating against the on-chain `Publication_commitment`;
   drop messages for unpublished slots.
5. **`store.ml`** — persist lines (rows/cols of `Z`) keyed by
   `(slot_id, kind, index)` instead of shards-by-index; persist per-slot
   `(u,u')` for the attestation window; skip-list cells keep `Commitment.t =
   row_root`. The KVS `get_file_layout` sizes by line length (`m·b`) not
   `encoded_share_size`.

**Files:** `src/lib_dal_node/{slot_production,slot_manager,amplificator,message_validation,store}.{ml,mli}`,
plus the RPC `services.ml` page/line endpoints.

---

## Phase 8 — Gossipsub data model + shownet config

### 8a. Data model (`src/lib_dal_node_services/types.mli`, design §4)

1. **Topic key drops `pkh`:** `Topic = { slot_index; kind : line_kind; index }`
   for lines, plus a `{ slot_index }`-only topic for the proof vectors. (`index`
   is a bucket index when bucketing is enabled — derived from slot size, default
   `B = 1`; design §4 "Topic count & bucketing".)
2. **Message_id** drops `pkh` and gains a `content : content_id` field, where
   `content_id = Line_id of { kind : line_kind; index : int } | Proof_vecs_id`,
   replacing the flat `shard_index`.
3. **Message** becomes
   `Line of { kind; cells; merkle_path } | Proof_vecs of { u; u' }`
   (replacing `{ share; shard_proof }`).
4. **Symmetric committee assignment (design §4):** committee outputs one index
   set `S_pkh ⊆ {1..m}` per delegate per slot, used as *both* row and column
   index set (square data, `m=m'`); it now drives *topic subscription*, not topic
   identity. This protocol-driven `S_pkh` is what **closes the step-8
   fixed-subscription security debt** (HLP steps 8→9): until it lands, subscription
   is fixed/deterministic, and a *knowable* assignment lets a coalition concentrate
   on a topic and beat the `f^k` availability bound — so the assignment must be
   unpredictable and fixed only *after* publication.
5. **Proof-vector dissemination:** producer publishes the single `Proof_vecs`
   message to the slot's **`{ slot_index }`-only topic** (slot-global object);
   every attester of the slot subscribes to it.
   `message_validation` no longer checks "index assigned to `pkh`" — a line is
   valid on its topic iff it is the committed line (root membership).
6. Update `proto_parameters.cryptobox_parameters` shape; update the gossipsub
   `Config`/`Validate_message_hook` wiring in `src/lib_dal_node/gossipsub/` to
   the new `Message`/`Message_id` types.

### 8b. Shownet network (independent of mainnet/master)

- Add a `blockchain_network` entry (`src/lib_node_config/config_file.ml`,
  `builtin_blockchain_networks`) for the PQ shownet on `proto_alpha`, carrying
  the Phase-2 DAL parameters in `dal_config` + genesis params. No dual-scheme,
  no migration code (README "Deployment").

---

## Phase 9 — Tests

Rewrite the DAL test surface (concept map blast-radius table):

- **Crypto unit** `src/lib_crypto_zodal/test/` (new; the existing
  `src/lib_crypto_dal/test/` stays for KZG): QCheck
  round-trips for `encode`/`verify_line`/`reconstruct_from_lines`/
  `open_page`/`verify_page`; proof-vector consistency; **encode invariants**
  (every line an RS codeword, all crossings agree — the checks omitted from
  the verifier live here, catching NTT/packing bugs); malformed-`Z` rejection
  (the Appendix E sampling-soundness bound, primer). `test_trap.ml` →
  trap-line detection.
- **Protocol unit** `test/unit/test_dal_slot_proof.ml`: page proof =
  Merkle-inclusion against `row_root` (pre/post/refutation); attestation
  2-bit + split-threshold logic (`test_dal_attestations_repr.ml`); skip-list
  ordering unchanged.
- **Prover→verifier roundtrip:** a page proof produced by `starkdal` (via the
  node) must verify through the protocol's `Dal_zodal.verify_page` path. Since prover
  and verifier are the *same* `starkdal` code (no second OCaml implementation),
  this is an ordinary roundtrip, not a cross-language byte-compat test — but it
  must run through the full env-`Dal` binding to catch FFI/encoding seams.
- **Tezt** `tezt/tests/dal*.ml`: publish → disseminate (line gossip) → attest
  (2 bits) → rollup page proof, on the shownet; `dal_amplification.ml`,
  `dal_p2p.ml`, `dal_attestation.ml`, `dal_node_tests.ml` adapted to lines.

---

## Phase 10 — Repair / cell-exchange (WIP, under validation)

> ⚠️ Decided *shape* from the pull-protocol spike, not yet detail-reviewed and
> not yet sized into the milestone estimates. See design §6 "Repair transport"
> and [pull-protocol-spike/recommendation.md](pull-protocol-spike/recommendation.md).

Per-line repair: every node rebuilds a missing *assigned* line from the
orthogonal dimension's cells and rebroadcasts it on its topic (design §6). The
net-new pieces:

1. **Page-level column trees** — extend Phase 0's page-level *row*-tree work to
   the **column** trees, so a page proves against `col_root` (`starkdal`).
2. **Req/resp transport arm** (D4) — `Request_*`/`Response_*` on the DAL transport
   via the `'msg` wrapper `Gossip | Dal_pull`, encoding tags (no version-compat —
   new network), and an inbound demux that serves requests from the store and
   routes responses to the scheduler (`src/lib_gossipsub/`,
   `src/lib_dal_node/gossipsub/`).
3. **Fetch scheduler** (D3 = **bespoke**, decided 2026-06-05 by prototype): a
   purpose-built per-cell fetcher (~340 sloc in the prototype), key = a **cell**,
   custodian-targeted from the D2 set, "any `n` of `m`" over-request + cancel,
   per-peer timeout / cooldown / drop-liar, concurrent-dedup, read-through from
   store. Mirrors `shrex_getter`; **no `lib_requester` dependency**.
4. **Repair logic** — detect a missing assigned line, issue `n` cell fetches,
   decode + verify the line, rebroadcast — **random-delayed** to avoid a
   thundering herd.
5. **Rate-limiting / DoS** — withhold-don't-error + two-level token bucket +
   per-request memory reservation (net-new; `lib_p2p` has none).

**Files:** `src/rust_deps/starkdal/` (column-tree leaves), `src/lib_gossipsub/`
+ `src/lib_dal_node/gossipsub/` (transport arm), `src/lib_dal_node/` (requester
adapter + repair logic), `manifest/product_octez.ml`.

### Sizing (per item)

All of D1/D2/D3/D4 are settled and there is no iterative decoder, so MR is now
estimable. Effort is **review-bound** (same model as M1–M6: an agent writes each
item in hours, a human reviews; wall-clock is dominated by review/iteration).
MR is **node + crypto-lib only — no protocol/consensus changes** (repair is
shell-side), so review is lighter than the M2/M4/M5 protocol milestones.

| # | Item | Area | Effort | Notes |
|---|---|---|---|---|
| 1 | Cell-level **column** trees | `starkdal` (Rust) | **1w** | additive/symmetric to the M1 row-tree builder |
| 2 | Req/resp **transport arm** (`'msg` wrapper + encoding + demux + request-server) | DAL transport | **2w** | heaviest — net-new transport surface, networking review |
| 3 | **Bespoke fetch engine** | `lib_dal_node` | **1.5w** | ~340-sloc prototype → productionise (`.mli`, error-monad, edges) |
| 4 | **Custodian discovery** (D2 wiring) | `lib_dal_node` | **0.5w** | `column c → topic {…, Col_of_Z, π⁻¹(c)}` subscribers via `peers_per_topic_map` (topic-direct, no pkh step); connect-fallback |
| 5 | **Per-line repair logic** | `lib_dal_node` | **1w** | trigger + engine + decode/verify + rebroadcast + random-delay |
| 6 | **Rate-limiting / DoS** | DAL transport | **1w** | per-peer + global token bucket, memory reservation, withhold-don't-error |
| 7 | **Tests** | unit + tezt | **1w** | engine unit (prototyped) + a "kill a line's holders → repair heals" tezt |

**Total ≈ 8 engineer-weeks.** Parallelism: items **1 ∥ 2 ∥ 3** are independent
(Rust / transport / standalone module); **4–6** integrate on top; **7** runs
continuously. With 2 engineers the **critical path ≈ 4–5 weeks** (transport arm
→ repair logic → tests, with the engine landing in parallel). Depends on M1
(cryptobox) and M3 (line gossip + store) being in place. Remains
an **additional workstream, off the ≈10-week M1–M6 critical path**; a detail
review of the shape is still pending.

---

## Two views: components vs. delivery slices

The Phases above decompose the work **by component** — a blast-radius map of
*what changes where*, good for scoping and for parallelizing across people who
own different parts. They are **not** a delivery order: a single feature (the
commitment split, say) spans several phases at once.

Deliver instead in **vertical capability slices**, each cutting through the
component-phases but ending in a compilable, demoable increment.

**The HLP (`HLP-pq-dal-zoda.md`) is the authoritative sequencing, and it is now a
flat sequence of thin steps** — steps **1–15** (in scope) plus **16–19**
(off-scope extensions), each named by the user-facing capability it unlocks. The
**M1–M6 milestones below are a coarser grouping of those steps** — a batching for
the ≈10-week critical-path estimate and for review, **not a separate plan**. The
HLP and this doc were re-keyed when the HLP moved to the flat-step form; the table
below is the crosswalk that binds the three views. **The code comments and recent
commits track the HLP _step_ numbers** (e.g. `step 6 - part c`); the **Phase**
numbers are the component blast-radius map; the **M**-numbers survive in older
code comments (e.g. `M3 step 6a`, `M4 (Phase 5)`) and are kept here so those stay
legible.

| Milestone (slice) | HLP steps | Capability / demo | Component-phases |
|---|---|---|---|
| **M1 Foundation** | 1–3 | type vocabulary + crypto seam (incl. the commitment split, defined once as a type) | 0, 1 (iface), 3 (additive `Dal_zodal` seam) |
| **M2 Publish** | 4–5 | two-root+digest header on L1; **step 5 is the mechanical `Dal_*→Zodal_*` cutover** (its own named step in the HLP). The M2 demo also stood up a *thin* node inject path; step 6 builds it out. | 4 (Commitment/Header/op), 7 (slot_production); the cutover spans the storage/rollup layers (see Verification) |
| **M3 Disseminate** | 6–9 | node encode + inject + `(u,u')` (6), lines on their topics + store (7), `verify_line` (8 — **fixed subscription = explicit security debt**), protocol-driven subscription (9 — **closes the debt**); **`encode` wired into the node hot path (de-risk: real crypto at volume)** | 1 (encode/line), 7 (manager/store/message_validation), 8 (gossip + committee) |
| **M4 Attest** | 10–12 | slot reaches "available" (10); honest baker with a trap line abstains (11); denounce a trap-attester (12) | 5 (attestation/traps), 4 (History accounting) |
| *(branch off step 8)* | 13 | **amplification** — observer rebuilds the square and re-publishes missing lines; **independent of the attest chain** | 7 (amplificator) |
| **M5 Refute** | 14–15 | `open_page`/`verify_page` against `row_root` (14); `Dal_page_proof` accepted in a refutation game (15) — parity with today's DAL | 6, 4 (Page/History proof), 1 (open/verify_page) |
| **M6 Launch** | — *(cross-cutting)* | params + shownet network + full test/perf pass; full publish→attest→refute on the shownet | 2 (params), 8b (network), 9 (tests + perf) |
| **MR Repair** (≈8 eng-wk · ~4–5w wall-clock) | 16–18 | per-line repair: a missing line rebuilt from orthogonal cells + rebroadcast (targeted peer-pull) — *additional workstream, off the M1–M6 critical path* | 10, 0 (page-level column trees) |
| *(iteration 2)* | 19 | light-client sampling readiness (no schema change) | — |

> **Sequencing-level framings live in the HLP, not here.** Three things the HLP
> carries that this component view deliberately does *not* duplicate: the **day-1
> stub ledger** (every DAL-touching protocol surface is `NotYetImplemented` from
> the first network, each step removing one named stub), the **step-8
> fixed-subscription security debt** (a knowable subscription lets a coalition
> stack a topic and beat the `f^k` availability bound; closed at step 9), and the
> **day-1 hard constraint** that the gossip `topic_nb` is abstract and never
> re-keyed. See the HLP "Hard constraints", the day-1 stub note, and steps 8–9.

Component-level dependency/parallelism within and across slices:

```
Phase 0 (starkdal) ──► Phase 1 (new lib_crypto_zodal)
Phase 2 (params) ────────────┐         │
                             │         ├─► Phase 3 (env V17: add Dal_zodal seam)
                             │         │        │
                             │         │        └─► Phase 4 (slot_repr) ─► Phase 5 (ops/attest) ─► Phase 6 (rollup)
                             │         └─► Phase 7 (node) ─────┐
                             └──────────────────────────────► ├─► Phase 8 (gossip + shownet)
                                                               └─► Phase 9 (tests, continuous)
```

**Coordination note (duplicate strategy).** M4 (attest) and M5 (refute) both edit
the same ZODA leaf — `Zodal_slot_repr` and `History` (Phase 4's slot/History
types, threaded by Phase 5's accounting and Phase 6's page proof). Sequence those
two edits rather than interleaving them, to keep diffs small and avoid churn on
the shared leaf.

The keystone is **additivity, not a fake backend**: the real `starkdal` crypto
is built and unit-tested first (M1), so every milestone builds against it. What
keeps each step green is that the ZODA crypto is a *new* lib beside the KZG one
and the env gains a *new* `Dal_zodal` module beside the KZG `Dal`. The real
crypto is then **routed in early to de-risk** — `encode` into the node hot path
at M3, page openings at M5 — rather than left to launch. The protocol
is migrated onto `Dal_zodal` incrementally (publish M2, attest M4, refute M5),
and the legacy KZG `Dal` is removed + renamed only at the M6 cutover. Because the
ZODA crypto is a *new* lib, none of this blocks the existing KZG build at any
point, and no consensus code is ever stubbed.

---

## Implementation findings (M2)

> **Status.** M2 is now built the *duplicate* way on `zodal-publish`
> (`Zodal_slot_repr` beside `Dal_slot_repr`; a sibling `octez-zodal-node`); the
> "Corrections from the duplicate implementation" subsection below records what
> that surfaced. The original **in-place spike** — which *replaced* the KZG
> protocol leaves in place (commit `be029a0367`; preserved on branch
> `zodal-publish-replace` @ `e8d6787f84` "migrate the publish path to ZODA
> commitments") — predates the "Replace vs. duplicate" principle and is kept only
> as a **historical shape-reference oracle** (a correct reference to copy shapes
> from, not to merge). The wall it hit is the empirical case *for* duplication;
> the "Reframed by the duplicate strategy" findings explain which of its walls
> were in-place artifacts.

Strategy-independent (still hold under duplication — they constrain the ZODA leaf/path):

- **The env seam (Phase 3) must expose *concrete records*.** `Dal_zodal.parameters`
  and `publication_commitment` were initially abstract; the protocol cannot
  construct the verifier (`make` / `verify_publication_commitment` /
  `verify_page`) without them being concrete records — exactly as the KZG
  `Dal.parameters` already is. Both are now `{ … }` records in
  `sigs/v17/dal_zodal.mli` (the `environment_V17` type-equalities already held).

- **The ZODA verifier is built from the KZG-shaped constants; the constants-shape
  flip stays Phase 5 (M4).** `constants_parametric_repr.cryptobox_parameters`
  keeps `number_of_shards` (read by rewards/storage/constants), so M2 does *not*
  reshape it. A memoized `raw_context` helper derives the ZODA
  `{redundancy_factor; page_size; slot_size}` and builds the verifier beside the
  KZG one. Phase 4 thus depends on a small Phase-3 addition the plan didn't list.

Reframed by the duplicate strategy (the in-place spike's walls, and why duplication dissolves them):

- **The "no green tree with a ZODA protocol and a KZG node" wall is an
  in-place artifact, not inherent.** Replacing `Dal_slot_repr.Commitment.t` with
  ZODA broke the *shared* node plugin (`get_published_slot_headers`,
  `slot_header_of_cell`) and cascaded into the node's slot-tracking, store
  caches, gossip `Message_id`, and RPC encodings — there was no green tree beyond
  the publish path. Under duplication this disappears: `Dal_slot_repr` (KZG) and
  the KZG `octez-dal-node` are left **intact and compiling**; `Zodal_slot_repr`
  and a sibling `octez-zodal-node` are **new**, written fresh against
  `lib_crypto_zodal`. The KZG node is *duplicated, not migrated*. The residual
  truth is much weaker than "lockstep migration": a working testnet needs both
  the protocol ZODA wiring (the mechanical cutover) and a ZODA node, but each is
  independently green — so M2 (protocol publish + a thin ZODA inject path in the
  new node) and the ZODA-node build-out are separable green milestones after all.

- **Entrapment needs no in-place "disable" under duplication.** In place, the
  commitment flip broke the shard-based `Dal_entrapment_evidence` path, forcing
  it disabled and `Shard_with_proof.{verify, share_is_trap}` deleted. Duplicated,
  the KZG entrapment stays put in `Dal_slot_repr` (dead-but-compiling on alpha)
  and the ZODA leaf simply *omits* denunciation until the trap-line work (M4) —
  so there is no consensus-stub caveat to make.

- **Page proofs live natively in the ZODA leaf, not as in-place routing.** In
  place, `History.check_page_proof` / `Page.proof` were retyped to
  `Dal_zodal.{page_proof, verify_page}`. Duplicated, they are written that way
  from the start in `Zodal_slot_repr`; the KZG versions are untouched. (Node-side
  `open_page` production + refutation wiring remain M5 either way.)

### Corrections from the duplicate implementation (commits on `zodal-publish`)

Two claims above proved over-optimistic when the duplicate M2 was actually built:

- **Entrapment *does* need an in-place stub — it is not just "omit in the ZODA
  leaf".** The durable `Header.commitment` becomes a ZODA row-root, so
  `validate.ml`'s `check_dal_entrapment_evidence` (which reads
  `header.commitment` from `Dal.Slot.find_slot_headers` and feeds it to the KZG
  `Shard_with_proof.verify`) no longer type-checks. The KZG `Shard_with_proof`
  code stays physically in `Dal_slot_repr`, but the *validation* must be stubbed
  in `validate.ml` (returns via the incentives gate, like the spike) until M4.
  (**Lifted at step 12 / M4:** `check_dal_entrapment_evidence` is now a full
  line-based validation.)
  `alpha_context.Dal` re-exports `Dal_slot_repr.Shard_with_proof` so the
  `Dal_entrapment_evidence` operation still serialises.

- **The cutover is not just "thin wiring" — it cascades through the storage and
  rollup layers.** Because `Dal_slot_repr.Commitment.t` stays KZG under
  duplication (unlike the in-place spike, where changing it propagated for
  free), every module threading the durable `Header`/`Commitment`/`Page`/
  `History`/`Slot_market` type must be repointed `Dal_slot_repr → Zodal_slot_repr`:
  `dal_slot_storage`, `storage`, `raw_context` (the `slot_fee_market` field),
  `sc_rollup_{proof_repr,PVM_sig,game_repr,arith,inbox_message_repr}`, and
  `alpha_context`. It is mechanical (a guarded global rename, excluding
  `Shard_with_proof`/`Commitment_proof`), but it is *not* small. After it,
  `Dal_slot_repr` is referenced by the active path only via the dead-but-
  compiling `Shard_with_proof` (entrapment serialisation).

- **Node/rollup KZG↔ZODA bridges can't type-bridge; they are M3/M5 stubs.** The
  shared `Octez_smart_rollup.Dal.Commitment` is KZG, so
  `sc_rollup_proto_types.Slot_header`, the `dal_plugin_registration`
  publish/slot-tracking, `sc_rollup_injector`, and `refutation_game_helpers`
  page-proof production cannot convert across the boundary; they are stubbed with
  M3/M5 FIXMEs (the M2 publish demo does not exercise them).

- **Duplicating the leaf duplicates its error-kind registrations.** Both leaves
  register error kinds at protocol init; the six surviving ids in the copy were
  renamed to `zodal_*` to avoid a duplicate-registration crash.

- **Test helpers (`operation_generator.ml`) need ZODA bundles to compile.** A
  zero `publication_commitment` cannot be built (no `col_root`/`proof_digest`
  constructor in the env); this is the deferred ZODA test-helper work, and the
  `proto_alpha` test executable does not build until it lands.

---

## Verification

Per AGENTS.md, every commit must pass:

```bash
make -C manifest check     # generated dune/opam/CI in sync
make fmt && make check-linting
dune build                 # full compile
make test-unit             # OCaml unit tests
make test-unit-alpha       # proto_alpha unit tests (DAL slot/attestation/proof)
```

Crypto + Rust:

```bash
(cd src/rust_deps && cargo build --release --locked)   # starkdal builds
dune exec src/lib_crypto_zodal/test/...                # zodal cryptobox round-trips
```

Duplicate-cutover discipline — after the mechanical `Dal_* → Zodal_*` cutover, the
KZG leaf and node must still build untouched (the whole point of duplication):

```bash
dune build src/proto_alpha/lib_protocol/tezos_protocol_alpha.cma   # ZODA wiring
dune build src/lib_dal_node/                                       # KZG node intact
# then grep that the active alpha path no longer references Dal_slot_repr except
# via the dead-but-compiling Shard_with_proof (entrapment serialisation)
```

End-to-end on the shownet (the iteration-1 acceptance bar = "same functionality
as today"):

```bash
# Run the DAL-focused tezt suite against the PQ shownet params
dune exec tezt/tests/main.exe -- dal
```

**ZODA tezt suite (`tezt/tests/zodal.ml`, helpers `tezt/lib_tezos/zodal_common.ml`).**
A sibling of `dal.ml`, currently a skeleton with one scenario that drives the
publish path end-to-end without a DAL node: the offline
`octez-zodal-node compute-publication-commitment` tool mints a bundle, the
`octez-client publish dal commitment` command injects it, and the op is checked
applied on-chain. **Goal: port as many of the existing `dal.ml` scenarios as
possible to `zodal.ml`** (publish/attest behaviour, committee membership, slot
availability, skip-list insertion, rewards, …). Most need the ZODA node data
plane (M3) and the attestation/trap work (M4); they should be added to
`zodal.ml` as those land — alongside re-enabling the alpha protocol tests
disabled in M2 (e.g. `test_dal_entrapment`). Run with:
`dune exec tezt/tests/main.exe -- --file zodal.ml`.

Manual acceptance walk (one slot, design §-by-§):
1. Publisher encodes a slot → `Publish_commitment` with (row_root, col_root,
   proof_digest) lands on L1 (§1).
2. DAL nodes receive `Line` + `Proof_vecs` messages, validate against the
   publish op (§4), store lines.
3. Assigned attesters run the proximity test and emit 2-bit attestations;
   slot reaches `slot_available` under the split threshold (§3).
4. A rollup refutation step reveals a page and validates it as a Merkle
   inclusion against `row_root` (§2, §6).
5. Confirm the SRS download path is gone and no pairing code is reachable from
   the DAL stack.

## Risks / watch-items

- **🚧 Repair / cell-exchange — decided shape (WIP), not yet in the
  critical-path estimate.** ZODA availability needs **per-line repair** via
  **targeted peer-pull** (design §6), which the DAL node lacks today (gossipsub
  push-only). The pull-protocol spike
  ([pull-protocol-spike/](pull-protocol-spike/)) settled a shape — a req/resp
  **transport arm** (D4 = `Gossip | Dal_pull` wrapper, no version concern) + a
  **fetch scheduler** driving it, **cell**-granularity keys (D1),
  **subscription-table** custodian discovery (D2), and a **bespoke fetch engine**
  (D3, decided 2026-06-05 by prototype) — captured as **Phase 10** below and in
  design §6. The shape is decided (detail review pending); MR remains an
  **additional workstream not folded into the ≈10-week M1–M6 critical path**.
  Note: M1/Phase 0 builds the page-level **row** tree (for rollup pages); the
  page-level **column** trees are repair-only and live in **MR/Phase 10**, not in
  the M1–M6 path.
- **`starkdal` in the consensus path:** the env `Dal_zodal.verify_page` pulls
  `starkdal` (Rust) into block/refutation validation on every node — a permanent,
  audited, must-be-deterministic dependency (same kind as `blst`, but a larger
  crate). Feature-gate its verify-only build. Call it out in the MR (Phase 3).
- **Encoding correctness shifts to attestation:** the quorum + slashing path now
  guards encoding validity (no publish-time check) — re-audit (design §3).
- **page-level tree vs. starkdal upstream drift:** the nested row-tree is our
  additive change; keep it isolated to ease rebasing on upstream `starkdal`.
- **Observer reconstruct-RAM `∝ D`** is the binding parameter constraint — don't
  let Phase 2 pick a slot size that blows the 16 GiB envelope
  (`new-dal-parameters.md` §3–§4).
