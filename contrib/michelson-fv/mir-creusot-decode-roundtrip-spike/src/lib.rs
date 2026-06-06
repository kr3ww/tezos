//! Slice 1 of **de-trusting the MIR serialiser**: the zarith integer round-trip.
//!
//! Today `UNPACK`/`PACK` are proven "wiring-only": the decoder is a `#[trusted]`
//! opaque oracle, so the per-opcode theorem certifies that bytes are popped and a
//! value pushed — *not* that the decoding is correct. That is exactly why the four
//! real `UNPACK` bugs slipped through. This spike replaces the oracle for
//! one sub-decoder (the zarith variable-length integer) with a *defined* model and
//! proves the property a correct serialiser must satisfy:
//!
//! ```text
//!     decode(b) = Some(v)   ==>   encode(v) = b          (canonical round-trip)
//! ```
//!
//! Read as: *every byte string the decoder accepts is the unique canonical
//! encoding of the value it decodes to* — i.e. **no non-canonical encoding
//! decodes successfully**. This is L1's canonicity guarantee for the optimized
//! binary format.
//!
//! ## What is modelled, and what is abstracted
//!
//! The real `decode_int` (serializer/decode.rs) reads continuation-bit-terminated
//! bytes (bit 7 = continuation), taking 6 magnitude bits + a sign bit from the
//! first byte and 7 from each following byte (LSB0), then rebuilds a little-endian
//! bignum. We model the **positional / canonical essence** — a little-endian
//! sequence of base-128 "groups" — and abstract away (i) the LSB0 bit layout,
//! (ii) the 6-bit-first-group asymmetry, and (iii) the sign bit. All three are
//! orthogonal to **non-canonical-zarith**, whose root cause is precisely that `decode_int` never
//! checks the most-significant group is non-zero, so it accepts non-minimal
//! encodings. That check is the `canonical` predicate below.
//!
//! ## Result
//!
//! * `theorem_roundtrip` — the **fixed** decoder (canonical) satisfies the
//!   round-trip law. PROVEN.
//! * `theorem_prod_violates_roundtrip` — the **production** decoder (no MSD check)
//!   accepts `[5, 0]`, decodes it to `5`, yet `encode(5) = [5] != [5, 0]`. The
//!   round-trip obligation is therefore *false* for the production decoder: this is
//!   **non-canonical-zarith**, surfaced as a failing proof goal.

#![allow(unused)]
use creusot_std::prelude::*;

// ---------------------------------------------------------------------------
// Model: a magnitude as a little-endian base-128 digit sequence (front = LSD).
// ---------------------------------------------------------------------------

/// Little-endian value of a digit sequence, base 128 (`s[0]` least significant).
#[logic]
#[variant(s.len())]
pub fn value(s: Seq<Int>) -> Int {
    pearlite! {
        if s.len() == 0 { 0 } else { s[0] + 128 * value(s.tail()) }
    }
}

/// Every element is a valid base-128 digit (`0 <= d < 128`).
#[logic]
#[variant(s.len())]
pub fn valid(s: Seq<Int>) -> bool {
    pearlite! {
        if s.len() == 0 { true }
        else { 0 <= s[0] && s[0] < 128 && valid(s.tail()) }
    }
}

/// Canonical form: valid, non-empty, and either a single digit or a non-zero
/// most-significant digit. **This is the check `decode_int` is missing (non-canonical-zarith).**
#[logic]
pub fn canonical(s: Seq<Int>) -> bool {
    pearlite! {
        valid(s) && s.len() >= 1 && (s.len() == 1 || s[s.len() - 1] != 0)
    }
}

/// Canonical encoder of a magnitude `n > 0`: minimal little-endian base-128 digits.
#[logic]
#[variant(n)]
#[requires(n >= 0)]
pub fn encode_pos(n: Int) -> Seq<Int> {
    pearlite! {
        if n == 0 { Seq::empty() } else { encode_pos(n / 128).push_front(n % 128) }
    }
}

/// Canonical encoder of a magnitude `n >= 0` (zero encodes as the single digit `[0]`).
#[logic]
#[requires(n >= 0)]
pub fn encode(n: Int) -> Seq<Int> {
    pearlite! { if n == 0 { Seq::singleton(0) } else { encode_pos(n) } }
}

// ---------------------------------------------------------------------------
// The two decoders: production (lenient) vs fixed (canonical).
// ---------------------------------------------------------------------------

/// **Production decoder** (serializer/decode.rs today): accepts any non-empty
/// valid-digit sequence — no most-significant-digit check. This is the lenience.
#[logic]
pub fn decode_prod(s: Seq<Int>) -> Option<Int> {
    pearlite! { if valid(s) && s.len() >= 1 { Some(value(s)) } else { None } }
}

/// **Fixed decoder**: additionally requires canonical form.
#[logic]
pub fn decode_canon(s: Seq<Int>) -> Option<Int> {
    pearlite! { if canonical(s) { Some(value(s)) } else { None } }
}

// ---------------------------------------------------------------------------
// Supporting lemmas.
// ---------------------------------------------------------------------------

/// Valid digit sequences have non-negative value.
#[logic]
#[variant(s.len())]
#[requires(valid(s))]
#[ensures(value(s) >= 0)]
pub fn lemma_value_nonneg(s: Seq<Int>) {
    pearlite! { if s.len() == 0 { () } else { lemma_value_nonneg(s.tail()) } }
}

// NOTE (slice 1.1): the encoder-soundness companion `value(encode_pos(n)) == n`
// (decoder completeness — encode and decode are mutual inverses) needs a
// sequence-extensionality nudge `push_front(s,d).tail() == s`, which is an
// `ext_eq` fact only available in an exec `proof_assert!` context. Deferred; it
// is not required for the round-trip property below (the decoder-bug catcher).

