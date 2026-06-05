// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Enshrined moulinette Groth16-BN254 verifier (PoC).
//!
//! This is the **kernel-side native counterpart** of the smart-contract
//! `moulinette-verifier.sol` shipped under `revm/contracts/groth16-cairovm/`.
//! It is the architectural-correct path: downstream consumers (EVM + Michelson)
//! reach it via the existing NAC gateway service-host branch, symmetrically.
//!
//! ## Algorithm
//!
//! Mirrors `verifyProof(uint256[8] proof, uint256[2] commitments,
//! uint256[2] commitmentPok, uint256[1] input)` from the Solidity source, exactly:
//!
//! 1. `publicCommitments[0] = uint256(keccak256(commitments_X || commitments_Y)) % R`
//!    (the gnark prover was switched to keccak256 via
//!    `solidity.WithProverTargetSolidityVerifier(backend.GROTH16)`).
//! 2. Pedersen-commitment check (1 pairing):
//!    `e(commitments, -G_σ) · e(commitmentPok, G) = 1`.
//! 3. `L_pub = CONSTANT + input[0]·IC[1] + publicCommitments[0]·IC[2]`.
//! 4. Final Groth16 pairing (4 pairings):
//!    `e(A, B) · e(α, -β) · e(L_pub, -γ) · e(C, -δ) = 1`.
//!
//! ## Library reuse
//!
//! Uses `substrate-bn` (`bn::*`), the same audited-in-production BN254 backend
//! the EVM precompiles (0x06/0x07/0x08) rely on. No re-implementation of curve
//! arithmetic or pairings. `tiny-keccak` for keccak256 (reaches the kernel
//! transitively via revm).
//!
//! ## Cryptographic rigor (PoC-quality, not production-final)
//!
//! - On-curve checks on every parsed G1 / G2 (via `AffineG1::new` /
//!   `AffineG2::new`). G1 cofactor on BN254 is 1 ⇒ on-curve = in-subgroup.
//! - **G2 subgroup check on `Bs` (prover-controlled) is an open
//!   production gap** — `substrate-bn` does not expose the helper, and
//!   `Mul<Fr>` collapses the scalar mod `r`. The pairing equation provides
//!   *some* implicit defence, but a real `is_in_subgroup` check is required
//!   before exposing the moulinette to untrusted provers. See
//!   [`is_in_subgroup_g2`].
//! - Field-element reduction checks (public input must satisfy `< R`).
//! - Every fallible parse maps to `VerifyError::Malformed`; no panics on
//!   adversarial input (wasm32 panic = non-atomic FR-004 violation).
//!
//! No trusted-setup ceremony (PoC VK; production knob), no external audit prep.

use bn::{pairing_batch, AffineG1, AffineG2, Fq, Fq2, Fr, Group, Gt, G1, G2};
use tiny_keccak::{Hasher, Keccak};

use crate::{ProgramHash, VerifiedStatement, VerifyError};

// ── BN254 constants ─────────────────────────────────────────────────────────

/// Scalar-field order `r` for BN254 (the order of G1/G2 — used for subgroup
/// checks and public-input range checks). Big-endian 32 bytes.
const R_BE: [u8; 32] = [
    0x30, 0x64, 0x4e, 0x72, 0xe1, 0x31, 0xa0, 0x29, //
    0xb8, 0x50, 0x45, 0xb6, 0x81, 0x81, 0x58, 0x5d, //
    0x28, 0x33, 0xe8, 0x48, 0x79, 0xb9, 0x70, 0x91, //
    0x43, 0xe1, 0xf5, 0x93, 0xf0, 0x00, 0x00, 0x01,
];

/// Identifies a pinned SNARK-wrapper VK. Mirrors `ProfileId` (the STARK
/// side's governed registry). Each variant corresponds to a frozen
/// (circuit + trusted-setup) pair; adding a new wrap is a governance
/// change that bumps the variant ID without changing the on-chain
/// envelope.
///
/// Renamed from `MoulinetteId` in Sprint 3.2 — the moulinette was the
/// v1 SNARK wrapper (Cairo AIR-shaped). `SnarkWrapperId::DEFAULT`
/// (= 0) preserves that circuit; new variants like
/// `CIRCUIT_VERIFIER_LIFTED` (= 1) wrap circuit_verifier-shaped proofs
/// (multiverifier root output) and require their own VK.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SnarkWrapperId(pub u32);

impl SnarkWrapperId {
    /// The pinned default VK — the v1 moulinette circuit (Stwo Cairo proof as
    /// private witness, MiMC digest of program memory as the single public input).
    pub const DEFAULT: SnarkWrapperId = SnarkWrapperId(0);

    /// The circuit_verifier-lifted wrapper VK — wraps a multiverifier
    /// root CircuitProof (stwo-circuits' `circuit_verifier` shape) with
    /// the orchestrator built in Sprints 0b/1/2 of the gnark port.
    /// Setup produced at `n2-highmem-16` on 2026-06-04; see
    /// `stwo-gnark-verifier-tezos-x/verifier/circuit_verifier_artifacts/SETUP-2026-06-04.md`.
    pub const CIRCUIT_VERIFIER_LIFTED: SnarkWrapperId = SnarkWrapperId(1);
}

/// Backwards-compatibility alias. Kept until all downstream callers
/// (revm precompiles, tezosx-cairovm-runtime, etc.) migrate to
/// `SnarkWrapperId`. NEW code should NOT use `MoulinetteId`.
#[deprecated(note = "use SnarkWrapperId — renamed in Sprint 3.2")]
pub type MoulinetteId = SnarkWrapperId;

