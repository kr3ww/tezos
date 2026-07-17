# Current Octez DAL (the "from" side)

How today's DAL cryptography works, as it sits in the tree on this branch. This
is the design ZODA would replace. File paths are clickable.

It's a **1-D polynomial-commitment** design: one polynomial per slot, KZG
commitment, Reed–Solomon evaluation into shards, amortized KZG proofs per shard,
plus KZG page proofs for rollups.

## The library: `src/lib_crypto_dal/`

Public API in
[`src/lib_crypto_dal/cryptobox.mli`](../src/lib_crypto_dal/cryptobox.mli);
implementation in `cryptobox.ml`. The core types:

```ocaml
type parameters = {
  redundancy_factor : int;   (* RS code blow-up; recovery needs n_shards / factor *)
  page_size : int;           (* bytes per page = slot_size / pages_per_slot *)
  slot_size : int;           (* bytes per slot; bounds the polynomial degree *)
  number_of_shards : int;    (* shards the codeword is partitioned into *)
}

type slot = bytes            (* raw slot data *)
type polynomial              (* slot interpolated as a polynomial *)
type commitment              (* KZG commitment: one BLS12-381 G1 point, 48 bytes *)
type commitment_proof        (* proof the polynomial degree is bounded *)
type page_proof              (* KZG proof a page is the i-th page of the slot *)
type share                   (* one shard's payload (field elements) *)
type shard = { index : int; share : share }
type shard_proof             (* KZG proof the shard is a correct codeword coset *)
```

Default (proto_alpha) values
([`default_parameters.ml`](../src/proto_alpha/lib_parameters/default_parameters.ml)):
`slot_size = 380_832` B (≈ 372 KiB), `page_size = 3967` B (≈ 4 KiB ⇒
**96 pages/slot**), `redundancy_factor = 8`, `number_of_shards = 512`.

### The pipeline (publisher side)

```
slot : bytes
  │  polynomial_from_slot        (31 bytes → 1 BLS scalar; degree < k = slot_size/31)
  ▼
polynomial
  │  commit                      → commitment       (single G1 point)
  │  prove_commitment            → commitment_proof  (bounded-degree proof)
  │  shards_from_polynomial      → shard Seq.t       (RS-evaluate at n = redundancy·k
  │                                                    points, partition into
  │                                                    number_of_shards cosets)
  │  prove_shards (amortized KZG, eprint 2023/033)
  │                              → shard_proof array (one per shard, O(n log n) batched)
  ▼
{ commitment ; commitment_proof ; shards[] ; shard_proofs[] }
```

Reconstruction is the inverse: `polynomial_from_shards` recovers the polynomial
from **any `number_of_shards / redundancy_factor` shards**;
`polynomial_to_slot` recovers the bytes. The DAL node's
[`amplificator.ml`](../src/lib_dal_node/amplificator.ml) uses this to rebuild
and re-disseminate the full shard set from a quorum.

### Verification (constant time, pairing-based)

- `verify_shard : t -> commitment -> shard -> shard_proof -> (unit, _) result`
  and a batched `verify_shard_multi`.
- `verify_page : t -> commitment -> page_index:int -> page -> page_proof -> ...`
- `verify_commitment : t -> commitment -> commitment_proof -> bool`

### SRS / trusted setup — `srs.mli`, `zcash_srs.ml`

KZG needs a structured reference string from a powers-of-tau ceremony. Octez
reuses the **Zcash** SRS.

- **Prover** (`init_prover_dal`): loads the full SRS from disk (~800 MB) — DAL
  node operators / observers.
- **Verifier** (`init_verifier_dal`): uses a *constant* set of points embedded
  in [`zcash_srs.ml`](../src/lib_crypto_dal/zcash_srs.ml) (a ~50k-line generated
  file). No file I/O — used by the protocol, rollups, and most infra.

**This entire SRS machinery is what post-quantum / ZODA removes.**

## Protocol side: `src/proto_alpha/lib_protocol/`

- [`dal_slot_repr.mli`](../src/proto_alpha/lib_protocol/dal_slot_repr.mli):
  - `Commitment.t = Dal.commitment`, `Commitment_proof.t = Dal.commitment_proof`.
  - `Header.{id; commitment}` where `id = {published_level; index}`;
    `Header.verify_commitment` checks the bounded-degree proof.
  - `Page` — `{slot_id; page_index}`, `Page.proof = Dal.page_proof`.
  - `History` — a **skip list** tracking, per published slot, whether/how much
    it was attested (`attested_shards` / `total_shards`, `is_proto_attested`).
- [`dal_operations_repr.mli`](../src/proto_alpha/lib_protocol/dal_operations_repr.mli):
  `Publish_commitment.{slot_index; commitment; commitment_proof}` — the on-chain
  op that publishes a slot header; the protocol verifies `commitment_proof`.
- [`dal_attestations_repr.mli`](../src/proto_alpha/lib_protocol/dal_attestations_repr.mli):
  compact **bitset** of attested slots (per attestation lag).