/// For `n > 0`, `encode_pos(n)` is non-empty with a non-zero most-significant
/// digit — i.e. `encode(n)` is canonical.
#[logic]
#[variant(n)]
#[requires(n >= 1)]
#[ensures(encode_pos(n).len() >= 1)]
#[ensures(encode_pos(n)[encode_pos(n).len() - 1] != 0)]
pub fn lemma_encode_pos_msd(n: Int) {
    pearlite! { if n / 128 == 0 { () } else { lemma_encode_pos_msd(n / 128) } }
}

/// A valid sequence whose most-significant digit is non-zero has value `>= 1`.
#[logic]
#[variant(s.len())]
#[requires(valid(s))]
#[requires(s.len() >= 1)]
#[requires(s[s.len() - 1] != 0)]
#[ensures(value(s) >= 1)]
pub fn lemma_msd_pos(s: Seq<Int>) {
    pearlite! {
        if s.len() == 1 { () }
        else {
            lemma_value_nonneg(s.tail());
            lemma_msd_pos(s.tail());
        }
    }
}

// ---------------------------------------------------------------------------
// Main theorem: the canonical decoder satisfies the round-trip law.
// ---------------------------------------------------------------------------

/// **Canonical round-trip.** `canonical(s) ==> encode(value(s)) == s`.
/// Equivalently `decode_canon(s) = Some(v) ==> encode(v) = s`: every byte string
/// the fixed decoder accepts is the unique canonical encoding of its value.
#[logic]
#[variant(s.len())]
#[requires(canonical(s))]
#[ensures(encode(value(s)) == s)]
pub fn theorem_roundtrip(s: Seq<Int>) {
    pearlite! {
        if s.len() == 1 {
            // s = [d], value = d, 0 <= d < 128. encode(d) = [d] (= [0] when d = 0).
            ()
        } else {
            let t = s.tail();
            // canonical(t): valid, len >= 1, and msd(t) = msd(s) != 0.
            theorem_roundtrip(t);     // IH: encode(value(t)) == t
            lemma_msd_pos(t);         // value(t) >= 1, so value(s) = s[0] + 128*value(t) >= 1
            // value(s) >= 1  ==>  encode(value(s)) = encode_pos(value(s))
            //   = push_front(encode_pos(value(s)/128), value(s)%128)
            //   = push_front(encode_pos(value(t)), s[0])      [div/mod, 0 <= s[0] < 128]
            //   = push_front(t, s[0])                          [IH, value(t) >= 1]
            //   = s
        }
    }
}

// ---------------------------------------------------------------------------
// non-canonical-zarith, surfaced as a falsified obligation for the production decoder.
// ---------------------------------------------------------------------------

/// **non-canonical-zarith as a failing proof goal.** The production decoder accepts the
/// non-canonical `[5, 0]`, decodes it to `5`, yet the canonical encoding of `5`
/// is `[5]`. So `encode(value([5,0])) = [5] != [5,0]`: the round-trip law that
/// `theorem_roundtrip` proves for the *canonical* decoder is **violated** by the
/// production decoder. A serialiser round-trip lemma would have caught the bug.
#[logic]
#[ensures(decode_prod(Seq::singleton(5).push_back(0)) == Some(5))]
#[ensures(encode(5) == Seq::singleton(5))]
#[ensures(Seq::singleton(5).push_back(0) != Seq::singleton(5))]
pub fn theorem_prod_violates_roundtrip() {
    pearlite! { () }
}

// ===========================================================================
// Slice 2a — byte level. One abstraction layer lower: real bytes in [0, 256)
// with the actual continuation bit (bit 7), modelling decode_int's read loop.
// Still abstracts the 6-bit-first-group + sign (slice 2b) and the literal
// BitVec/from_bytes_le (value is computed directly). The non-canonical-zarith witness here is
// REAL bytes: [0x80, 0x00] — an over-long zarith encoding of 0.
// ===========================================================================
pub mod bytes {
    use creusot_std::prelude::*;

    /// A byte: `0 <= b < 256`.
    #[logic]
    pub fn byte_ok(b: Int) -> bool {
        pearlite! { 0 <= b && b < 256 }
    }

    /// Continuation bit (bit 7): more bytes follow.
    #[logic]
    pub fn cont(b: Int) -> bool {
        pearlite! { b >= 128 }
    }

    /// The 7 magnitude bits of a byte (`b mod 128`), as an `if` for SMT.
    #[logic]
    pub fn payload(b: Int) -> Int {
        pearlite! { if b >= 128 { b - 128 } else { b } }
    }

    /// Little-endian value: front byte least significant, 7-bit groups, base 128.
    #[logic]
    #[variant(s.len())]
    pub fn value(s: Seq<Int>) -> Int {
        pearlite! {
            if s.len() == 0 { 0 } else { payload(s[0]) + 128 * value(s.tail()) }
        }
    }

    /// Well-framed encoding: non-empty, in range, every byte but the last has the
    /// continuation bit set and the last does not — exactly decode_int's loop
    /// shape (read while bit 7, stop on the first byte without it).
    #[logic]
    #[variant(s.len())]
    pub fn framed(s: Seq<Int>) -> bool {
        pearlite! {
            if s.len() == 0 { false }
            else if s.len() == 1 { byte_ok(s[0]) && !cont(s[0]) }
            else { byte_ok(s[0]) && cont(s[0]) && framed(s.tail()) }
        }
    }

    /// Canonical: framed, and either a single byte or a non-zero most-significant
    /// payload. **This is the check decode_int omits (non-canonical-zarith).**
    #[logic]
    pub fn canonical(s: Seq<Int>) -> bool {
        pearlite! {
            framed(s) && (s.len() == 1 || payload(s[s.len() - 1]) != 0)
        }
    }

    /// Canonical encoder of `n > 0`: low 7 bits per byte, continuation bit set on
    /// every byte but the most-significant (last) one.
    #[logic]
    #[variant(n)]
    #[requires(n >= 0)]
    pub fn encode_pos(n: Int) -> Seq<Int> {
        pearlite! {
            if n < 128 { Seq::singleton(n) }
            else { encode_pos(n / 128).push_front(128 + n % 128) }
        }
    }

