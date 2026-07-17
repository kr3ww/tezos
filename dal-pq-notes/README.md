# DAL → Post-Quantum (ZODA) — working notes

Working notes for investigating a migration of the Octez **DAL (Data
Availability Layer) cryptography** from its current KZG-based design to a
**ZODA** (Zero-Overhead Data Availability) tensor-code design, motivated by
**post-quantum resistance**.

> **Status:** exploratory. These are standalone markdown working notes,
> updated as the investigation progresses.

## Scope (agreed)

- Focus on **DAL-related code**, *not* the crypto primitives. We assume the
  ZODA primitives (tensor RS encoding, Merkle commitments, sampling/opening
  verification) are available as a library, analogous to today's
  `src/lib_crypto_dal/cryptobox`.
- Goal of the first iteration: **same functionality** as today's DAL (publish
  a slot, disseminate it, attest it, prove a page during rollup refutation) —
  **not** new features such as data-availability *sampling*.
- **Constraint:** don't make design choices that make sampling *harder* to add
  later. ZODA is fundamentally a sampling construction, so the data model and
  network layer should be able to express "fetch a whole row / whole column"
  as a first-class unit. See [new-dal-parameters.md](new-dal-parameters.md).
- **Deployment:** a dedicated **standalone "shownet for PQ"**, independent of
  master/mainnet — so the redesign can change on-chain types freely, without
  dual-scheme support or protocol migration.

## Read in this order

1. **[zoda-primer.md](zoda-primer.md)** — what ZODA is, the tensor-code
   construction, the **tensor variation** we use (base-field square + two proof
   vectors), why samples self-certify, PQ/security intuition. Includes a curated
   list of resources to get familiar *without* reading the paper.
2. **[current-dal.md](current-dal.md)** — how today's DAL crypto
   works (the `cryptobox` KZG API, SRS, slot→polynomial→shards→proofs, how the
   node/protocol/rollup consume it). The "from" side of the migration.
3. **[zoda-vs-current-dal.md](zoda-vs-current-dal.md)** — the mapping:
   concept-by-concept correspondence, what disappears, what must be redesigned,
   and the blast radius across node / protocol / rollup.
4. **[design.md](design.md)** — concrete shape decisions: commitment type
   (`Commitment` / `Publication_commitment` split — two Merkle roots + two
   proof vectors, on-chain/off-chain split), rollup-refutation page mechanism
   (Merkle inclusion against the `row_root`), attestation predicate (proximity
   test on assigned rows/columns + split per-dimension threshold), gossipsub
   topology + message format (rows / columns of `Z`, attester-only sampling),
   and primitive sourcing ([`starkdal`](https://github.com/murbard/starkdal):
   KoalaBear + quintic (degree-5) extension, `concrete-ntt`; BLAKE3
   end-to-end — see design §5 "Hash choice", which also records Blake2B-based
   alternatives); and §6 **repair & reconstruction** — per-line repair via a
   request/response **pull protocol** (the DAL node is gossipsub push-only
   today).
5. **[new-dal-parameters.md](new-dal-parameters.md)** — the one open decision:
   choosing the ZODA parameters (square side, rate, cadence) as a
   per-profile constrained optimisation, mapped back onto today's DAL
   constants. The field is settled — KoalaBear.

## Reference docs

- **[appendix-e-soundness.md](appendix-e-soundness.md)** — a self-contained
  write-up of the soundness proof for the Appendix E variant we use: expands
  the paper's terse *"similar to §3.2.2, applied twice"* into a full argument,
  threads the base-field → extension-field (`F → E`) substitution through every
  error term, and lists the hypotheses our KoalaBear+quintic RS instantiation
  must satisfy. Read it to check soundness *without* re-reading the paper.
- **[repair-pull-plane.md](repair-pull-plane.md)** — a **standalone explainer**
  for Octez devs (DAL + `lib_p2p`) unfamiliar with ZODA: why a ZODA DAL needs a
  **targeted peer-pull** protocol the node lacks today, where it sits in the
  stack, and why reusing gossipsub IHAVE/IWANT or a separate TCP server don't
  fit. Read *only* this (at most the [zoda-primer](zoda-primer.md) intro) to
  understand the repair problem without the planning context.
- **[fibre.md](fibre.md)** — Celestia Fibre, the closest production
  deployment of a ZODA-derived DA scheme. Reference with parameters and a
  glossary; Fibre uses a 1-D variant of ZODA, while our design follows the
  paper's 2-D scheme.
- **[pull-protocol-spike/](pull-protocol-spike/)** — the investigation that
  decided how to add the request/response **pull protocol** for repair
  (design §6): prior-art (PeerDAS / Celestia `shrex`), Octez integration
  scoping, and the D1–D4 decisions. Start at its
  [README](pull-protocol-spike/README.md) /
  [recommendation.md](pull-protocol-spike/recommendation.md).

## One-paragraph mental model

Lay the slot's bytes out as a square and Reed–Solomon-encode it **twice** —
down the columns and across the rows. That's a *tensor code*: the same
"extended data square" Celestia already uses, kept **entirely in a small base
field** (4× expansion, no blow-up). ZODA's one trick (the **tensor variation**,
the paper's Appendix E): **Merkle-commit the square's rows and columns, then use
those commitments as a random seed** to publish two short *proof vectors* —
random-linear-combination folds of the data (a Ligero proximity test). With
those folds in hand, each fully downloaded **row and column self-certifies that
it was encoded correctly** — so the bytes a verifier downloads as a *correctness
proof* are exactly the bytes it needs to *reconstruct the data*. Hence "zero
overhead": the proof vectors are negligible, no KZG, no pairings, no trusted
setup; hash-based ⇒ plausibly post-quantum.