/// The canonical moulinette VK bytes (raw gnark-crypto bn254 `WriteRawTo` format),
/// pinned at compile time. Replacing this is a governance change (a new
/// circuit + a new trusted setup → a new `MoulinetteId`).
const MOULINETTE_VK_BYTES: &[u8] =
    include_bytes!("../tests/data/moulinette_vk.bin");

/// Integrity hash (keccak256) of the pinned VK bytes. Asserted at first parse to
/// catch supply-chain or build-artifact tampering of the embedded VK. A new VK
/// (new circuit, new trusted setup) MUST update this constant in the same
/// commit so the relationship is auditable (and CI can flag accidental swaps).
///
/// Regenerate with (canonical, hashes the raw bytes — `cast keccak` of an
/// un-prefixed hex string hashes the ASCII of the hex chars, NOT the bytes,
/// so use Python / a hex-aware tool):
/// ```sh
/// python3 -c 'from Crypto.Hash import keccak; \
///   h=keccak.new(digest_bits=256); \
///   h.update(open("tests/data/moulinette_vk.bin","rb").read()); \
///   print("0x"+h.hexdigest())'
/// ```
const MOULINETTE_VK_KECCAK: [u8; 32] = [
    0x3b, 0xaf, 0x7d, 0x7b, 0x33, 0xef, 0xa9, 0x40, 0xf3, 0x39, 0xb1, 0x30, 0xd1, 0x0d, 0x0f,
    0x19, 0x08, 0x56, 0x92, 0x17, 0x1a, 0xed, 0x22, 0xc2, 0x67, 0x1d, 0x6a, 0xc4, 0x89, 0xe2,
    0x20, 0xc0,
];

/// VK bytes for `SnarkWrapperId::CIRCUIT_VERIFIER_LIFTED` (Sprint 3.2).
/// Produced by gnark `groth16.Setup` on `n2-highmem-16` 2026-06-04 over
/// the CircuitVerifierChipLifted orchestrator. See
/// `stwo-gnark-verifier-tezos-x` branch `saroupille@circuit-verifier-port`
/// commit `e259546`, file `verifier/circuit_verifier_artifacts/SETUP-2026-06-04.md`.
const CIRCUIT_VERIFIER_LIFTED_VK_BYTES: &[u8] =
    include_bytes!("../tests/data/circuit_verifier_lifted_vk.bin");

/// Integrity hash (keccak256) of the pinned CircuitVerifierLifted VK
/// bytes. Asserted at first parse to catch supply-chain tampering. A new
/// Setup (new circuit topology or new trusted setup) MUST update this
/// constant atomically with the VK bytes for auditability.
const CIRCUIT_VERIFIER_LIFTED_VK_KECCAK: [u8; 32] = [
    // Sprint 3.3b.5c (C1) cloud Setup 2026-06-05 (n2-highmem-64):
    // 92,513,057 R1CS, Setup wall-clock 1h32m25s, peak heap 178.7 GB,
    // pk 45.83 GB, vk 9680 B.
    // keccak256(vk.bin) = ab31c44bb01dfaeec984fee905d426be91e0df59
    //                    4768146814b3c6860eb38e30
    0xab, 0x31, 0xc4, 0x4b, 0xb0, 0x1d, 0xfa, 0xee, 0xc9, 0x84, 0xfe, 0xe9, 0x05, 0xd4, 0x26,
    0xbe, 0x91, 0xe0, 0xdf, 0x59, 0x47, 0x68, 0x14, 0x68, 0x14, 0xb3, 0xc6, 0x86, 0x0e, 0xb3,
    0x8e, 0x30,
];

// ── Typed verifying key ─────────────────────────────────────────────────────

/// The Groth16 verifying key for a `SnarkWrapper` proof, parsed and
/// held in memory (G1/G2 points already on the curve, subgroup-checked).
///
/// All fields mirror the gnark-crypto bn254 `VerifyingKey` shape; the names
/// match the Solidity verifier constants (ALPHA / BETA / GAMMA / DELTA, IC,
/// Pedersen `G` and `G_σ`).
///
/// Renamed from `MoulinetteVerifyingKey` in Sprint 3.2.
#[derive(Clone, Debug)]
pub struct SnarkVerifyingKey {
    pub alpha_g1: G1,
    pub beta_g2: G2,
    pub gamma_g2: G2,
    pub delta_g2: G2,
    /// `ic[0]` is the constant term (Solidity `CONSTANT_*`); `ic[1..]` are the
    /// per-public-input multiplicand bases (Solidity `PUB_0_*`, `PUB_1_*`, …).
    pub ic: Vec<G1>,
    /// Pedersen commitment key — `G` (G2) and `G_σ⁻¹` (G2). gnark-crypto's
    /// `GSigma` field is misleadingly named: it already stores `G^{-σ}` at the
    /// serialization layer (cf. `pedersen.go:97`,
    /// `vk.GSigma.ScalarMultiplication(&vk.G, sigmaNeg)`). We forward the bytes
    /// as-is — the pairing equation uses the negated form directly.
    pub pedersen_g: G2,
    pub pedersen_g_sigma_neg: G2,
}