    /// Canonical encoder of `n >= 0` (zero is the single byte `0x00`).
    #[logic]
    #[requires(n >= 0)]
    pub fn encode(n: Int) -> Seq<Int> {
        pearlite! { if n == 0 { Seq::singleton(0) } else { encode_pos(n) } }
    }

    /// **Production decoder** (decode_int today): reads bytes while the
    /// continuation bit is set — i.e. accepts any framed sequence — with NO
    /// most-significant-payload check. This is the non-canonical-zarith lenience.
    #[logic]
    pub fn decode_prod(s: Seq<Int>) -> Option<Int> {
        pearlite! { if framed(s) { Some(value(s)) } else { None } }
    }

    /// **Fixed decoder**: additionally requires canonical form.
    #[logic]
    pub fn decode_canon(s: Seq<Int>) -> Option<Int> {
        pearlite! { if canonical(s) { Some(value(s)) } else { None } }
    }

    /// Framed sequences have non-negative value (payloads are non-negative).
    #[logic]
    #[variant(s.len())]
    #[requires(framed(s))]
    #[ensures(value(s) >= 0)]
    pub fn lemma_value_nonneg(s: Seq<Int>) {
        pearlite! { if s.len() <= 1 { () } else { lemma_value_nonneg(s.tail()) } }
    }

    /// A framed sequence whose most-significant payload is non-zero has value `>= 1`.
    #[logic]
    #[variant(s.len())]
    #[requires(framed(s))]
    #[requires(payload(s[s.len() - 1]) != 0)]
    #[ensures(value(s) >= 1)]
    pub fn lemma_msd_pos(s: Seq<Int>) {
        pearlite! {
            if s.len() == 1 { () }
            else {
                lemma_value_nonneg(s.tail());
                lemma_msd_pos(s.tail());
            }
        }
    }

    /// **Canonical round-trip at byte level.** `canonical(s) ==> encode(value(s)) == s`:
    /// every byte string decode_canon accepts is the unique canonical encoding of
    /// its value.
    #[logic]
    #[variant(s.len())]
    #[requires(canonical(s))]
    #[ensures(encode(value(s)) == s)]
    pub fn theorem_roundtrip(s: Seq<Int>) {
        pearlite! {
            if s.len() == 1 { () }
            else {
                let t = s.tail();
                theorem_roundtrip(t);
                lemma_msd_pos(t);
            }
        }
    }

    /// **non-canonical-zarith with real bytes.** The production decoder accepts `[0x80, 0x00]`
    /// (continuation byte then a zero terminator — an over-long encoding of 0),
    /// decodes it to `0`, yet the canonical encoding of `0` is the single byte
    /// `[0x00]`. So the round-trip law is violated by decode_int: a serialiser
    /// round-trip lemma would have rejected this input.
    #[logic]
    #[ensures(decode_prod(Seq::singleton(128).push_back(0)) == Some(0))]
    #[ensures(encode(0) == Seq::singleton(0))]
    #[ensures(Seq::singleton(128).push_back(0) != Seq::singleton(0))]
    pub fn theorem_prod_violates_roundtrip() {
        pearlite! { () }
    }

    // --- accessor lemmas: expose this module's `#[logic]` bodies to callers
    //     (in `mod signed`) where the definitions are otherwise opaque. ---

    /// `byte_ok` unfolds to its range definition.
    #[logic]
    #[ensures(byte_ok(b) == (0 <= b && b < 256))]
    pub fn lemma_byte_ok_def(b: Int) { pearlite! { () } }

    /// `cont` unfolds to its threshold definition.
    #[logic]
    #[ensures(cont(b) == (b >= 128))]
    pub fn lemma_cont_def(b: Int) { pearlite! { () } }

    /// `value` of a single byte equals its payload.
    #[logic]
    #[ensures(value(Seq::singleton(b)) == payload(b))]
    pub fn lemma_value_singleton(b: Int) { pearlite! { () } }

    /// `payload` of a non-continuation byte (`0 <= b < 128`) is `b` itself.
    #[logic]
    #[requires(0 <= b && b < 128)]
    #[ensures(payload(b) == b)]
    pub fn lemma_payload_low(b: Int) { pearlite! { () } }

    /// `framed` of a single non-continuation byte.
    #[logic]
    #[requires(0 <= b && b < 128)]
    #[ensures(framed(Seq::singleton(b)))]
    pub fn lemma_framed_singleton(b: Int) { pearlite! { () } }

    /// For `n >= 1`, `encode(n)` is exactly `encode_pos(n)` (the `n == 0` branch
    /// of `encode` is not taken). Exposes `encode`'s body to callers.
    #[logic]
    #[requires(n >= 1)]
    #[ensures(encode(n) == encode_pos(n))]
    pub fn lemma_encode_pos_eq(n: Int) { pearlite! { () } }
}

// ===========================================================================
// Slice 2b — signed, with the first-byte asymmetry. The zarith integer fully:
// first byte = bit7 continuation, bit6 sign, bits0-5 the low 6 magnitude bits;
// each following byte = bit7 continuation, bits0-6 seven magnitude bits. The
// continuation-byte layer is REUSED from slice 2a (`mod bytes`); this module
// only adds the first byte + sign. Now faithful to decode_int modulo the literal
// BitVec/from_bytes_le and the compiled link (Axis 2).
//
// Two real-byte non-canonical-zarith witnesses: the over-long encoding [0x80,0x00] and the
// NEGATIVE ZERO [0x40] (sign bit set over a zero magnitude) — both non-canonical
// encodings of 0 that decode_int accepts.
// ===========================================================================
pub mod signed {
    use creusot_std::prelude::*;
    use super::bytes::{self, byte_ok, cont};
    use super::bytes::{
        lemma_byte_ok_def, lemma_cont_def as bytes_cont_def, lemma_value_singleton,
        lemma_payload_low, lemma_framed_singleton, lemma_encode_pos_eq,
    };