## DAL node side: `src/lib_dal_node/`

- [`slot_production.ml`](../src/lib_dal_node/slot_production.ml) —
  `produce_commitment_and_proof`: pad slot → polynomial → commit → prove.
- [`slot_manager.ml`](../src/lib_dal_node/slot_manager.ml) — `polynomial_from_slot`,
  `commit`, `polynomial_from_shards` (reconstruction).
- [`amplificator.ml`](../src/lib_dal_node/amplificator.ml) — reconstruct from a
  quorum, recompute and re-publish all shards.
- [`store.ml`](../src/lib_dal_node/store.ml) — persists slots, shards,
  finalized commitments, skip-list cells (SQLite backend).
- [`message_validation.ml`](../src/lib_dal_node/message_validation.ml) —
  validates incoming gossip: checks the `shard_index` is one assigned to the
  message's `pkh` by the DAL committee, then `Cryptobox.verify_shard`.

## P2P / gossipsub data model: `src/lib_dal_node_services/types.mli`

This is the part the user flagged as needing rework for sampling:

```ocaml
module Topic      = { slot_index : int; pkh : Signature.Public_key_hash.t }
module Message_id = { commitment; level; slot_index; shard_index; pkh }
module Message    = { share : Cryptobox.share; shard_proof : Cryptobox.shard_proof }
```

- **Topics are keyed by `(slot_index, pkh)`** — *not* by `slot_index` alone or
  by `shard_index`. A delegate subscribes to the topics for the slots it must
  attest; the committee assigns each `pkh` a set of shard indices.
- Every gossiped **message carries its `shard_proof`** alongside the `share`.
  This is precisely the per-sample proof overhead ZODA eliminates.

## Pages and rollup refutation

### Why slots are split into pages

A rollup ultimately needs the *whole* slot, but consumes it in fixed-size
**pages** — contiguous chunks of the original slot bytes
(page `i` = bytes `[i·page_size, (i+1)·page_size)`). Two reasons
([`docs/shell/dal_overview.rst`](../docs/shell/dal_overview.rst)):

- **Refutation moves are size-bounded operations.** A refutation step is a Tezos
  operation capped at `max_operation_data_length = 32 KiB`
  ([`constants_repr.ml`](../src/proto_alpha/lib_protocol/constants_repr.ml)). A
  whole slot (≈ 372 KiB, ~12× the cap) can never be argued about directly; a
  single page (≈ 4 KiB) **plus its proof** fits easily.
- **Rollups shouldn't erasure-decode.** Pages are *plaintext original data*, not
  shards — "accessing the original data from shards involves complex
  cryptographic computations" the kernel avoids. The DAL node serves pages; the
  kernel reassembles them in order.

So a page has two roles: a **plaintext access unit** (reveal channel) and a
**provable unit** in refutation.

### The page proof

During a refutation game the reveal is a `Dal_page_proof` in
[`sc_rollup_proof_repr.mli`](../src/proto_alpha/lib_protocol/sc_rollup_proof_repr.mli):

```ocaml
| Dal_page_proof of { page_id : Dal_slot_repr.Page.t;
                      proof   : Dal_slot_repr.History.proof }
```

Validation (`Dal_slot_repr.History.valid_proof`) combines a **skip-list
inclusion proof** (the slot was attested on L1) with a **KZG `verify_page`**
(the page bytes are the `page_index`-th page of the committed slot).

**Decomposition to carry into ZODA:** the page proof's job is *binding* — "these
bytes sit at this position under the committed slot" — **not** re-proving correct
encoding. Encoding-validity lives elsewhere: the on-publish `commitment_proof`
(degree bound) certifies the commitment is a genuine low-degree codeword, while
shard proofs + attestation cover availability. A ZODA redesign must reproduce
the *binding* role — see [design.md](design.md) §2.

## End-to-end data flow (one slot)

```
publisher ─ slot bytes
          ├─ commit + prove_commitment ─ Publish_commitment op ─► L1 (header on-chain)
          ├─ shards_from_polynomial + prove_shards
          └─ gossip {share, shard_proof} on topic (slot_index, pkh) ─► DAL network
DAL nodes ─ verify_shard on receipt ─ store ─ amplificator re-disseminates
attesters ─ count assigned shards received ─ DAL_attestation bitset ─► L1
            └─ protocol updates History skip-list (attested_shards/total)
rollup    ─ during refutation: Dal_page_proof = skip-list inclusion + verify_page
```

## What's the "shard" unit, concretely

A shard is a **coset of RS evaluations** of the slot polynomial — a small
contiguous chunk of the codeword, sized so that `number_of_shards` of them tile
the whole codeword and any `number_of_shards / redundancy_factor` reconstruct
it. A delegate is responsible for a few shards. This 1-D "small chunk + its KZG
proof" granularity is the thing that becomes "a row/column of the square (no
proof)" under ZODA — see [zoda-vs-current-dal.md](zoda-vs-current-dal.md).