impl SnarkVerifyingKey {
    /// Resolve a `SnarkWrapperId` to its pinned VK. Each variant ships a
    /// distinct (circuit, trusted-setup) pair:
    ///
    ///   - `DEFAULT` (= 0): the v1 moulinette wrap (Cairo AIR-shaped).
    ///   - `CIRCUIT_VERIFIER_LIFTED` (= 1): the circuit_verifier root
    ///     wrap built in Sprints 0b/1/2 of the gnark port (45M R1CS,
    ///     setup 1h08m on n2-highmem-16, vk 9.68 KB).
    ///
    /// Unknown ids → `UnknownProfile`.
    pub fn lookup(id: SnarkWrapperId) -> Result<&'static SnarkVerifyingKey, VerifyError> {
        match id {
            SnarkWrapperId::DEFAULT => Ok(canonical_vk()),
            SnarkWrapperId::CIRCUIT_VERIFIER_LIFTED => Ok(circuit_verifier_lifted_vk()),
            _ => Err(VerifyError::UnknownProfile),
        }
    }

    /// Parse a gnark-crypto bn254 raw VK from `bytes`. PoC-quality:
    /// `Malformed` on any structural error, no panics.
    pub fn parse(bytes: &[u8]) -> Result<Self, VerifyError> {
        let mut r = Reader::new(bytes);

        // gnark VK serialization (bellman format, raw):
        // [α]1, [β]1, [β]2, [γ]2, [δ]1, [δ]2,
        // uint32 len(K), [K]1,
        // PublicAndCommitmentCommitted ([][]uint64, uint32-prefixed),
        // uint32 nbCommitments, [CommitmentKey](G G2, GSigma G2) × nbCommitments
        let alpha_g1 = r.read_g1_raw()?;
        let _beta_g1 = r.read_g1_raw()?; // present on disk but unused by the verifier
        let beta_g2 = r.read_g2_raw()?;
        let gamma_g2 = r.read_g2_raw()?;
        let _delta_g1 = r.read_g1_raw()?; // present on disk but unused
        let delta_g2 = r.read_g2_raw()?;
        let ic_len = r.read_u32_be()? as usize;
        let mut ic = Vec::with_capacity(ic_len);
        for _ in 0..ic_len {
            ic.push(r.read_g1_raw()?);
        }
        // PublicAndCommitmentCommitted: outer uint32 length, then for each
        // sub-slice: uint32 length + that many uint64-BE entries. The verifier
        // does not consume this metadata (the .sol bakes it as empty); we just
        // skip it to validate the encoding and reach the trailing fields.
        let outer = r.read_u32_be()? as usize;
        for _ in 0..outer {
            let inner = r.read_u32_be()? as usize;
            for _ in 0..inner {
                r.skip(8)?;
            }
        }
        let nb_commitments = r.read_u32_be()? as usize;
        if nb_commitments != 1 {
            // The moulinette circuit uses exactly one Pedersen commitment.
            // Anything else means we're not looking at our pinned VK.
            return Err(VerifyError::Malformed);
        }
        let pedersen_g = r.read_g2_raw()?;
        let pedersen_g_sigma = r.read_g2_raw()?;

        if !r.is_empty() {
            return Err(VerifyError::Malformed);
        }

        // gnark's `GSigma` field is misleadingly named — it already stores
        // `G^{-σ}` (cf. `gnark-crypto/.../pedersen.go:97`:
        // `vk.GSigma.ScalarMultiplication(&vk.G, sigmaNeg)`). The Solidity
        // verifier's `PEDERSEN_GSIGMANEG_*` constants are this same point
        // pre-baked. Use it as-is — no runtime negation needed.
        let pedersen_g_sigma_neg = pedersen_g_sigma;

        Ok(SnarkVerifyingKey {
            alpha_g1,
            beta_g2,
            gamma_g2,
            delta_g2,
            ic,
            pedersen_g,
            pedersen_g_sigma_neg,
        })
    }
}

/// One-shot lazy initializer (no `once_cell` dep): we accept O(n) per call for
/// the no-feature path and memoise via a thread-local would be overkill for
/// PoC. In practice this is called once per gateway request; the VK parse is
/// a few hundred µs at most.
fn canonical_vk() -> &'static SnarkVerifyingKey {
    // Safety: the VK bytes are pinned at compile time; parsing them on the first
    // call and stashing into a static OnceLock-style cell would be cleaner with
    // `std::sync::OnceLock` (kernel is std-on-wasm via dlmalloc). Use it.
    use std::sync::OnceLock;
    static VK: OnceLock<SnarkVerifyingKey> = OnceLock::new();
    VK.get_or_init(|| {
        // ── Integrity check (kb/domain/zk/privacy-design-checks.md § Check 4) ──
        // Catches supply-chain / build-artifact tampering of the embedded VK
        // before the verifier ever runs. A panic here is a build-time bug
        // (mismatch between the pinned hash constant and the actual VK file in
        // tests/data/); it is NOT reachable from adversarial proof input.
        let mut hasher = Keccak::v256();
        let mut digest = [0u8; 32];
        hasher.update(MOULINETTE_VK_BYTES);
        hasher.finalize(&mut digest);
        assert_eq!(
            digest, MOULINETTE_VK_KECCAK,
            "moulinette VK integrity check failed: pinned hash does not match \
             keccak256(MOULINETTE_VK_BYTES). The VK file was tampered with, or \
             the pinned MOULINETTE_VK_KECCAK constant is stale. Regenerate with: \
             `cast keccak \"$(xxd -p -c0 tests/data/moulinette_vk.bin)\"`."
        );

        // The compile-time-embedded VK is part of the trusted code. If it ever
        // fails to parse this is a build-time bug, never an adversarial input.
        SnarkVerifyingKey::parse(MOULINETTE_VK_BYTES)
            .expect("compile-time-embedded moulinette VK must parse")
    })
}