    // --- single-fact helper lemmas (each proves with () — verified in isolation) ---

    /// `tail` undoes `push_front`.
    #[logic]
    #[ensures(s.push_front(x).tail() == s)]
    pub fn lemma_tail_cons(s: Seq<Int>, x: Int) { pearlite! { () } }

    /// A non-empty sequence is its head consed onto its tail.
    #[logic]
    #[requires(e.len() >= 1)]
    #[ensures(e.tail().push_front(e[0]) == e)]
    pub fn lemma_cons(e: Seq<Int>) { pearlite! { () } }

    /// `mod 128` as a single subtraction (bytes only).
    #[logic]
    #[requires(0 <= b && b < 256)]
    #[ensures(b % 128 == b - (if b >= 128 { 128 } else { 0 }))]
    pub fn lemma_mod128(b: Int) { pearlite! { () } }

    /// Split a 7-bit value into its bit-6 and low-6 parts.
    #[logic]
    #[requires(0 <= x && x < 128)]
    #[ensures(x == (if x >= 64 { 64 } else { 0 }) + x % 64)]
    pub fn lemma_split64(x: Int) { pearlite! { () } }

    /// `64` divides `128`, so an inner `mod 128` is transparent to `mod 64`.
    #[logic]
    #[requires(0 <= b && b < 256)]
    #[ensures((b % 128) % 64 == b % 64)]
    pub fn lemma_modmod(b: Int) { pearlite! { () } }

    /// Euclidean split of a magnitude `m0 + 64*k` with `0 <= m0 < 64`.
    #[logic]
    #[requires(0 <= m0 && m0 < 64 && k >= 0)]
    #[ensures((m0 + 64 * k) / 64 == k)]
    #[ensures((m0 + 64 * k) % 64 == m0)]
    pub fn lemma_div64(m0: Int, k: Int) { pearlite! { () } }

    // --- model (faithful; unchanged) ---

    /// Sign bit (bit 6) of the first byte: set => negative.
    #[logic]
    pub fn sgn(b: Int) -> bool { pearlite! { (b % 128) >= 64 } }

    /// The low 6 magnitude bits of the first byte (`b mod 64`).
    #[logic]
    pub fn mag0(b: Int) -> Int { pearlite! { b % 64 } }

    /// Magnitude: 6 bits from the first byte, then the slice-2a 7-bit groups (x64).
    #[logic]
    pub fn magnitude(e: Seq<Int>) -> Int {
        pearlite! {
            mag0(e[0]) + 64 * (if e.len() == 1 { 0 } else { bytes::value(e.tail()) })
        }
    }

    /// Signed value: `±magnitude` per the sign bit.
    #[logic]
    pub fn value(e: Seq<Int>) -> Int {
        pearlite! { if sgn(e[0]) { 0 - magnitude(e) } else { magnitude(e) } }
    }

    /// Well-framed: first byte in range, continuation bit set iff continuation
    /// bytes follow, rest a framed continuation-byte sequence (slice 2a).
    #[logic]
    pub fn framed(e: Seq<Int>) -> bool {
        pearlite! {
            e.len() >= 1 && byte_ok(e[0])
            && (if e.len() == 1 { !cont(e[0]) }
                else { cont(e[0]) && bytes::framed(e.tail()) })
        }
    }

    /// Canonical: framed, high part a canonical *positive* continuation sequence
    /// (no superfluous high byte — non-canonical-zarith), and no negative zero.
    #[logic]
    pub fn canonical(e: Seq<Int>) -> bool {
        pearlite! {
            framed(e)
            && (e.len() == 1 || (bytes::canonical(e.tail()) && bytes::value(e.tail()) >= 1))
            && (magnitude(e) != 0 || !sgn(e[0]))
        }
    }

    /// **Production decoder** (decode_int): accepts any framed sequence — no
    /// most-significant-byte check and no negative-zero check.
    #[logic]
    pub fn decode_prod(e: Seq<Int>) -> Option<Int> {
        pearlite! { if framed(e) { Some(value(e)) } else { None } }
    }

    /// Canonical encoder of a signed integer `v`.
    #[logic]
    pub fn encode(v: Int) -> Seq<Int> {
        pearlite! {
            if v == 0 { Seq::singleton(0) }
            else {
                let m = if v < 0 { 0 - v } else { v };
                let m0 = m % 64;
                let k = m / 64;
                let cb = if k > 0 { 128 } else { 0 };
                let sb = if v < 0 { 64 } else { 0 };
                let rest = if k == 0 { Seq::empty() } else { bytes::encode_pos(k) };
                rest.push_front(cb + sb + m0)
            }
        }
    }

