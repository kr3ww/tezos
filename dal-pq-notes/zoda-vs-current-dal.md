# ZODA vs. current DAL — the mapping

Concept-by-concept correspondence between today's KZG DAL
([current-dal.md](current-dal.md)) and a ZODA tensor-code DAL
([zoda-primer.md](zoda-primer.md)), plus what each change implies for the Octez
code. This is the heart of the investigation.

## Correspondence table

| Today (KZG, 1-D) | ZODA (tensor, 2-D) | Notes |
|---|---|---|
| Slot → **one polynomial** (degree < k) | Slot → **n×n matrix `X̃`** | 1-D → 2-D layout. |
| **KZG commitment** (1 G1 point, 48 B) | **`ZodaCommitment`** — two Merkle roots (rows & columns of `Z`) + two extension-field proof vectors | No pairings, no SRS. |
| **SRS / Zcash powers-of-tau** (~800 MB prover, embedded verifier) | **nothing** — hash function only | Whole `srs.ml` / `zcash_srs.ml` path deleted. |
| **`commitment_proof`** (bounded-degree) verified on `Publish_commitment` | implicit in the tensor structure + proximity test; "commitment" is the Merkle root | Rework `Publish_commitment` payload + protocol check. |
| **Shard** = RS-eval coset (small chunk) | **Row or column** of the square | Granularity jumps from "small chunk" to one whole line per slot (`m = 2·sqrt(D/b)` cells). |
| **`shard_proof`** (amortized KZG, one per shard, gossiped with each share) | **no per-sample proof** — the row/column *is* its own proof; the slot ships two small proof vectors once | **The per-sample proof object disappears.** Big simplification + big protocol-message change. |
| `prove_shards` / `verify_shard` | encode rows+cols; verify a line is an RS codeword + Merkle path + proof-vector consistency | Different verifier shape (per-line, not per-symbol). |
| **`page` + `page_proof`** (rollup refutation) | **open a page of the data quadrant** + Merkle path to `row_root` (no codeword check) | Must build a ZODA equivalent for `Dal_page_proof`. |
| Recovery: any `n_shards/redundancy` **shards** | Recovery: ~half of the **rows or columns** | Reconstruction threshold reframed in 2-D. |
| Field: **BLS12-381 scalar** (255-bit, 31 B/scalar) | **KoalaBear** (31-bit, 4 B) + **quintic extension** for the proof vectors | Smaller field ⇒ different serialization, sizing (see [design.md](design.md) §5). |

## What disappears (the simplifications)

- **The SRS and trusted setup.** No ceremony, no 800 MB download, no
  prover/verifier SRS split, no `ensure_srs_validity`. `init_prover_dal` /
  `init_verifier_dal` collapse.
- **Per-shard proofs on the wire.** Today every gossip `Message` is
  `{share; shard_proof}`. Under ZODA a disseminated row/column needs only its
  Merkle path to the published root — verification is "is this a valid RS
  codeword consistent with the committed root," done per line, not per symbol.
- **`prove_commitment` / `commitment_proof`** as a separate degree proof.
- **Pairings** anywhere in the soundness path.

## What must be redesigned (the hard parts)