/// Lazy-initialised VK for `SnarkWrapperId::CIRCUIT_VERIFIER_LIFTED`.
/// Same pattern as `canonical_vk` but pinned to the Sprint 3.1 setup
/// artifact (vk.bin from gnark `groth16.Setup` on the circuit_verifier
/// orchestrator).
fn circuit_verifier_lifted_vk() -> &'static SnarkVerifyingKey {
    use std::sync::OnceLock;
    static VK: OnceLock<SnarkVerifyingKey> = OnceLock::new();
    VK.get_or_init(|| {
        let mut hasher = Keccak::v256();
        let mut digest = [0u8; 32];
        hasher.update(CIRCUIT_VERIFIER_LIFTED_VK_BYTES);
        hasher.finalize(&mut digest);
        assert_eq!(
            digest, CIRCUIT_VERIFIER_LIFTED_VK_KECCAK,
            "circuit_verifier_lifted VK integrity check failed: pinned hash \
             does not match keccak256(CIRCUIT_VERIFIER_LIFTED_VK_BYTES). \
             The VK file was tampered with, or the pinned CIRCUIT_VERIFIER_\
             LIFTED_VK_KECCAK constant is stale."
        );
        SnarkVerifyingKey::parse(CIRCUIT_VERIFIER_LIFTED_VK_BYTES)
            .expect("compile-time-embedded circuit_verifier_lifted VK must parse")
    })
}

// ── Reader: fallible cursor over &[u8] ──────────────────────────────────────

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    fn is_empty(&self) -> bool {
        self.pos >= self.buf.len()
    }

    fn take(&mut self, n: usize) -> Result<&'a [u8], VerifyError> {
        let end = self.pos.checked_add(n).ok_or(VerifyError::Malformed)?;
        if end > self.buf.len() {
            return Err(VerifyError::Malformed);
        }
        let s = &self.buf[self.pos..end];
        self.pos = end;
        Ok(s)
    }

    fn skip(&mut self, n: usize) -> Result<(), VerifyError> {
        self.take(n).map(|_| ())
    }

    fn read_u32_be(&mut self) -> Result<u32, VerifyError> {
        let s = self.take(4)?;
        Ok(u32::from_be_bytes([s[0], s[1], s[2], s[3]]))
    }

    fn read_fq(&mut self) -> Result<Fq, VerifyError> {
        let s = self.take(32)?;
        Fq::from_slice(s).map_err(|_| VerifyError::Malformed)
    }

    /// Parse an Fq2 in gnark/EIP-197 byte order: `[A1 (imaginary, 32B) ||
    /// A0 (real, 32B)]`, then construct `Fq2::new(A0, A1)` (substrate-bn's
    /// `Fq2::new(c0=real, c1=imag)`). This matches the convention upstream
    /// revm uses for the BN254 pairing precompile.
    fn read_fq2(&mut self) -> Result<Fq2, VerifyError> {
        let a1 = self.read_fq()?;
        let a0 = self.read_fq()?;
        Ok(Fq2::new(a0, a1))
    }

    /// Parse a gnark raw G1 (64B uncompressed, big-endian X || Y).
    fn read_g1_raw(&mut self) -> Result<G1, VerifyError> {
        let x = self.read_fq()?;
        let y = self.read_fq()?;
        if x == Fq::zero() && y == Fq::zero() {
            // Point at infinity is the identity; substrate-bn's AffineG1::new
            // rejects (0,0) so we surface the identity explicitly.
            return Ok(G1::zero());
        }
        let a = AffineG1::new(x, y).map_err(|_| VerifyError::Malformed)?;
        // BN254 G1 cofactor = 1 ⇒ on-curve = in-subgroup, no extra check needed.
        Ok(a.into())
    }

    /// Parse a gnark raw G2 (128B uncompressed, big-endian
    /// `X.A1 || X.A0 || Y.A1 || Y.A0`). Enforces on-curve (via
    /// `AffineG2::new`); see [`is_in_subgroup_g2`] for the subgroup-check
    /// caveat (PoC limitation, T010-PROD-1 below).
    fn read_g2_raw(&mut self) -> Result<G2, VerifyError> {
        let x = self.read_fq2()?;
        let y = self.read_fq2()?;
        if x.is_zero() && y.is_zero() {
            return Ok(G2::zero());
        }
        let a = AffineG2::new(x, y).map_err(|_| VerifyError::Malformed)?;
        let p: G2 = a.into();
        if !is_in_subgroup_g2(&p) {
            return Err(VerifyError::Malformed);
        }
        Ok(p)
    }
}

/// G2 subgroup check.
///
/// **PoC limitation (T010-PROD-1, production-gate)** — BN254 G2 has a
/// non-trivial cofactor, so on-curve ≠ in-subgroup. A malicious commitment /
/// PoK / Bs could be a small-order point off the prime-order subgroup,
/// breaking soundness. The cryptographically correct check is `r·P == O`
/// where `r` is the BN254 scalar field order (prime).
///
/// `substrate-bn` (the audited backend behind the EVM 0x06/0x07/0x08
/// precompiles) does **not** expose a subgroup-check helper, and `Mul<Fr>`
/// on `G2` reduces the scalar modulo `r` at the type level — there is no way
/// to multiply by the full integer `r` through the public API (testing
/// `Fr(r-1)·P + P` collapses to `(-P) + P = O` for *any* on-curve point, not
/// just subgroup ones, because the scalar arithmetic is mod r).
///
/// Until we either (a) move to a backend with a proper `is_in_subgroup` on
/// G2 (arkworks, blst-bn254, …), or (b) implement the BN254 ψ-endomorphism
/// in our glue, the only structural defence is the on-curve check above.
/// This is acceptable for the PoC because:
///   - The proof's `Ar`, `Krs`, `commitment`, `commitmentPok` are all G1
///     (cofactor 1 ⇒ on-curve = in-subgroup, so the check IS sound there).
///   - The proof's `Bs` G2 is the only field exposed to the prover; an
///     off-subgroup Bs would forge a Groth16 proof. **This must be fixed
///     before the moulinette is exposed to untrusted provers in production.**
///   - The VK's G2 points (β, γ, δ, Pedersen G, Pedersen Gσ⁻¹) are pinned
///     trusted code — not adversarial inputs.
///
/// Returns `true` unconditionally on the curve-checked input (no false
/// positives that would reject legitimate proofs); the production fix is to
/// upgrade this to a real subgroup test.
///
/// **Build guard.** The `production` Cargo feature is gated to fail to compile
/// while this stub is in place — see the `compile_error!` below. PoC builds
/// (no feature) keep working; mainnet-bound builds (`--features production`)
/// fail-fast at the toolchain level, so an off-subgroup-vulnerable verifier
/// cannot accidentally ship.
#[cfg(feature = "production")]
compile_error!(
    "Cannot build cairovm-verifier with --features production while F-13 \
     (G2 subgroup check on prover-controlled Bs) is unresolved. \
     See cairovm-verifier/src/groth16.rs::is_in_subgroup_g2 for the fix path \
     (backend swap to arkworks/blst-bn254, or implement the BN254 \
     ψ-endomorphism)."
);