    /// First-byte field decomposition, raw form:
    /// `b = 128*[b>=128] + 64*[(b%128)>=64] + (b%64)`.
    /// Explicit 4-way case split on the two thresholds: in each quadrant the two
    /// `if`s are concrete and the residual goal is the linear identity
    /// `b == const + b%64`, closed by `lemma_mod128`/`lemma_split64`/`lemma_modmod`.
    #[logic]
    #[requires(0 <= b && b < 256)]
    #[ensures(b == (if b >= 128 { 128 } else { 0 })
                   + (if b % 128 >= 64 { 64 } else { 0 })
                   + b % 64)]
    pub fn lemma_byte_fields_raw(b: Int) {
        pearlite! {
            lemma_mod128(b);
            lemma_split64(b % 128);
            lemma_modmod(b);
            if b >= 128 {
                if b % 128 >= 64 { () } else { () }
            } else {
                if b % 128 >= 64 { () } else { () }
            }
        }
    }

    /// `cont(b)` equals the raw test `b >= 128` (delegates to the `bytes` accessor,
    /// since `cont`'s body is opaque outside `mod bytes`).
    #[logic]
    #[ensures(cont(b) == (b >= 128))]
    pub fn lemma_cont_def(b: Int) { pearlite! { bytes_cont_def(b); } }

    /// `sgn(b)` equals the raw test `(b % 128) >= 64`.
    #[logic]
    #[ensures(sgn(b) == (b % 128 >= 64))]
    pub fn lemma_sgn_def(b: Int) { pearlite! { () } }

    /// `mag0(b)` equals `b % 64`.
    #[logic]
    #[ensures(mag0(b) == b % 64)]
    pub fn lemma_mag0_def(b: Int) { pearlite! { () } }

    /// First-byte field decomposition: `b = 128*[cont] + 64*[sgn] + mag0(b)`.
    /// The raw form with `cont`/`sgn`/`mag0` bridged to their definitions.
    #[logic]
    #[requires(byte_ok(b))]
    #[ensures(b == (if cont(b) { 128 } else { 0 })
                   + (if sgn(b) { 64 } else { 0 })
                   + mag0(b))]
    pub fn lemma_byte_fields(b: Int) {
        pearlite! {
            lemma_byte_ok_def(b);   // byte_ok(b) => 0 <= b && b < 256 (opaque otherwise)
            lemma_cont_def(b);
            lemma_sgn_def(b);
            lemma_mag0_def(b);
            lemma_byte_fields_raw(b);
        }
    }

    /// A length-1 sequence is the singleton of its only element.
    #[logic]
    #[requires(e.len() == 1)]
    #[ensures(e == Seq::singleton(e[0]))]
    pub fn lemma_singleton_recon(e: Seq<Int>) { pearlite! { () } }

    /// **Canonical round-trip, full zarith integer.** `canonical(e) ==> encode(value(e)) == e`.
    ///
    /// `value`/`magnitude`/`sgn`/`mag0`/`framed`/`encode` are local (unfold here);
    /// the `bytes::*` facts (`cont`, `byte_ok`, `encode`, `value`) are opaque across
    /// the module boundary and are supplied by the accessor lemmas below.
    #[logic]
    #[requires(canonical(e))]
    #[ensures(encode(value(e)) == e)]
    pub fn theorem_roundtrip(e: Seq<Int>) {
        pearlite! {
            // First byte field decomposition: e[0] = 128*[cont]+64*[sgn]+mag0(e[0]).
            lemma_byte_fields(e[0]);
            // Expose framed's opaque byte tests on e[0].
            bytes_cont_def(e[0]);
            lemma_byte_ok_def(e[0]);
            lemma_mag0_def(e[0]);
            if e.len() == 1 {
                // e = [b0], framed => !cont(b0) => b0 < 128. magnitude = mag0(b0).
                // canonical's no-neg-zero clause forbids sgn over a zero magnitude.
                // Either b0 == 0 (=> value 0, encode = [0] = e) or mag0(b0) > 0
                // (=> encode = [sb + mag0(b0)] = [b0] by byte_fields). Both close
                // once e is recognised as Seq::singleton(b0).
                lemma_singleton_recon(e);
            } else {
                let t = e.tail();
                // canonical(e) gives bytes::canonical(t) && bytes::value(t) >= 1.
                bytes::theorem_roundtrip(t);   // bytes::encode(bytes::value(t)) == t
                let k = bytes::value(t);        // k >= 1
                // magnitude(e) = mag0(e[0]) + 64*k; with k>=1, magnitude >= 64 > 0,
                // so value(e) = ±magnitude and v < 0 iff sgn(e[0]).
                lemma_div64(mag0(e[0]), k);     // (mag0+64k)/64 == k, %64 == mag0
                lemma_encode_pos_eq(k);         // bytes::encode(k) == bytes::encode_pos(k)
                // => bytes::encode_pos(k) == t. First byte built = 128 + sb + mag0(e[0])
                //    == e[0] (cont true here). encode = t.push_front(e[0]) == e.
                lemma_cons(e);
            }
        }
    }

    /// **non-canonical-zarith with real bytes, two witnesses.** decode_int accepts two distinct
    /// non-canonical encodings of `0`: the over-long `[0x80, 0x00]` and the
    /// negative zero `[0x40]` (sign bit over zero magnitude). Both decode to `0`,
    /// yet `encode(0) = [0x00]`. The round-trip law rejects both.
    /// Witness 1: `decode_prod([0x80, 0x00]) == Some(0)`.
    /// `s = [128, 0]`, `s.tail() == [0]` (via `lemma_tail_cons`).
    /// framed(s): byte_ok(128) && cont(128) && bytes::framed([0]).
    /// value(s): sgn(128) = 128%128 >= 64 = false, so value = magnitude(s)
    ///         = mag0(128) + 64*bytes::value([0]) = 0 + 64*0 = 0.
    /// `push_front` facts for a singleton: length 2, head `x`, tail the singleton.
    #[logic]
    #[ensures(Seq::singleton(y).push_front(x).len() == 2)]
    #[ensures(Seq::singleton(y).push_front(x)[0] == x)]
    #[ensures(Seq::singleton(y).push_front(x).tail() == Seq::singleton(y))]
    pub fn lemma_cons_singleton(x: Int, y: Int) {
        pearlite! { lemma_tail_cons(Seq::singleton(y), x); }
    }

    /// `magnitude([128, 0]) == 0`: `mag0(128) = 0`, tail `[0]` has
    /// `bytes::value([0]) = 0`, so `magnitude = 0 + 64*0 = 0`.
    #[logic]
    #[ensures(magnitude(Seq::singleton(0).push_front(128)) == 0)]
    pub fn lemma_mag_80_00() {
        pearlite! {
            lemma_cons_singleton(128, 0);
            lemma_singleton(0);
            lemma_value_singleton(0);   // bytes::value([0]) == payload(0)
            lemma_payload_low(0);       // payload(0) == 0
        }
    }

    #[logic]
    #[ensures(decode_prod(Seq::singleton(0).push_front(128)) == Some(0))]
    pub fn lemma_witness_80_00() {
        pearlite! {
            lemma_cons_singleton(128, 0);
            lemma_singleton(0);
            lemma_byte_ok_def(128);      // byte_ok(128)
            bytes_cont_def(128);         // cont(128) == true
            lemma_framed_singleton(0);   // bytes::framed([0])
            lemma_mag_80_00();           // magnitude == 0, so value == 0 (sgn(128) false)
        }
    }

    /// A singleton has length 1 and its only element at index 0.
    #[logic]
    #[ensures(Seq::singleton(x).len() == 1)]
    #[ensures(Seq::singleton(x)[0] == x)]
    pub fn lemma_singleton(x: Int) { pearlite! { () } }

    /// `magnitude([64]) == 0`: single byte, `mag0(64) = 64 % 64 = 0`.
    #[logic]
    #[ensures(magnitude(Seq::singleton(64)) == 0)]
    pub fn lemma_mag_40() {
        pearlite! { lemma_singleton(64); }
    }

    /// Witness 2: `decode_prod([0x40]) == Some(0)` (negative zero).
    /// `s = [64]`, len 1. framed(s): byte_ok(64) && !cont(64).
    /// value(s): sgn(64) = 64%128 >= 64 = true, so value = 0 - magnitude(s);
    /// magnitude(s) = mag0(64) + 0 = 64%64 = 0, so value = 0.
    #[logic]
    #[ensures(decode_prod(Seq::singleton(64)) == Some(0))]
    pub fn lemma_witness_40() {
        pearlite! {
            lemma_singleton(64);
            lemma_byte_ok_def(64);   // byte_ok(64)
            bytes_cont_def(64);      // cont(64) == false (64 < 128)
            lemma_mag_40();          // magnitude == 0; sgn(64) true so value == 0 - 0 == 0
        }
    }

    #[logic]
    #[ensures(decode_prod(Seq::singleton(0).push_front(128)) == Some(0))]
    #[ensures(decode_prod(Seq::singleton(64)) == Some(0))]
    #[ensures(encode(0) == Seq::singleton(0))]
    #[ensures(Seq::singleton(0).push_front(128) != Seq::singleton(0))]
    #[ensures(Seq::singleton(64) != Seq::singleton(0))]
    pub fn theorem_prod_violates_roundtrip() {
        pearlite! {
            lemma_witness_80_00();
            lemma_witness_40();
            lemma_tail_cons(Seq::singleton(0), 128);
        }
    }
}