### 1. The crypto API (`src/lib_crypto_dal/cryptobox`)
A ZODA `cryptobox` would expose roughly:
`matrix_from_slot`, `encode` (→ committed square + Merkle root(s)),
`row`/`column` extraction, `verify_line` (RS codeword + Merkle path +
randomness re-derivation), `reconstruct_from_lines`, and an `open_cell` /
`verify_cell` for rollup page-equivalents. Keep the **prover/verifier split idea**
(a verifier shouldn't need the full square), even though there's no SRS to load.

### 2. The gossipsub data model (`src/lib_dal_node_services/types.mli`)
The biggest message-format change. Resolved direction in
[design.md](design.md) §4; summary here:

- Today: `Topic = (slot_index, pkh)`, `Message_id` carries `shard_index`,
  `Message = {share; shard_proof}`.
- Under ZODA the **topic key drops `pkh`** and becomes
  `(slot_index, line_kind, line_index)`: the on-the-wire unit becomes two
  **line** variants (`Row_of_Z`, `Col_of_Z`) addressed by line index, plus a
  per-slot `Proof_vecs` carrying `(u, u')` on its own `(slot_index)`-only topic.
  The committee still produces a per-delegate index set, but it now drives *which
  line topics a delegate subscribes to* — per-line topics give each line a
  self-healing mesh and feed the repair plane's custodian discovery. See
  design.md §4 for the full message-format, bucketing, and committee story.
- **Sampling-readiness:** a future light-DAS layer fetches the same
  `(slot, kind, index)` rows/columns at finer granularity — no new
  commitment or message variant required, since `Z` is already fully
  committed by `(row_root, col_root)`.

### 3. Attestation accounting (protocol)
Today the protocol counts **attested shards** (`attested_shards/total_shards` in
the `History` skip list) and stores a per-slot attestation bitset. Under ZODA,
"availability" is expressed over **rows/columns** (and ultimately over *sampling
success*). The skip-list content and the
[`dal_attestations_repr`](../src/proto_alpha/lib_protocol/dal_attestations_repr.mli)
bitset semantics need rethinking — what does a delegate attest to, exactly, in a
row/column world?

### 4. Rollup refutation page proofs (protocol)
[`sc_rollup_proof_repr`](../src/proto_alpha/lib_protocol/sc_rollup_proof_repr.mli)'s
`Dal_page_proof` and `Dal_slot_repr.History.valid_proof` must verify a ZODA
**cell/row opening** against the published Merkle root instead of a KZG
`verify_page`. Conceptually simpler (Merkle path + RS check, no pairing) but
it's protocol code and frozen-hash-sensitive — changes only land in
`proto_alpha`.

### 5. `Publish_commitment` and the on-chain commitment type
`Dal_slot_repr.Commitment.t` becomes a Merkle root (32 B) instead of a G1 point
(48 B); the `commitment_proof` field changes or goes away. Encodings, sizes, and
the `Header` change — touches protocol serialization and every consumer.

## Blast radius (where the edits land)

| Layer | Files (today) | Change size |
|---|---|---|
| Crypto primitives | `src/lib_crypto_dal/*` (`cryptobox`, `srs`, `zcash_srs`, `dal_config`) | **Rewrite** (but primitives assumed provided). Delete SRS. |
| DAL node | `src/lib_dal_node/{slot_production,slot_manager,amplificator,message_validation,store}.ml` | Adapt to matrix/row/column API. |
| P2P types | `src/lib_dal_node_services/types.mli`, `gossipsub/*` | **Redesign** topics/messages. |
| Protocol slot repr | `src/proto_alpha/lib_protocol/dal_slot_repr.{ml,mli}` | Commitment type, Header, Page→cell, History content. |
| Protocol ops/attest | `dal_operations_repr`, `dal_attestations_repr` | `Publish_commitment` payload; attestation semantics. |
| Rollup refutation | `sc_rollup_proof_repr`, `Dal_slot_repr.History.valid_proof` | Page proof → cell opening. |
| Tests | `test/unit/test_dal_slot_proof.ml`, etc. | Rewrite proof tests. |

## A useful framing — and a correction

A tempting first instinct is to map today's two indices — **slot** and
**shard** — onto the two axes of the ZODA square ("slot = row, shard = column").
**That is wrong, and worth stating explicitly:**

> The **slot index is an *outer* dimension**, not an axis of the square. A Tezos
> block carries *several independent data blobs* (slots), and **each slot is
> encoded into its own square**. The two axes of a square (rows and columns)
> live **entirely within a single slot**. The slot index just selects *which*
> square; it is orthogonal to, and replicated across, the row/column structure.

So the correct correspondence is per-slot, and it's a **1-D → 2-D** change:

- A **slot** (one blob): today → one polynomial; ZODA → one square. There are
  still many slots per block, exactly as today.
- **Within a slot**, today's **shard** (a 1-D RS-evaluation chunk) becomes a
  **row or column** of that slot's square. This is the only place the
  dimensionality changes.

With that fixed: we're already partway to a sampling-shaped network
(per-`(slot_index, pkh)` topics, committee shard assignment). ZODA pushes the
*within-slot* data model from 1-D to 2-D — instead of "a peer holds the shards
it was assigned + a proof per shard," it's "a peer holds some rows/columns of a
slot's square, each self-verifying against that slot's published root." The slot
dimension is untouched. The first migration step can deliver **the same
end-to-end functionality** while choosing data structures that make the eventual
*sampling* feature a natural extension rather than a second rewrite. See
[new-dal-parameters.md](new-dal-parameters.md) for the decisions that gate this.
