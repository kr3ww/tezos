# Post-Quantum DAL (ZODA) — Executive Summary

## Why

Today's DAL relies on KZG commitments. This is not post-quantum and requires a
trusted setup, an operational burden. ZODA replaces it with a hash-based, 2-D
Reed–Solomon construction: no trusted setup, no pairings, plausibly post-quantum,
and the sampled data is the correctness proof (no proof overhead).

## What we deliver

A **standalone "PQ shownet"** on `proto_alpha` with the same end-to-end DAL
functionality as today — publish → disseminate → attest → rollup page proof —
but with the **entire KZG / SRS / pairing stack removed**. The data model keeps a
whole row/column as a first-class fetch unit, so **data-availability sampling
(DAS)** becomes a natural follow-up rather than a rewrite.

It is a demo net: **no migration, no backwards-compatibility** with today's DAL,
opt-in participation, and a new hardware/bandwidth envelope advertised to
operators.

## How

- **Demo-first, thin steps.** The plan is a flat sequence of small steps, each
  named by the user-facing capability it unlocks and each cutting through crypto
  + protocol + node together to a demoable increment.
- **Duplicate, don't replace.** ZODA modules land *beside* the KZG ones (new
  crypto lib, new env seam, sibling node binary). This keeps every step
  green-by-construction; the cost is one mechanical cutover commit.
- **Agent-only coding behind a strong verification harness.** No human-written
  implementation code. Build, unit tests and tezt gates stay green at every step;
  the human review surface is small and high-level (tests, the list of files a
  step touched, key `.mli` signatures). Three oracle kinds carry it: differential
  vs. the reference Rust crate, algebraic soundness + adversarial vectors, and
  behavioral capability tests — backed by planted-fault checks ("test the
  tests").

## The steps (in scope)

Happy path — publish, then honest bakers attest what they see:

1. Encode a slot into a ZODA square and read back its two roots.
2. Give the commitment trees page-level leaves, so a single page can later be proven.
3. The protocol learns the ZODA commitment type and accepts it.
4. A publisher posts a ZODA slot header to Layer 1.
5. Every protocol consumer reads the ZODA header (mechanical cutover).
6. A publisher node encodes, submits the publish op, and broadcasts the slot's proof vectors.
7. Anyone can receive every row and column of a published slot on its own topic.
8. A node rejects any line that does not match the on-chain commitment.
9. A baker registers to the line topics the protocol assigns it.
10. A slot becomes "available" once enough rows and columns are attested.

Hardening — one defence per adversary:

11. An honest baker holding a trap line abstains from attesting that slot.
12. One can denounce a baker that attested while holding a trap line.
13. An observer holding ≈ half a dimension rebuilds the square and re-publishes missing lines.
14. A rollup can open a page of a slot and prove it against the on-chain root.
15. A DAL page proof is accepted inside a refutation game (parity with today's DAL).

Steps 1–8 form a strict chain; the three hardening tracks (11–12, 13, 14–15) are
largely independent and can be built in any order.

## Timeline & scope

- **~10-week critical path** for steps 1–15 (full DAL parity).
- **Off the critical-path estimate:** a net-new **peer-pull networking
  subsystem** (steps 16–18) needed for per-line repair, plus light-client
  sampling readiness (step 19). These are extensions, not parity blockers, and
  remain a separate workstream (sizing pending).

## Key risks

- **`starkdal` not directly usable as a dependency** — vendor a small Rust crate
  closure in-tree; a pure-Plonky3 fallback is not a drop-in (missing quintic
  extension).
- **The "duplicate" cutover is broader than thin wiring** — every module
  threading the durable header type must be repointed; handled as one mechanical,
  greppable commit.
- **ZODA enters the consensus verification path** — same class of dependency as
  `blst` today; feature-gate, audit and version-pin. No new hash primitive added
  to the environment.
- **Correctness shifts from publish-time to attestation-time** — the quorum +
  slashing path carries more weight; the attestation/denunciation flow needs a
  re-audit.
- **Large squares stress operator/observer RAM** — cap slot size to the hardware
  envelope; tune rate/thresholds for margin.

## Message

"Tezos has a working **post-quantum** data-availability layer — no trusted setup,
no pairings — demonstrated end-to-end on a dedicated shownet, and designed so
data-availability sampling is the next step."