// ===========================================================================
// Slice 2c — length-prefixed strings/bytes + annotations (oversized-annotation). Two distinct
// properties (the round-trip framing doesn't fit a "max length" bound):
//   (1) length-prefix ROUND-TRIP: a decoded blob re-encodes to itself, because
//       the declared length pins the content (no trailing, no mismatch).
//   (2) the oversized-annotation annotation length BOUND: the production decoder accepts a
//       256-byte annotation that the fixed decoder — and L1 — reject.
// Abstracts the real 4-byte big-endian u32 prefix (fixed-width, canonical,
// orthogonal to both properties) into a single length cell, and the full
// annotation grammar into the printable-ASCII charset check (validate_str).
// ===========================================================================
pub mod lenpfx {
    use creusot_std::prelude::*;

    // local seq-reconstruction lemmas (cross-module #[logic] bodies are opaque)
    #[logic]
    #[ensures(s.push_front(x).tail() == s)]
    fn lemma_tail_cons(s: Seq<Int>, x: Int) { pearlite! { () } }

    #[logic]
    #[requires(b.len() >= 1)]
    #[ensures(b.tail().push_front(b[0]) == b)]
    fn lemma_cons(b: Seq<Int>) { pearlite! { () } }

    /// Printable-ASCII byte — matches `validate_str`: `' '..='~'` plus `\n`, `\r`.
    #[logic]
    pub fn printable(c: Int) -> bool {
        pearlite! { (32 <= c && c <= 126) || c == 10 || c == 13 }
    }

    /// Every content byte is printable (the `validate_str` charset gate).
    #[logic]
    pub fn printable_all(s: Seq<Int>) -> bool {
        pearlite! { forall<i: Int> 0 <= i && i < s.len() ==> printable(s[i]) }
    }

    /// Encode a length-prefixed string: a length cell holding `|content|`, then
    /// the content.
    #[logic]
    pub fn encode_str(content: Seq<Int>) -> Seq<Int> {
        pearlite! { content.push_front(content.len()) }
    }

    /// Decode a length-prefixed string / annotation (pre-oversized-annotation, no bound): read
    /// `L = b[0]`, require the remaining bytes to be exactly `L` and printable.
    #[logic]
    pub fn decode_str(b: Seq<Int>) -> Option<Seq<Int>> {
        pearlite! {
            if b.len() >= 1 && b.tail().len() == b[0] && printable_all(b.tail())
            { Some(b.tail()) } else { None }
        }
    }

    /// Fixed annotation decode: additionally require `L <= 255` (the oversized-annotation guard,
    /// matching L1's `micheline_encoding.ml`).
    #[logic]
    pub fn decode_fixed_ann(b: Seq<Int>) -> Option<Seq<Int>> {
        pearlite! {
            if b.len() >= 1 && b.tail().len() == b[0] && b[0] <= 255 && printable_all(b.tail())
            { Some(b.tail()) } else { None }
        }
    }

    /// **(1) Length-prefix round-trip.** Any blob the decoder accepts re-encodes to
    /// itself: the declared length pins the content (no trailing bytes, no
    /// length/content mismatch). The content of an accepted blob is `b.tail()`.
    #[logic]
    #[requires(b.len() >= 1)]
    #[requires(b.tail().len() == b[0])]
    #[ensures(encode_str(b.tail()) == b)]
    pub fn theorem_lenpfx_roundtrip(b: Seq<Int>) {
        pearlite! { lemma_cons(b); }
    }