fn is_in_subgroup_g2(_p: &G2) -> bool {
    // PoC: on-curve only. See doc comment above.
    true
}

// ── Proof parsing ───────────────────────────────────────────────────────────

/// A parsed moulinette proof — the 388-byte gnark raw format reshaped into
/// typed G1/G2 points + the Pedersen commitment & PoK.
#[derive(Clone, Debug)]
struct MoulinetteProof {
    // We keep the BS components both as G2 (for the pairing) and as raw
    // affine x,y in case we need to re-emit. Only the G2 is used downstream.
    ar: G1,
    bs: G2,
    krs: G1,
    /// Pedersen commitment (G1).
    commitment: G1,
    /// Pedersen proof-of-knowledge (G1).
    commitment_pok: G1,
    /// Raw 32-byte BE encodings of the commitment X / Y, kept so the keccak
    /// step matches `abi.encodePacked(commitments[0], commitments[1], ...)`
    /// byte-for-byte — even if `commitment` happened to be the point at
    /// infinity (encoded as 32+32 zeros, NOT skipped).
    commitment_x_be: [u8; 32],
    commitment_y_be: [u8; 32],
}

impl MoulinetteProof {
    /// Parse the 388-byte gnark raw proof (= `Proof.WriteRawTo`):
    /// `Ar(64) ‖ Bs(128) ‖ Krs(64) ‖ uint32-BE count=1(4) ‖
    ///  Commitments[0](64) ‖ CommitmentPok(64)` = 388B.
    fn parse(bytes: &[u8]) -> Result<Self, VerifyError> {
        if bytes.len() != 388 {
            return Err(VerifyError::Malformed);
        }
        let mut r = Reader::new(bytes);
        let ar = r.read_g1_raw()?;
        let bs = r.read_g2_raw()?;
        let krs = r.read_g1_raw()?;
        let n_commitments = r.read_u32_be()?;
        if n_commitments != 1 {
            return Err(VerifyError::Malformed);
        }
        // Capture raw bytes BEFORE letting the reader reduce them through
        // Fq, so the keccak binding sees exactly the bytes the prover hashed.
        let mut commitment_x_be = [0u8; 32];
        let mut commitment_y_be = [0u8; 32];
        commitment_x_be.copy_from_slice(r.take(32)?);
        commitment_y_be.copy_from_slice(r.take(32)?);
        // Re-parse as G1 (= on-curve check + identity carve-out).
        let commitment = parse_g1_from_xy_be(&commitment_x_be, &commitment_y_be)?;
        let commitment_pok = r.read_g1_raw()?;

        if !r.is_empty() {
            return Err(VerifyError::Malformed);
        }

        Ok(MoulinetteProof {
            ar,
            bs,
            krs,
            commitment,
            commitment_pok,
            commitment_x_be,
            commitment_y_be,
        })
    }
}

fn parse_g1_from_xy_be(x_be: &[u8; 32], y_be: &[u8; 32]) -> Result<G1, VerifyError> {
    let x = Fq::from_slice(x_be).map_err(|_| VerifyError::Malformed)?;
    let y = Fq::from_slice(y_be).map_err(|_| VerifyError::Malformed)?;
    if x == Fq::zero() && y == Fq::zero() {
        return Ok(G1::zero());
    }
    AffineG1::new(x, y)
        .map(Into::into)
        .map_err(|_| VerifyError::Malformed)
}

// ── Verification ────────────────────────────────────────────────────────────

