//! Creusot spike — **axiomatising `bls`** (the crypto/FFI boundary).
//!
//! MIR's `bls::Fr(blst_fr)` wraps a C type and its ops are `unsafe { blst_fr_… }`
//! FFI calls — uncheckable and not the thing we want to verify. The recipe to
//! *axiomatise* such a module in Creusot:
//!
//!   1. keep the type **opaque** (no logic peeking inside);
//!   2. give it a **trusted abstract model** (`DeepModel`/`View` with an opaque
//!      `#[logic]` body) — the mathematical value we reason about;
//!   3. mark each FFI op `#[trusted]` (Creusot does NOT analyse the body, so the
//!      `unsafe` blst call is fine) and attach the `#[ensures]` you **assume** —
//!      that postcondition is the axiom.
//!
//! Verified client code can then rely on those axioms with no further trust.
//! This mirrors the real `impl Add for &Fr { fn add(self, rhs) { unsafe {
//! blst_fr_add(..) } } }`.

use creusot_std::prelude::*;

// --- stand-in for the blst C FFI (the real one is `extern "C" { fn blst_fr_add }`) ---
// Body is irrelevant: it lives behind `#[trusted]` and is never analysed.
unsafe fn blst_fr_add(a: [u64; 4], b: [u64; 4]) -> [u64; 4] {
    [
        a[0].wrapping_add(b[0]),
        a[1].wrapping_add(b[1]),
        a[2].wrapping_add(b[2]),
        a[3].wrapping_add(b[3]),
    ]
}

/// The BLS scalar-field element — opaque, exactly like `bls::Fr(blst_fr)`.
pub struct Fr([u64; 4]);

/// Trusted abstract model: an `Fr` denotes a field element, here modelled as a
/// mathematical integer (a simplification — a faithful model would be `mod p`).
/// The `#[logic(opaque)]` body means "abstract value, no definition".
impl DeepModel for Fr {
    type DeepModelTy = Int;
    #[logic(opaque)]
    fn deep_model(self) -> Int {
        dead
    }
}

impl Fr {
    /// Field addition — **axiomatised**: the `unsafe` blst FFI body is trusted,
    /// and we *assume* the spec `add` is addition of the abstract values. This
    /// is the bls axiom the rest of the proof relies on.
    #[trusted]
    #[ensures(result.deep_model() == self.deep_model() + rhs.deep_model())]
    pub fn add(&self, rhs: &Fr) -> Fr {
        let res = unsafe { blst_fr_add(self.0, rhs.0) };
        Fr(res)
    }
}

// --- verified CLIENT code, relying only on the bls axiom (no extra trust) ---

/// `a + b + b`, proven against the abstract model purely from the `add` axiom.
/// Demonstrates the axiomatised crypto is usable in verified code.
#[ensures(result.deep_model() == a.deep_model() + b.deep_model() + b.deep_model())]
pub fn add_b_twice(a: &Fr, b: &Fr) -> Fr {
    let ab = a.add(b);
    ab.add(b)
}
