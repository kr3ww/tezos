# Herodotus stwo-gnark-verifier Fork — Project Specification

Status: **Draft**, post-PoC, ready for go/no-go decision.

Owner: François Thiré
Author of this draft: Claude Code (assisted)
PoC completed: 2026-06-01 (3 days, €7.40 GCP cost)

## 1. Context

The Tezos X privacy pool wraps Cairo STARK proofs into Groth16 SNARK proofs ("the moulinette") to fit Tezos's 32 KB op size limit. The current moulinette is Herodotus's [stwo-gnark-verifier](https://github.com/HerodotusDev/stwo-gnark-verifier), pinned at rev `dd44a6f6`.

**Architectural finding (PoC):** Herodotus's verifier is **per-proof shape-locked**. Four shape fields (`DedupedQueriesShape`, `QueriesBranching`, `FriFirstLayerBranching`, `FriInnerLayerBranching`) are baked at gnark setup time as `gnark:"-"` fields. Even two proofs of the **same** Cairo program but with **different witnesses** produce different shape values (FS-derived). Without modification, every privacy transaction would require its own gnark trusted setup ceremony (~€/setup, ~hours).

This fork lifts those four fields to witness-time (`frontend.Variable`), enabling **one trusted setup per Cairo program**. Same shielded_op program + N witnesses = ONE setup wraps them all.

## 2. Goals and Non-Goals

### Goals
- One Groth16 trusted setup wraps any witness of a fixed Cairo program.
- Maintain 96-bit security baseline (n_queries=23, log_blowup=3, pow_bits=27 — matches Herodotus's privacy fixture and tzel's production config).
- Fit in BN254 R1CS practical ceiling (2^28 constraints).
- Compatible with Tezos kernel verifier infrastructure (Groth16 BN254).

### Non-Goals
- Universal verifier across **different** Cairo programs (out of scope: requires either per-program setup or a recursive verifier with max-envelope; multi-month additional R&D).
- Compatibility with Herodotus's `codebase_refactor` branch (their direction removes `logderivlookup`, ours requires it). Fork diverges permanently.
- Reducing PK size (62 GB is operational reality of large-circuit Groth16).

## 3. Architecture

### What changes — 4 lifts

| # | Field | Current type | New type | Site |
|---|---|---|---|---|
| 1 | `DedupedQueriesShape` | `[]int` | `[]frontend.Variable` | `fri/vcs.go:62`, loop bound |
| 2 | `QueriesBranching` | `[][]uint8` | `[][]frontend.Variable` | `fri/vcs.go:105` (used in 2 sites) |
| 3 | `FriFirstLayerBranching` | `[][]uint8` | `[][]frontend.Variable` | `fri/fri.go:370` (via VerifyPaddedMux) |
| 4 | `FriInnerLayerBranching` | `[][][]uint8` | `[][][]frontend.Variable` | `fri/fri.go:497`, `fri/fri.go:557` |

### What stays compile-time (structural, invariant cross-witness)
- `ColumnLogSizes` — program-determined
- `ComponentConfig [61]bool` — program-determined
- `PreprocessedConfig` — program-determined
- `NColumnsPerLogSize`, `ColumnBounds` — program-determined

Empirical verification (PoC, 30 shielded_op proofs at n_queries=23): all structural fields are identical across all witnesses. Fingerprint match 30/30.

### Padding strategy
- **Per-layer max envelope** calibrated from empirical witness distribution (PoC: 1.19x max ratio).
- Padded slots filled with zero hashes and gated by `enable_bit = (queryIndex < dedupedQueriesShape[L])`.
- Padded values are **never** mixed into the Fiat-Shamir transcript (PoC audit of `verifier.go:79,85,88,110,147,159` + `fri.go:37,57,72` confirms branchCodes and HashWitness are FS-clean).

### Consistency check (new soundness gate)
For each `(layer L, query q)`, the verifier circuit must prove:
```
claimed_branchCode[L][q] == bit0(left_child_pos_in_dedupedSet[L+1])
                          | (bit1(right_child_pos_in_dedupedSet[L+1]) << 1)
```
This prevents a malicious prover from claiming inconsistent branchCodes for valid FS-derived positions.

Implementation: in-circuit membership tests via `logderivlookup` against the deduped position set per layer.

Estimated cost (PoC theoretical): ~57K R1CS constraints (negligible, <0.05% of 130M baseline).

## 4. PoC Results (de-risking summary)

| Risk (per pre-PoC auditor) | Measurement | Status |
|---|---|---|
| Constraint count at n_queries=23 | 130.7M = 2^27 | ✓ 2x headroom vs 2^28 |
| Multiplicative compounding of lifts | -3.5K delta lift-2 on lift-1 (additive) | ✓ Not multiplicative |
| Per-layer envelope ratio | **1.19x max** across 30 proofs | ✓ < 1.5x tractable |
| Compile memory peak | 50-80 GB | ⚠ Dev box ≥ 64 GB |
| **Setup memory peak** | **173 GB** | ⚠ **Ceremony box ≥ 256 GB** |
| **PK size** | **62 GB** | ⚠ **Prover infra ≥ 128 GB RAM** |
| VK size | 4.2 MB | ✓ Embed in kernel |
| Setup wall-clock @ 130M | 2h 26min on n2-highmem-32 | ✓ One-time acceptable |
| Compile wall-clock @ 130M | 19m 48s | ✓ Reasonable iteration |
| gnark API maturity (logderivlookup, MUX) | All builds, no API blocker | ✓ |
| Structural invariance cross-witness | 30/30 identical fingerprint | ✓ |

**No showstopper found.** All technical risks are within tractable bounds.

## 5. Engineering Milestones

### M1 — Implement 4 lifts (6-8 weeks)
- **M1.1** Lift `DedupedQueriesShape` (1 week). Loop bound → max envelope + enable bits.
- **M1.2** Lift `QueriesBranching` via MUX (2 weeks). MUX gates over branchCode in `vcs.go` MerkleVerifier.
- **M1.3** Lift `FriFirstLayerBranching` (1 week, reuse M1.2 pattern).
- **M1.4** Lift `FriInnerLayerBranching` (1 week, reuse M1.2 pattern).
- **M1.5** Lift in `computeDecommitmentPositionsAndRebuildEvals` for FRI fold (1 week, parallel to M1.3/M1.4).
- **M1.6** Integration tests + constraint count validation (1 week). Confirm ~131M constraints at n_queries=23.

### M2 — Consistency check (1-2 weeks)
- In-circuit `bit_extract(branchCode) == membership(child_pos, dedupedSet[L+1])`.
- Implementation via `logderivlookup` membership tests.
- Measurement confirms theoretical ~57K constraints estimate.

### M3 — Padded FS soundness argument (3-4 weeks, parallel with M1)
- Document padding scheme formally (zero-hash + enable_bit).
- Security argument: prove padded slots don't degrade transcript soundness.
- Internal crypto review.
- Output: written argument suitable for external audit input.

### M4 — Prover-side integration (2-3 weeks)
- Modify `stwo-cairo` to produce padded proofs (or compute padding offline in a stwo-gnark preprocessor).
- Define witness JSON format spec for the lifted fields.
- E2E test: shielded_op program × 5 witnesses × 1 trusted setup → 5 valid Groth16 proofs.

### M5 — Kernel integration (2-3 weeks)
- Tezos kernel: VK distribution (4.2 MB embedded), Groth16 verifier call.
- Tests on dailynet.
- Integration with existing kernel verifier flow.

### M6 — Audit prep (1-2 weeks, parallel with M5)
- Engage audit firm.
- Threat model + scope document.
- Documentation pack for auditors.

### M7 — External audit (8-12 weeks calendar, blocking final ship)
- Calendar-blocking; can start mid-M5.
- Iterate on findings.

### M8 — Production deployment
- Trusted setup ceremony (1 day if MPC-distributed; 3h if single-party).
- VK on-chain governance proposal.
- Soft launch: dailynet → testnet → mainnet.

**Critical path: M1 → M2 → M4 → M5 → M7 → M8 ≈ 5-7 months engineering + 2-3 months audit calendar overlap.**

## 6. Infrastructure Requirements

### Development (per engineer)
- **64 GB RAM minimum** for compile iteration (~20min per change).
- 128 GB recommended for setup tests during dev.
- Standard developer machine OK for code work; compile/setup on shared cloud instance.

### Setup ceremony
- 1× n2-highmem-32 (32 vCPU, 256 GB RAM) for single-party ceremony (€1.30/h × 3h = ~€4).
- Or MPC-distributed: N parties, each with 64 GB+ RAM, ~1 day calendar.

### Prover infrastructure (per shielded transaction)
- **≥ 128 GB RAM per prover instance** (62 GB PK resident + prove working memory).
- Multi-tenancy via PK `mmap` allows multiple Prove processes to share resident PK.
- Prove time: **not measured in PoC** — must be benchmarked in M4. Estimate: 10-30 minutes for cold prove on n2-highmem-16.
- PK distribution: 62 GB via CDN or pre-baked into prover image.

### Tezos kernel
- VK = 4.2 MB embedded in kernel binary (negligible).
- Groth16 BN254 verifier: already designed for privacy proposal.
- Op size: ~256 bytes per Groth16 proof — well under 32 KB Tezos limit.

## 7. Risk Assessment (post-PoC)

### Low (de-risked empirically)
- Constraint budget — confirmed 2x headroom.
- Lift compounding — confirmed additive.
- Per-layer envelope — confirmed 1.19x max.
- Structural invariance — confirmed 30/30 proofs.

### Medium
- **Constant-folding artifact in PoC measurements** — my MUX measurements may be optimistic. Theoretical worst case (no folding): +0.22% overhead, still well within budget. Validated by analysis but not empirically with true witness variables. Not a showstopper.
- **gnark API edge cases** — full implementation may hit cases not in PoC. Mitigation: budget +20% on M1.
- **Padded FS soundness argument** — straightforward in principle (branchCodes never in FS), must be argued formally. Mitigation: M3 parallel to M1.
- **Audit findings** — may require re-design of some component. Mitigation: M3 deliverable feeds audit prep.

### High
- **Upstream Herodotus divergence** — `codebase_refactor` branch (1690+/687- lines on our exact target files) moves incompatibly. We own the fork forever, or pay 4-6 weeks to rebase later. Mitigation: contact Herodotus team **before M1** to align roadmap.
- **62 GB PK operational** — distribution, multi-tenancy, machine RAM. Not a blocker but real ops cost. Mitigation: M4 includes PK distribution design.
- **Prove time unknown** — not measured. Could be hours per prove. Mitigation: M4 benchmark before committing to M5.

## 8. Audit Strategy

### Pre-audit (internal)
- M3 deliverable: padded FS soundness argument, reviewed by internal cryptographers.
- M1 deliverable: full constraint count + microbenchmarks.

### External audit (M7)
- Target firms: ABDK, Veridise, Trail of Bits, OpenZeppelin Crypto.
- Budget: **€150-300k**.
- Calendar: 8-12 weeks.
- Scope: full fork + Tezos kernel integration.
- **Caveat:** Herodotus base is unaudited (per their README disclaimer). External audit must cover both base + fork → cost likely upper end. Worth asking Herodotus to share any prior internal review.

### Re-audit policy
- Any change to FS handling, consistency check, or witness layout after M7 triggers a delta audit.

## 9. Team Requirements

### Required
- **1× Senior gnark/Go engineer** (Herodotus fork implementation). Must have shipped a non-trivial gnark circuit. ~4 months.
- **1× Cryptographer** (FS soundness argument, consistency check design, audit liaison). ~3 months part-time.
- **1× Senior Rust engineer** (stwo-cairo prover modifications, kernel integration). ~2 months.
- **0.5× Engineering manager** (coordination, audit liaison, vendor management).

### Helpful
- DevOps engineer for ceremony orchestration (1 month part-time).

## 10. Timeline & Cost Estimate

### Calendar
- Engineering critical path: 5-7 months.
- Audit overlap: starts mid-M5, ends 2-3 months after engineering complete.
- **Realistic total: 7-9 months from go-decision to mainnet ship.**

### Cost breakdown

| Item | Cost |
|---|---|
| Engineering (~9 person-months @ €15-20k/eng-month fully loaded) | **€135-180k** |
| Audit | **€150-300k** |
| Infrastructure (dev + ceremony GCP) | **€2-5k** |
| Contingency (20%) | **€60-100k** |
| **Total** | **€350-585k** |

## 11. Go/No-Go Criteria

### Hard gates (all must hold to proceed)
- [ ] **Budget approved.** ≥ €400k secured (engineering + audit + contingency).
- [ ] **Calendar approved.** 7-9 months acceptable for Tezos X mainnet roadmap.
- [ ] **Team staffed or contractor pipeline confirmed.** gnark + crypto + Rust roles identified.
- [ ] **Infrastructure budget confirmed.** Production prover machines (≥128 GB RAM) provisioned in Tezos node fleet.

Note: we deliberately do not predicate this on Herodotus team coordination. Their `codebase_refactor` branch diverges incompatibly (removes `logderivlookup`, which we need), the code is open source, and the audit cost is independent of upstream coordination. Fork stands alone.

### Recommended pre-launch validations
- [ ] **Prove time benchmark** on baseline (1 GCP day, ~€30): n2-highmem-16 + 62 GB PK, time to Prove one shielded_op.
- [ ] **Per-layer envelope re-validated** on shielded_op variants 2-3 (not just variant A): 1 day eng + €5 GCP.
- [ ] **Consistency check spike** (1 week eng): implement the check in PoC, validate ~57K constraints estimate.
- [ ] **PK distribution dry-run** (1 day): can we ship 62 GB to a prover via CDN in reasonable time?

## 12. Decision Framework

| Outcome of go/no-go review | Action |
|---|---|
| Herodotus has compatible roadmap | Pursue partnership; save €135-180k engineering, contribute to upstream |
| Herodotus indifferent or competitive | Full plan as specified, internalize the fork |
| Budget < €350k | Cancel; build per-proof automated setup pipeline as MVP (€50-100k) |
| Calendar < 6 months | Cancel; per-proof setup as interim, fork later |
| Audit budget unavailable | Cancel; the technical risk of an unaudited fork to soundness-critical code is not acceptable |
| All hard gates pass | **GO.** Kick off M1 immediately, M3 in parallel |

## 13. Open Questions

1. **What's Herodotus's roadmap?** Their `codebase_refactor` branch suggests active development. Are they planning the universal-shape feature? Pre-decision conversation is critical.
2. **Multi-program future?** This spec covers one program per setup. If the pool grows to multiple programs, do we accept K setups (one per program) or invest in recursive shape canonicalization (additional 4-6 months R&D)?
3. **Prove time SLO?** If prove takes 30+ minutes, what's the UX impact on shielded transactions? Worst-case ceiling for prove time?
4. **PK distribution model?** Pre-baked in prover image (cleaner) vs CDN download on first use (smaller image). Decide before M4.
5. **Trusted setup ceremony format?** Single-party (faster, more trust required) vs MPC-distributed (slower, less trust). Aligns with privacy proposal governance.

## Appendix A — PoC artifacts

- Modified Herodotus repo: `/tmp/stwo-gnark/` (local clone, ECDSA patch + 2 lifts + measure binary)
- Measurement logs: `/tmp/padded23.log`, `/tmp/padded4-mux.log`, `~/padded23-setup.log` (remote)
- 30 shielded_op proofs: `/tmp/shape-test/proofs_env/`
- Dump shape binary: `/home/saroupille/git/stwo-cairo/stwo_cairo_prover/target/release/dump_shape`

## Appendix B — Reference

- Herodotus stwo-gnark-verifier: https://github.com/HerodotusDev/stwo-gnark-verifier (frozen rev `dd44a6f6`)
- stwo-cairo: https://github.com/starkware-libs/stwo-cairo (rev `0a5e70b7` matched to circuit-data-gen branch)
- stwo-circuits (recursive verifier): https://github.com/starkware-libs/stwo-circuits (rev `2591775`)
- Tezos X privacy proposal: kb/zk references
- M1c findings (Cairo 1+ witness-driven shielded_op): `./M1c_FINDINGS.md`