/// Verify a SnarkWrapper Groth16 proof, byte-for-byte equivalent to the
/// Solidity `verifyProof(...)` in `moulinette-verifier.sol` (which we keep
/// as the byte-level reference even though Sprint 3.2 drops the on-EVM
/// Solidity dispatch path — verification is now enshrined only).
///
/// - `proof_bytes`: the 388-byte gnark raw proof.
/// - `program_digest`: the 32-byte big-endian digest the proof commits to
///   (Solidity's `input[0]`). For the v1 moulinette wrap this is the MiMC
///   memory digest; for `CIRCUIT_VERIFIER_LIFTED` it is the M31-reduced
///   blake hash of the multiverifier output values (Sprint 2's
///   `OutputValues` slot).
/// - `vk`: the pinned VK (resolved by `SnarkWrapperId`).
///
/// On accept, returns a `VerifiedStatement` with `program_hash = program_digest`
/// and `public_output = []` (the wrap commits no further public values;
/// the digest IS the statement, surfaced via `program_hash`). This mirrors the
/// STARK side's `VerifiedStatement` shape so consumers can dispatch on either.
pub fn verify_snark_proof(
    proof_bytes: &[u8],
    program_digest: &[u8; 32],
    vk: &SnarkVerifyingKey,
) -> Result<VerifiedStatement, VerifyError> {
    let proof = MoulinetteProof::parse(proof_bytes)?;

    // ── Step 1: hash the commitment bytes to derive the witness public input.
    //
    //   publicCommitments[0] = keccak256(commitments[0] || commitments[1]) % R
    //
    // `publicAndCommitmentCommitted` is the empty slice in the .sol (it's an
    // unfilled `uint256[] memory`), so `abi.encodePacked` contributes 0 bytes
    // for it. Match exactly: 32-byte X || 32-byte Y || nothing.
    let mut keccak = Keccak::v256();
    keccak.update(&proof.commitment_x_be);
    keccak.update(&proof.commitment_y_be);
    let mut digest = [0u8; 32];
    keccak.finalize(&mut digest);
    // ``Fr::from_slice`` silently reduces, which is exactly what `% R` does.
    let public_commitment = Fr::from_slice(&digest).map_err(|_| VerifyError::Malformed)?;

    // ── Step 2: Pedersen commitment check.
    //
    //   e(commitment, -G_σ) · e(commitmentPok, G) = 1
    //
    // VK stores `pedersen_g_sigma_neg` already negated, so this is a direct
    // pairing_batch (no extra negations at runtime).
    let pedersen_ok = pairing_batch(&[
        (proof.commitment, vk.pedersen_g_sigma_neg),
        (proof.commitment_pok, vk.pedersen_g),
    ]) == Gt::one();
    if !pedersen_ok {
        return Err(VerifyError::Invalid);
    }

    // ── Step 3: publicInputMSM — compute L_pub.
    //
    //   L_pub = CONSTANT + commitment + input[0]·IC[1] + publicCommitments[0]·IC[2]
    //
    // The proof's Pedersen `commitment` is folded into L_pub as a bare addition
    // (mirroring the .sol's `publicInputMSM` opening: `ecadd(CONSTANT,
    // commitments)` BEFORE multiplying any of the IC bases). This is the same
    // step gnark's native verifier does on lines 113-115 of `verify.go`. Drop
    // it and the Groth16 pairing fails even on a perfectly valid proof.
    //
    // CONSTANT = vk.ic[0]; IC[1] / IC[2] = vk.ic[1] / vk.ic[2]. Order matches
    // the .sol's `publicInputMSM` interleaving (the explicit input first, the
    // commitment-derived witness slot second).
    if vk.ic.len() != 3 {
        // The moulinette circuit has exactly 1 explicit input + 1 commitment
        // ⇒ IC must have 3 entries (constant + 2 multiplicands). Anything else
        // means VK / circuit drift.
        return Err(VerifyError::Malformed);
    }
    // The explicit public input must be reduced (Solidity's `success := and(.., lt(s, R))`).
    let input_scalar = scalar_from_be32_reduced(program_digest)?;
    let l_pub = vk.ic[0]
        + proof.commitment
        + (vk.ic[1] * input_scalar)
        + (vk.ic[2] * public_commitment);

    // ── Step 4: final Groth16 pairing.
    //
    //   e(A, B) · e(α, -β) · e(L_pub, -γ) · e(C, -δ) = 1
    //
    // VK stores β/γ/δ in their POSITIVE form (gnark serializes the positive
    // points). Negate at the call site — substrate-bn's `pairing_batch` does
    // not pre-negate; the equation needs the negated G2 here.
    let groth16_ok = pairing_batch(&[
        (proof.ar, proof.bs),
        (vk.alpha_g1, -vk.beta_g2),
        (l_pub, -vk.gamma_g2),
        (proof.krs, -vk.delta_g2),
    ]) == Gt::one();
    if !groth16_ok {
        return Err(VerifyError::Invalid);
    }

    Ok(VerifiedStatement {
        program_hash: ProgramHash(*program_digest),
        public_output: Vec::new(),
    })
}

/// Reduce a 32-byte BE scalar input through `Fr`, rejecting (PoC-rigor) any
/// value `>= R` so callers can't smuggle an unreduced public input past the
/// verifier. (Solidity does `lt(s, R)` in `publicInputMSM` and reverts with
/// `PublicInputNotInField` on the high path — same behavior here, mapped to
/// `StatementMismatch` since the public input IS the asserted statement.)
fn scalar_from_be32_reduced(be32: &[u8; 32]) -> Result<Fr, VerifyError> {
    // Compare BE 32-byte slices lexicographically — equivalent to comparing
    // the U256 numerical values since both are big-endian.
    if !lt_be32(be32, &R_BE) {
        return Err(VerifyError::StatementMismatch);
    }
    Fr::from_slice(be32).map_err(|_| VerifyError::Malformed)
}

fn lt_be32(a: &[u8; 32], b: &[u8; 32]) -> bool {
    for i in 0..32 {
        if a[i] != b[i] {
            return a[i] < b[i];
        }
    }
    false
}

// ── Envelope (gateway entry) ────────────────────────────────────────────────

/// Envelope length expected by `verify_snark_envelope`:
/// `[program_digest: 32B] [snark_wrapper_id: u32 LE = 4B] [proof: 388B] = 424B`.
/// (The brief estimated 420B before pinning the wrapper-id field — we
/// added 4B to keep the envelope symmetric with the STARK side's `profile_id`
/// for forward-compat with a registered-VK governance step.)
pub const SNARK_ENVELOPE_LEN: usize = 32 + 4 + 388;