    /// **(2) oversized-annotation.** For any printable 256-byte annotation content `c`, the
    /// production decoder accepts `[len=256] ++ c` while the fixed decoder rejects
    /// it (and so does L1, per `micheline_encoding.ml`). The missing `len <= 255`
    /// guard is the bug; UNPACK would wrongly return `Some` where L1 returns `None`.
    /// (Such `c` exists — e.g. 256 spaces — so this is not vacuous.)
    #[logic]
    #[requires(c.len() == 256)]
    #[requires(printable_all(c))]
    #[ensures(decode_str(c.push_front(256)) == Some(c))]
    #[ensures(decode_fixed_ann(c.push_front(256)) == None)]
    pub fn theorem_h0251(c: Seq<Int>) {
        pearlite! { lemma_tail_cons(c, 256); }
    }
}

// ===========================================================================
// Slice 2d — nested Micheline (the capstone). A recursive value tree, encoded
// flat, with the round-trip proven by STRUCTURAL INDUCTION on the tree — lifting
// the per-node round-trip of the earlier slices over the whole structure.
// Modelled as binary nodes (`Pair` — Michelson's core recursive constructor /
// App-with-args); the variable-arity argument list (count/length prefix + mutual
// value/list recursion) is the deferred refinement. The decoder is fuel-bounded
// (the work-list-proof pattern) since it recurses on bytes, not on the tree.
// ===========================================================================
// Slice 2d — nested Micheline (the capstone). A recursive value tree, encoded
// flat, with the round-trip proven by induction on the tree depth — lifting the
// per-node round-trip of the earlier slices over the whole structure. Modelled
// as binary nodes (`Pair` — Michelson's core recursive constructor / App-with-
// args); the variable-arity argument list is the deferred refinement. Encoder,
// decoder and proof are fuel-bounded (the work-list-proof idiom: this Creusot
// build has no `WellFounded` derive for recursive enums, so recursion is on an
// Int fuel that mirrors tree depth). `fits(fuel, m)` = the tree fits in `fuel`.
// ===========================================================================
pub mod tree {
    use creusot_std::prelude::*;

    /// Nested Micheline, binary-node form.
    pub enum Mich {
        Leaf(Int),
        Pair(Box<Mich>, Box<Mich>),
    }

    /// `m` fits within `fuel` levels of nesting.
    #[logic]
    #[variant(fuel)]
    pub fn fits(fuel: Int, m: Mich) -> bool {
        pearlite! {
            if fuel <= 0 { false }
            else {
                match m {
                    Mich::Leaf(_) => true,
                    Mich::Pair(a, b) => fits(fuel - 1, *a) && fits(fuel - 1, *b),
                }
            }
        }
    }

    /// Flat encoding: `Leaf(n) -> [0, n]`, `Pair(a,b) -> [1] ++ enc(a) ++ enc(b)`.
    #[logic]
    #[variant(fuel)]
    pub fn enc(fuel: Int, m: Mich) -> Seq<Int> {
        pearlite! {
            if fuel <= 0 { Seq::empty() }
            else {
                match m {
                    Mich::Leaf(n) => Seq::singleton(n).push_front(0),
                    Mich::Pair(a, b) => enc(fuel - 1, *a).concat(enc(fuel - 1, *b)).push_front(1),
                }
            }
        }
    }

    // --- seq helper lemmas (same family as slices 2b/2c; each proves with ()) ---
    #[logic]
    #[ensures(s.push_front(x).tail() == s)]
    fn lemma_tail_cons(s: Seq<Int>, x: Int) { pearlite! { () } }

    #[logic]
    #[ensures(s.push_front(x).concat(r) == s.concat(r).push_front(x))]
    fn lemma_pushfront_concat(s: Seq<Int>, x: Int, r: Seq<Int>) { pearlite! { () } }

    #[logic]
    #[ensures(Seq::singleton(n).concat(r) == r.push_front(n))]
    fn lemma_singleton_concat(n: Int, r: Seq<Int>) { pearlite! { () } }

    /// Fuel-bounded parser: read a tag, dispatch; returns `(value, remaining)`.
    #[logic]
    #[variant(fuel)]
    pub fn dec(fuel: Int, b: Seq<Int>) -> Option<(Mich, Seq<Int>)> {
        pearlite! {
            if fuel <= 0 || b.len() == 0 { None }
            else if b[0] == 0 {
                if b.tail().len() >= 1 {
                    Some((Mich::Leaf(b.tail()[0]), b.tail().tail()))
                } else { None }
            }
            else if b[0] == 1 {
                match dec(fuel - 1, b.tail()) {
                    Some((a, b1)) => match dec(fuel - 1, b1) {
                        Some((bb, b2)) => Some((Mich::Pair(Box::new(a), Box::new(bb)), b2)),
                        None => None,
                    },
                    None => None,
                }
            }
            else { None }
        }
    }

    /// **Nested round-trip (capstone).** For a tree that fits in `fuel`,
    /// `dec(fuel, enc(fuel, m) ++ rest) == Some((m, rest))`: decoding the encoding
    /// of a tree recovers the tree and the exact remainder. Proven by induction on
    /// `fuel` (mirroring tree depth), composing the two child decodes — the
    /// per-node round-trip lifted over the value tree.
    #[logic]
    #[variant(fuel)]
    #[requires(fits(fuel, m))]
    #[ensures(dec(fuel, enc(fuel, m).concat(rest)) == Some((m, rest)))]
    pub fn theorem_tree_roundtrip(fuel: Int, m: Mich, rest: Seq<Int>) {
        pearlite! {
            match m {
                Mich::Leaf(n) => {
                    lemma_pushfront_concat(Seq::singleton(n), 0, rest);
                    lemma_singleton_concat(n, rest);
                    lemma_tail_cons(Seq::singleton(n).concat(rest), 0);
                    lemma_tail_cons(rest, n);
                }
                Mich::Pair(a, b) => {
                    lemma_pushfront_concat(enc(fuel - 1, *a).concat(enc(fuel - 1, *b)), 1, rest);
                    lemma_tail_cons(enc(fuel - 1, *a).concat(enc(fuel - 1, *b)).concat(rest), 1);
                    enc(fuel - 1, *a).concat_assoc(enc(fuel - 1, *b), rest);
                    theorem_tree_roundtrip(fuel - 1, *a, enc(fuel - 1, *b).concat(rest));
                    theorem_tree_roundtrip(fuel - 1, *b, rest);
                }
            }
        }
    }
}