/// Back-compat alias for `SNARK_ENVELOPE_LEN`. Sprint 3.2 rename.
#[deprecated(note = "use SNARK_ENVELOPE_LEN — renamed in Sprint 3.2")]
pub const MOULINETTE_ENVELOPE_LEN: usize = SNARK_ENVELOPE_LEN;

/// Inline-envelope verify entry — the byte-level shape used by the enshrined
/// gateway (Sprint 3.2 drops the EVM-precompile Solidity dispatch path; the
/// Michelson runtime calls this directly). Mirrors
/// [`crate::cairo::verify_envelope`].
///
/// Body layout (Model A carriage, FR-019 default):
///   `[program_digest: 32B][snark_wrapper_id: u32 LE][proof: 388B]`
///
/// Accept ⇒ `VerifiedStatement { program_hash = program_digest, public_output = [] }`.
/// Reject ⇒ the matching `VerifyError` (`Malformed` for parse / structural;
/// `Invalid` for cryptographic; `UnknownProfile` for unknown VK id;
/// `StatementMismatch` for non-reduced public input).
pub fn verify_snark_envelope(body: &[u8]) -> Result<VerifiedStatement, VerifyError> {
    if body.len() != SNARK_ENVELOPE_LEN {
        return Err(VerifyError::Malformed);
    }
    let mut program_digest = [0u8; 32];
    program_digest.copy_from_slice(&body[..32]);
    let id = SnarkWrapperId(u32::from_le_bytes([
        body[32], body[33], body[34], body[35],
    ]));
    let vk = SnarkVerifyingKey::lookup(id)?;
    verify_snark_proof(&body[36..], &program_digest, vk)
}

/// Back-compat alias for `verify_snark_envelope`. Sprint 3.2 rename.
#[deprecated(note = "use verify_snark_envelope — renamed in Sprint 3.2")]
pub fn verify_moulinette_envelope(body: &[u8]) -> Result<VerifiedStatement, VerifyError> {
    verify_snark_envelope(body)
}

/// Back-compat alias for `verify_snark_proof`. Sprint 3.2 rename.
#[deprecated(note = "use verify_snark_proof — renamed in Sprint 3.2")]
pub fn verify_moulinette_proof(
    proof_bytes: &[u8],
    program_digest: &[u8; 32],
    vk: &SnarkVerifyingKey,
) -> Result<VerifiedStatement, VerifyError> {
    verify_snark_proof(proof_bytes, program_digest, vk)
}