// ===========================================================================
// Slice 2e — variable arity. Lifts slice 2d's binary `Pair` to a node carrying a
// variable-length child LIST, the deferred refinement. This forces MUTUAL
// recursion value<->list (both fuel-bounded). The child list is self-delimiting
// via continuation markers (1 = another child, 0 = end), so no count/length
// prefix needs threading. With this the value-tree shape is faithful to nested
// Micheline (Seq/App-with-args); only the Axis-2 compiled link remains.
// ===========================================================================
// Slice 2e — variable arity, via cons-cells. This Creusot build rejects MUTUAL
// recursion between logic functions, so the value<->list split is expressed with
// a SINGLE recursive type: a node's children are a right-nested list of `Pair`
// (cons) ending in `Nil` — exactly how Micheline encodes a Seq/App with n args.
// So `Pair(a, Pair(b, Pair(c, Nil)))` is the 3-arg list [a,b,c]. One recursion,
// no mutual recursion; arbitrary arity. Fuel-bounded as before.
// ===========================================================================
pub mod arity {
    use creusot_std::prelude::*;

    /// Value tree with cons-cells: a leaf, the empty list `Nil`, or a cons `Pair`.
    /// An n-ary node is `Pair(c1, Pair(c2, ... Pair(cn, Nil)))`.
    pub enum Mich {
        Leaf(Int),
        Nil,
        Pair(Box<Mich>, Box<Mich>),
    }

    /// `m` fits within `fuel` levels.
    #[logic]
    #[variant(fuel)]
    pub fn fits(fuel: Int, m: Mich) -> bool {
        pearlite! {
            if fuel <= 0 { false }
            else {
                match m {
                    Mich::Leaf(_) => true,
                    Mich::Nil => true,
                    Mich::Pair(a, b) => fits(fuel - 1, *a) && fits(fuel - 1, *b),
                }
            }
        }
    }

    /// Flat encoding: `Leaf(n) -> [0,n]`, `Nil -> [2]`, `Pair(a,b) -> [1] ++ enc(a) ++ enc(b)`.
    #[logic]
    #[variant(fuel)]
    pub fn enc(fuel: Int, m: Mich) -> Seq<Int> {
        pearlite! {
            if fuel <= 0 { Seq::empty() }
            else {
                match m {
                    Mich::Leaf(n) => Seq::singleton(n).push_front(0),
                    Mich::Nil => Seq::singleton(2),
                    Mich::Pair(a, b) => enc(fuel - 1, *a).concat(enc(fuel - 1, *b)).push_front(1),
                }
            }
        }
    }

    // --- seq helper lemmas (same family; each proves with ()) ---
    #[logic]
    #[ensures(s.push_front(x).tail() == s)]
    fn lemma_tail_cons(s: Seq<Int>, x: Int) { pearlite! { () } }
    #[logic]
    #[ensures(s.push_front(x).concat(r) == s.concat(r).push_front(x))]
    fn lemma_pushfront_concat(s: Seq<Int>, x: Int, r: Seq<Int>) { pearlite! { () } }
    #[logic]
    #[ensures(Seq::singleton(n).concat(r) == r.push_front(n))]
    fn lemma_singleton_concat(n: Int, r: Seq<Int>) { pearlite! { () } }

    /// Fuel-bounded parser.
    #[logic]
    #[variant(fuel)]
    pub fn dec(fuel: Int, b: Seq<Int>) -> Option<(Mich, Seq<Int>)> {
        pearlite! {
            if fuel <= 0 || b.len() == 0 { None }
            else if b[0] == 0 {
                if b.tail().len() >= 1 { Some((Mich::Leaf(b.tail()[0]), b.tail().tail())) }
                else { None }
            }
            else if b[0] == 2 { Some((Mich::Nil, b.tail())) }
            else if b[0] == 1 {
                match dec(fuel - 1, b.tail()) {
                    Some((a, b1)) => match dec(fuel - 1, b1) {
                        Some((bb, b2)) => Some((Mich::Pair(Box::new(a), Box::new(bb)), b2)),
                        None => None,
                    },
                    None => None,
                }
            }
            else { None }
        }
    }

    /// **Variable-arity nested round-trip.** For a tree (incl. arbitrary-length
    /// cons-list nodes) that fits in `fuel`, `dec(fuel, enc(fuel, m) ++ rest) ==
    /// Some((m, rest))`. Single recursion on fuel; the `Nil`/`Pair` cons-cells give
    /// arbitrary arity.
    #[logic]
    #[variant(fuel)]
    #[requires(fits(fuel, m))]
    #[ensures(dec(fuel, enc(fuel, m).concat(rest)) == Some((m, rest)))]
    pub fn theorem_roundtrip(fuel: Int, m: Mich, rest: Seq<Int>) {
        pearlite! {
            match m {
                Mich::Leaf(n) => {
                    lemma_pushfront_concat(Seq::singleton(n), 0, rest);
                    lemma_singleton_concat(n, rest);
                    lemma_tail_cons(Seq::singleton(n).concat(rest), 0);
                    lemma_tail_cons(rest, n);
                }
                Mich::Nil => {
                    lemma_singleton_concat(2, rest);
                    lemma_tail_cons(rest, 2);
                }
                Mich::Pair(a, b) => {
                    lemma_pushfront_concat(enc(fuel - 1, *a).concat(enc(fuel - 1, *b)), 1, rest);
                    lemma_tail_cons(enc(fuel - 1, *a).concat(enc(fuel - 1, *b)).concat(rest), 1);
                    enc(fuel - 1, *a).concat_assoc(enc(fuel - 1, *b), rest);
                    theorem_roundtrip(fuel - 1, *a, enc(fuel - 1, *b).concat(rest));
                    theorem_roundtrip(fuel - 1, *b, rest);
                }
            }
        }
    }
}