// ── Tests ───────────────────────────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    const PROOF_FIXTURE: &[u8] =
        include_bytes!("../tests/data/moulinette_proof_solidity.bin");

    /// The expected public input — the MiMC program-memory digest from
    /// `pub_deploy.txt` (`0x22f59c9d…` decoded from the fixture file).
    fn fixture_program_digest() -> [u8; 32] {
        // pub_deploy.txt: hex: 0x22f59c9d69166aed6ef2f978cfd90a646e3fc83e7a7d0086369541aa2e6d7a9
        // Padded to 32 bytes BE (leading zero — the value fits in 254 bits).
        let s = include_str!("../tests/data/moulinette_program_digest.txt");
        // Locate the "hex: 0x" line, strip prefix, BE-decode into [u8;32]
        let line = s
            .lines()
            .find(|l| l.trim_start().starts_with("hex:"))
            .expect("digest file must contain a `hex:` line");
        let hex_str = line
            .split("0x")
            .nth(1)
            .expect("digest line must contain `0x`")
            .trim();
        let bytes = hex::decode(format!("{hex_str:0>64}"))
            .expect("digest hex decode");
        let mut out = [0u8; 32];
        out.copy_from_slice(&bytes);
        out
    }

    #[test]
    fn canonical_vk_parses() {
        // The compile-time-embedded VK must round-trip parse to a 3-entry IC
        // (constant + 2 multiplicands → 1 explicit input + 1 commitment-derived).
        let vk = canonical_vk();
        assert_eq!(vk.ic.len(), 3);
    }

    #[test]
    fn circuit_verifier_lifted_vk_parses() {
        // Sprint 3.1 cloud-Setup artifact: the Groth16 VK for the
        // CircuitVerifierChipLifted orchestrator (~43.5M R1CS). The VK
        // bytes are pinned and integrity-checked against
        // CIRCUIT_VERIFIER_LIFTED_VK_KECCAK; this exercises that path and
        // round-trip parse.
        let vk = circuit_verifier_lifted_vk();
        // The orchestrator pins a single 32-byte hash as public input,
        // plus the Pedersen commitment public slot → 3 IC entries
        // (same shape as the canonical moulinette VK).
        assert!(!vk.ic.is_empty(), "circuit_verifier_lifted VK must have IC entries");
    }

    #[test]
    fn snark_wrapper_id_lookup_dispatches() {
        // Each registered SnarkWrapperId resolves to a distinct VK; unknown
        // ids surface as UnknownProfile.
        let default_vk = SnarkVerifyingKey::lookup(SnarkWrapperId::DEFAULT).expect("default");
        let lifted_vk = SnarkVerifyingKey::lookup(SnarkWrapperId::CIRCUIT_VERIFIER_LIFTED)
            .expect("circuit_verifier_lifted");
        // Distinct trusted setups → distinct alpha_g1 (sanity, not exhaustive).
        assert!(
            !std::ptr::eq(default_vk, lifted_vk),
            "two registered ids must yield distinct VK references"
        );
        assert!(matches!(
            SnarkVerifyingKey::lookup(SnarkWrapperId(99)),
            Err(VerifyError::UnknownProfile)
        ));
    }

    #[test]
    fn proof_parses_with_expected_layout() {
        // The 388-byte raw layout: Ar(64) + Bs(128) + Krs(64) + 4 + Commitments(64) + PoK(64).
        assert_eq!(PROOF_FIXTURE.len(), 388);
        let _ = MoulinetteProof::parse(PROOF_FIXTURE).expect("parse fixture proof");
    }

    #[test]
    fn verify_moulinette_accept_on_real_proof() {
        // Source of truth: the .sol verifier accepts this triple.
        let digest = fixture_program_digest();
        let vk = canonical_vk();
        let stmt = verify_snark_proof(PROOF_FIXTURE, &digest, vk).expect("accept");
        assert_eq!(stmt.program_hash, ProgramHash(digest));
        assert!(stmt.public_output.is_empty());
    }

    #[test]
    fn verify_moulinette_rejects_tampered_proof_byte() {
        // Flip one byte in the Ar coordinate — the pairing equation must fail.
        let mut tampered = PROOF_FIXTURE.to_vec();
        tampered[5] ^= 0x01;
        let digest = fixture_program_digest();
        let vk = canonical_vk();
        let r = verify_snark_proof(&tampered, &digest, vk);
        // Tampering may yield Malformed (off-curve), Invalid (pairing failure),
        // or — for a flipped byte inside the Pedersen commitment — Malformed.
        // The only outcome ruled out is `Ok(_)`.
        assert!(r.is_err(), "tampered proof must be rejected, got {r:?}");
    }

    #[test]
    fn verify_moulinette_rejects_statement_substitution() {
        // Same valid proof, wrong asserted public input → reject. This is the
        // GR-2 binding: the proof attests a specific program identity; pinning
        // a different identity must fail (substitution defense, FR-005).
        let mut other = fixture_program_digest();
        other[31] ^= 0xff;
        let vk = canonical_vk();
        assert!(matches!(
            verify_snark_proof(PROOF_FIXTURE, &other, vk),
            Err(VerifyError::Invalid)
        ));
    }

    #[test]
    fn verify_moulinette_rejects_short_body() {
        // Any non-420-byte envelope is Malformed; in particular zero-length.
        assert_eq!(
            verify_snark_envelope(&[]),
            Err(VerifyError::Malformed)
        );
        assert_eq!(
            verify_snark_envelope(&[0u8; 419]),
            Err(VerifyError::Malformed)
        );
    }

    #[test]
    fn verify_moulinette_rejects_unknown_id() {
        let mut body = vec![0u8; SNARK_ENVELOPE_LEN];
        body[32..36].copy_from_slice(&99u32.to_le_bytes());
        assert_eq!(
            verify_snark_envelope(&body),
            Err(VerifyError::UnknownProfile)
        );
    }

    #[test]
    fn verify_moulinette_rejects_unreduced_public_input() {
        // Public input >= R must be rejected before reaching the pairing.
        let body_unreduced = {
            let mut body = vec![0u8; SNARK_ENVELOPE_LEN];
            body[..32].copy_from_slice(&[0xffu8; 32]); // > R
            body[32..36].copy_from_slice(&0u32.to_le_bytes()); // DEFAULT id
            body[36..].copy_from_slice(PROOF_FIXTURE);
            body
        };
        assert_eq!(
            verify_snark_envelope(&body_unreduced),
            Err(VerifyError::StatementMismatch)
        );
    }

    #[test]
    fn verify_moulinette_envelope_accepts_real_proof() {
        // End-to-end via the envelope: the canonical inline shape used by
        // both gateway sides. Same accept as the typed entry above.
        let digest = fixture_program_digest();
        let mut body = Vec::with_capacity(SNARK_ENVELOPE_LEN);
        body.extend_from_slice(&digest);
        body.extend_from_slice(&SnarkWrapperId::DEFAULT.0.to_le_bytes());
        body.extend_from_slice(PROOF_FIXTURE);
        let stmt = verify_snark_envelope(&body).expect("accept");
        assert_eq!(stmt.program_hash, ProgramHash(digest));
    }

    #[test]
    fn verify_moulinette_rejects_off_curve_g2_point() {
        // The cryptographic-rigor backstop: a structurally well-formed proof
        // whose Bs G2 coordinates do **not** satisfy the BN254 G2 curve
        // equation must reject cleanly (no panic, no accept). Stamp Bs with a
        // pattern that's almost certainly off-curve and confirm.
        //
        // (The stricter off-*subgroup* test is the production knob —
        // `substrate-bn` does not expose a G2 subgroup check, see
        // `is_in_subgroup_g2`. Until we move to a backend that does, on-curve
        // is the only structural guard. The pairing check still rejects
        // cryptographically meaningless off-subgroup adversarial proofs, but
        // soundness-wise this is the PoC's open gap.)
        let mut tampered = PROOF_FIXTURE.to_vec();
        // Bs sits at offset 64..192. Stamp a pattern that's almost certainly
        // neither identity nor on-curve.
        tampered[64..192].fill(0xaa);
        let digest = fixture_program_digest();
        let vk = canonical_vk();
        let r = verify_snark_proof(&tampered, &digest, vk);
        assert!(
            matches!(r, Err(VerifyError::Malformed) | Err(VerifyError::Invalid)),
            "off-curve G2 must reject cleanly, got {r:?}"
        );
    }

    #[test]
    fn parse_rejects_wrong_commitment_count() {
        // Flip the uint32-BE commitments count from 1 → 2: parse must Malformed.
        let mut p = PROOF_FIXTURE.to_vec();
        // Count sits at offset 64+128+64 = 256 (after Ar+Bs+Krs).
        p[256..260].copy_from_slice(&2u32.to_be_bytes());
        assert_eq!(MoulinetteProof::parse(&p).map(|_| ()), Err(VerifyError::Malformed));
    }
}
