//! Creusot spike — **NAC-VAL: the TEZ decimal amount layer** (M1).
//!
//! Proof-friendly rewrite of `format_tez_amount` / `parse_tez_amount`
//! (`etherlink/kernel_latest/tezosx-types/src/headers.rs:160-247`, commit
//! `968266fcd8`), built as a fidelity ladder like the MIR decode spikes:
//!
//! - **Stage A (this file, bottom half)** — the decimal numeral core:
//!   `format_uint` (canonical ASCII decimal of a `u128`) and `parse_uint`
//!   (fold with checked arithmetic), each fully characterized against the
//!   logic denotation `dec_value`, plus the round-trip theorem
//!   `parse_uint(format_uint(n)) = Some(n)`.
//! - **Stage B (top of the ladder, later in this file / next iteration)** —
//!   the dot/fraction assembly (`format_tez_amount` / `parse_tez_amount`
//!   structure: zero short-circuit, '.'-split, left/right padding,
//!   trailing-zero strip, ADR L2-1004 truncation) and the NAC-VAL-1/2/3
//!   theorems.
//!
//! **Model deltas vs prod** (ledger in SPIKE-FINDINGS.md): amounts are `u128`
//! here, `U256` in prod (P1 — every quantity in the NAC-VAL statements is
//! ≤ u64::MAX·10¹² < 2¹⁰⁵, far inside u128; the U256 `extern_spec` model is
//! the remaining step to verbatim); strings are `Vec<u8>` ASCII, prod uses
//! `String`/`format!` (P2 — same byte sequences).

#![allow(unused)]
use creusot_std::prelude::*;

// ---------------------------------------------------------------------------
// Logic model: decimal denotation of ASCII digit strings (MSD first).
// ---------------------------------------------------------------------------

/// `10^n` over mathematical integers.
#[logic]
#[variant(n)]
#[requires(n >= 0)]
pub fn pow10(n: Int) -> Int {
    pearlite! { if n <= 0 { 1 } else { 10 * pow10(n - 1) } }
}

/// ASCII digit predicate (`'0' ..= '9'`).
#[logic]
pub fn is_digit(c: u8) -> bool {
    pearlite! { 48 <= c@ && c@ <= 57 }
}

/// Every byte is an ASCII digit.
#[logic]
pub fn all_digits(s: Seq<u8>) -> bool {
    pearlite! { forall<i: Int> 0 <= i && i < s.len() ==> is_digit(s[i]) }
}

/// Decimal value of an ASCII digit string, most-significant digit first
/// (peels the **last** digit, mirroring how both the formatter and the
/// parser extend the string/accumulator on the right).
#[logic]
#[variant(s.len())]
pub fn dec_value(s: Seq<u8>) -> Int {
    pearlite! {
        if s.len() == 0 {
            0
        } else {
            dec_value(s.pop_back()) * 10 + (s[s.len() - 1]@ - 48)
        }
    }
}

/// Canonical decimal numeral: non-empty digits, no leading zero (except the
/// numeral `"0"` itself). This is the exact output shape of `format_uint`.
#[logic]
pub fn canonical_dec(s: Seq<u8>) -> bool {
    pearlite! {
        all_digits(s) && s.len() >= 1 && (s.len() == 1 || s[0]@ != 48)
    }
}

// ---------------------------------------------------------------------------
// Supporting lemmas (logic functions: their contracts become ambient facts).
// ---------------------------------------------------------------------------

/// Digit strings have non-negative value.
#[logic]
#[variant(s.len())]
#[requires(all_digits(s))]
#[ensures(dec_value(s) >= 0)]
pub fn lemma_value_nonneg(s: Seq<u8>) {
    pearlite! {
        if s.len() == 0 {
            ()
        } else {
            lemma_value_nonneg(s.pop_back())
        }
    }
}

/// `subsequence(0, len)` is the whole sequence (extensionality).
#[logic]
#[ensures(s.subsequence(0, s.len()) == s)]
pub fn lemma_subseq_full(s: Seq<u8>) {}

/// Peeling one element off a longer prefix: `prefix(i+1).pop_back() == prefix(i)`,
/// and the peeled element is `s[i]` (extensionality + subsequence indexing).
#[logic]
#[requires(0 <= i && i < s.len())]
#[ensures(s.subsequence(0, i + 1).pop_back() == s.subsequence(0, i))]
#[ensures(s.subsequence(0, i + 1)[i] == s[i])]
#[ensures(s.subsequence(0, i + 1).len() == i + 1)]
pub fn lemma_subseq_step(s: Seq<u8>, i: Int) {}

/// The value of a prefix never exceeds the value of the whole digit string:
/// each appended digit multiplies by 10 (≥ 1) and adds a non-negative digit.
/// Justifies reporting "overflow of the whole string" when the running
/// accumulator overflows mid-parse.
#[logic]
#[variant(s.len() - i)]
#[requires(all_digits(s))]
#[requires(0 <= i && i <= s.len())]
#[ensures(dec_value(s.subsequence(0, i)) <= dec_value(s))]
pub fn lemma_prefix_le(s: Seq<u8>, i: Int) {
    pearlite! {
        if i == s.len() {
            lemma_subseq_full(s)
        } else {
            {
                lemma_prefix_le(s, i + 1);
                lemma_subseq_step(s, i);
                lemma_value_nonneg(s.subsequence(0, i))
            }
        }
    }
}

/// Bool form of `lemma_prefix_le`, assertable from executable code
/// (same pattern as `lemma_mono_run_holds` in mir-creusot-decode-wl-exec).
#[logic(open)]
#[requires(all_digits(s))]
#[requires(0 <= i && i <= s.len())]
#[ensures(result)]
pub fn prefix_le_holds(s: Seq<u8>, i: Int) -> bool {
    pearlite! {
        { lemma_prefix_le(s, i);
          dec_value(s.subsequence(0, i)) <= dec_value(s) }
    }
}

// ---------------------------------------------------------------------------
// Stage A executables: the numeral core.
// ---------------------------------------------------------------------------

/// Canonical ASCII decimal of `n` — the recursive core of prod's
/// `format!("{integer_part}")` (which Creusot cannot translate).
/// Fully characterized: digits only, exact denotation, no leading zero.
#[check(terminates)]
#[variant(n@)]
#[ensures(canonical_dec(result@))]
#[ensures(dec_value(result@) == n@)]
pub fn format_uint(n: u128) -> Vec<u8> {
    if n < 10 {
        let mut v = Vec::new();
        v.push(48u8 + n as u8);
        v
    } else {
        let mut v = format_uint(n / 10);
        let prefix = snapshot!(v@);
        v.push(48u8 + (n % 10) as u8);
        // push_back/pop_back identity, as an extensionality nudge:
        proof_assert!(v@.pop_back().ext_eq(*prefix));
        v
    }
}

/// Decimal parser — the model of prod's `U256::from_dec_str` leaf: accepts
/// exactly the non-empty all-digit strings whose value fits the integer
/// type, and returns exactly the denotation. The `None` clause is an iff,
/// so "helpful" parser lenience (signs, whitespace, exponents) is a spec
/// violation, per NAC-VAL-4.
#[check(terminates)]
#[ensures(match result {
    Some(v) => s@.len() >= 1 && all_digits(s@)
               && v@ == dec_value(s@) && dec_value(s@) <= u128::MAX@,
    None => s@.len() == 0 || !all_digits(s@) || dec_value(s@) > u128::MAX@,
})]
pub fn parse_uint(s: &[u8]) -> Option<u128> {
    if s.len() == 0 {
        return None;
    }
    let mut acc: u128 = 0;
    let mut i: usize = 0;
    #[variant(s@.len() - i@)]
    #[invariant(i@ <= s@.len())]
    #[invariant(all_digits(s@.subsequence(0, i@)))]
    #[invariant(acc@ == dec_value(s@.subsequence(0, i@)))]
    while i < s.len() {
        let c = s[i];
        if c < 48 || c > 57 {
            return None;
        }
        let shifted = match acc.checked_mul(10) {
            Some(x) => x,
            None => {
                // acc*10 > MAX, and the full value only grows from here
                // (ambient lemma_prefix_le on the (i+1)-prefix).
                proof_assert!(s@.subsequence(0, i@ + 1).pop_back()
                    .ext_eq(s@.subsequence(0, i@)));
                proof_assert!(dec_value(s@.subsequence(0, i@ + 1)) > u128::MAX@);
                proof_assert!(all_digits(s@) ==> prefix_le_holds(s@, i@ + 1));
                return None;
            }
        };
        acc = match shifted.checked_add((c - 48) as u128) {
            Some(x) => x,
            None => {
                proof_assert!(s@.subsequence(0, i@ + 1).pop_back()
                    .ext_eq(s@.subsequence(0, i@)));
                proof_assert!(dec_value(s@.subsequence(0, i@ + 1)) > u128::MAX@);
                proof_assert!(all_digits(s@) ==> prefix_le_holds(s@, i@ + 1));
                return None;
            }
        };
        proof_assert!(s@.subsequence(0, i@ + 1).pop_back()
            .ext_eq(s@.subsequence(0, i@)));
        i += 1;
    }
    proof_assert!(s@.subsequence(0, s@.len()).ext_eq(s@));
    Some(acc)
}

/// **Stage A theorem — canonical numeral round-trip**: parsing a formatted
/// `u128` always succeeds and returns the same number. This is the numeral
/// core of NAC-VAL-1/2 (the full statements compose it with the fraction
/// assembly of Stage B).
#[check(terminates)]
#[ensures(match result {
    Some(v) => v@ == n@,
    None => false,
})]
pub fn uint_roundtrip(n: u128) -> Option<u128> {
    let s = format_uint(n);
    parse_uint(&s)
}

// ===========================================================================
// Stage B — the tez fraction assembly (prod structure, headers.rs:160-247).
// B1: pow10 executable + the numeral workhorse lemmas.
// ===========================================================================

/// `pow10` is positive.
#[logic]
#[variant(n)]
#[requires(n >= 0)]
#[ensures(pow10(n) >= 1)]
pub fn lemma_pow10_pos(n: Int) {
    pearlite! { if n <= 0 { () } else { lemma_pow10_pos(n - 1) } }
}

/// `10^d` as `u128`, for the two production decimal widths
/// (`U256::exp10(decimals)` in prod, `headers.rs:167`).
#[check(terminates)]
#[requires(d@ == 6 || d@ == 18)]
#[ensures(result@ == pow10(d@))]
#[ensures(result@ >= 1)]
pub fn pow10_exec(d: usize) -> u128 {
    if d == 6 {
        1_000_000
    } else {
        1_000_000_000_000_000_000
    }
}

/// Slice/`pop_back` commutation facts for the decomposition induction
/// (pure extensionality, proven by the solver from the Seq axioms).
#[logic]
#[requires(s.len() >= 1)]
#[requires(0 <= k && k <= s.len() - 1)]
#[ensures(s.pop_back().subsequence(0, k) == s.subsequence(0, k))]
#[ensures(s.pop_back().subsequence(k, s.len() - 1) == s.subsequence(k, s.len()).pop_back())]
#[ensures(s.subsequence(k, s.len()).len() == s.len() - k)]
#[ensures(s.subsequence(k, s.len())[s.len() - 1 - k] == s[s.len() - 1])]
pub fn lemma_split_pop(s: Seq<u8>, k: Int) {}

/// Euclidean uniqueness: `v = q·d + r ∧ 0 ≤ r < d ⟹ v / d = q`.
#[logic]
#[requires(d >= 1)]
#[requires(0 <= r && r < d)]
#[requires(q >= 0)]
#[requires(v == q * d + r)]
#[ensures(v / d == q)]
pub fn lemma_euclid_div(v: Int, q: Int, d: Int, r: Int) {}

/// **Decomposition**: splitting a digit string at `k` splits its value:
/// `value(s) = value(s[..k]) · 10^(len−k) + value(s[k..])`.
/// The single workhorse behind left-pad ("leading zeros are free"),
/// trailing-zero stripping, and digit-truncation-as-division.
#[logic]
#[variant(s.len() - k)]
#[requires(0 <= k && k <= s.len())]
#[ensures(dec_value(s) == dec_value(s.subsequence(0, k)) * pow10(s.len() - k)
          + dec_value(s.subsequence(k, s.len())))]
pub fn lemma_decompose(s: Seq<u8>, k: Int) {
    pearlite! {
        if k == s.len() {
            lemma_subseq_full(s)
        } else {
            {
                lemma_decompose(s.pop_back(), k);
                lemma_split_pop(s, k)
            }
        }
    }
}

/// **Bound**: a `len`-digit string denotes a value `< 10^len`.
#[logic]
#[variant(s.len())]
#[requires(all_digits(s))]
#[ensures(0 <= dec_value(s) && dec_value(s) < pow10(s.len()))]
pub fn lemma_value_bound(s: Seq<u8>) {
    pearlite! {
        if s.len() == 0 {
            ()
        } else {
            lemma_value_bound(s.pop_back())
        }
    }
}

/// **Truncation is division**: keeping the first `k` digits of a digit
/// string divides its value by `10^(len−k)` (floor). The heart of the
/// ADR L2-1004 no-mint property (NAC-VAL-3).
#[logic]
#[requires(all_digits(s))]
#[requires(0 <= k && k <= s.len())]
#[ensures(dec_value(s.subsequence(0, k)) == dec_value(s) / pow10(s.len() - k))]
pub fn lemma_trunc_is_div(s: Seq<u8>, k: Int) {
    pearlite! {
        {
            lemma_decompose(s, k);
            lemma_pow10_pos(s.len() - k);
            lemma_value_bound(s.subsequence(k, s.len()));
            lemma_value_nonneg(s.subsequence(0, k));
            lemma_euclid_div(
                dec_value(s),
                dec_value(s.subsequence(0, k)),
                pow10(s.len() - k),
                dec_value(s.subsequence(k, s.len())),
            )
        }
    }
}

// ---------------------------------------------------------------------------
// B1b: remaining lemmas + bool-form wrappers for executable proofs.
// ---------------------------------------------------------------------------

/// `10^(a+b) = 10^a · 10^b`.
#[logic]
#[variant(a)]
#[requires(a >= 0 && b >= 0)]
#[ensures(pow10(a + b) == pow10(a) * pow10(b))]
pub fn lemma_pow10_add(a: Int, b: Int) {
    pearlite! { if a <= 0 { () } else { lemma_pow10_add(a - 1, b) } }
}

/// An all-'0' digit string denotes 0.
#[logic]
#[variant(s.len())]
#[requires(forall<j: Int> 0 <= j && j < s.len() ==> s[j]@ == 48)]
#[ensures(dec_value(s) == 0)]
pub fn lemma_zeros_value(s: Seq<u8>) {
    pearlite! { if s.len() == 0 { () } else { lemma_zeros_value(s.pop_back()) } }
}

/// Strict multiplicative monotonicity (nonlinear nudge for the solvers).
#[logic]
#[requires(0 <= r && r < d && p >= 1)]
#[ensures(r * p < d * p)]
pub fn lemma_mult_lt(r: Int, d: Int, p: Int) {}

/// Scaling cancellation: `a·10^k / 10^(k+m) = a / 10^m` (for `a ≥ 0`).
#[logic]
#[requires(a >= 0 && k >= 0 && m >= 0)]
#[ensures(a * pow10(k) / pow10(k + m) == a / pow10(m))]
pub fn lemma_div_scale(a: Int, k: Int, m: Int) {
    pearlite! {
        {
            lemma_pow10_add(k, m);
            lemma_pow10_pos(k);
            lemma_pow10_pos(m);
            lemma_mult_lt(a % pow10(m), pow10(m), pow10(k));
            lemma_euclid_div(
                a * pow10(k),
                a / pow10(m),
                pow10(k) * pow10(m),
                (a % pow10(m)) * pow10(k),
            )
        }
    }
}

/// `pow10` is monotone.
#[logic]
#[variant(b - a)]
#[requires(0 <= a && a <= b)]
#[ensures(pow10(a) <= pow10(b))]
pub fn lemma_pow10_mono(a: Int, b: Int) {
    pearlite! { if a == b { () } else { { lemma_pow10_mono(a, b - 1); lemma_pow10_pos(b - 1) } } }
}

/// Multiplying a non-negative by `p ≥ 1` does not shrink it.
#[logic]
#[requires(a >= 0 && p >= 1)]
#[ensures(a * p >= a)]
pub fn lemma_mult_ge(a: Int, p: Int) {}

/// Product of non-negatives is non-negative.
#[logic]
#[requires(a >= 0 && b >= 0)]
#[ensures(a * b >= 0)]
pub fn lemma_mult_nonneg(a: Int, b: Int) {}

/// A canonical numeral of length ≥ 2 denotes at least `10^(len−1)`
/// (its leading digit is non-zero). Pins "remainder_str has ≤ d digits".
#[logic]
#[variant(s.len())]
#[requires(canonical_dec(s) && s.len() >= 2)]
#[ensures(dec_value(s) >= pow10(s.len() - 1))]
pub fn lemma_canonical_min(s: Seq<u8>) {
    pearlite! {
        if s.len() == 2 {
            ()
        } else {
            { lemma_canonical_min(s.pop_back()); lemma_pow10_pos(s.len() - 2) }
        }
    }
}

/// Bool forms, assertable from executable code.
#[logic(open)]
#[requires(0 <= k && k <= s.len())]
#[ensures(result)]
pub fn decompose_holds(s: Seq<u8>, k: Int) -> bool {
    pearlite! {
        { lemma_decompose(s, k);
          dec_value(s) == dec_value(s.subsequence(0, k)) * pow10(s.len() - k)
              + dec_value(s.subsequence(k, s.len())) }
    }
}

#[logic(open)]
#[requires(forall<j: Int> 0 <= j && j < s.len() ==> s[j]@ == 48)]
#[ensures(result)]
pub fn zeros_value_holds(s: Seq<u8>) -> bool {
    pearlite! { { lemma_zeros_value(s); dec_value(s) == 0 } }
}

#[logic(open)]
#[requires(all_digits(s))]
#[ensures(result)]
pub fn value_bound_holds(s: Seq<u8>) -> bool {
    pearlite! {
        { lemma_value_bound(s);
          0 <= dec_value(s) && dec_value(s) < pow10(s.len()) }
    }
}

#[logic(open)]
#[requires(all_digits(s))]
#[requires(0 <= k && k <= s.len())]
#[ensures(result)]
pub fn trunc_is_div_holds(s: Seq<u8>, k: Int) -> bool {
    pearlite! {
        { lemma_trunc_is_div(s, k);
          dec_value(s.subsequence(0, k)) == dec_value(s) / pow10(s.len() - k) }
    }
}

#[logic(open)]
#[requires(d >= 1 && 0 <= r && r < d && q >= 0 && v == q * d + r)]
#[ensures(result)]
pub fn euclid_div_holds(v: Int, q: Int, d: Int, r: Int) -> bool {
    pearlite! { { lemma_euclid_div(v, q, d, r); v / d == q } }
}

#[logic(open)]
#[requires(a >= 0 && b >= 0)]
#[ensures(result)]
pub fn pow10_add_holds(a: Int, b: Int) -> bool {
    pearlite! { { lemma_pow10_add(a, b); pow10(a + b) == pow10(a) * pow10(b) } }
}

#[logic(open)]
#[requires(a >= 0 && k >= 0 && m >= 0)]
#[ensures(result)]
pub fn div_scale_holds(a: Int, k: Int, m: Int) -> bool {
    pearlite! {
        { lemma_div_scale(a, k, m);
          a * pow10(k) / pow10(k + m) == a / pow10(m) }
    }
}

#[logic(open)]
#[requires(0 <= a && a <= b)]
#[ensures(result)]
pub fn pow10_mono_holds(a: Int, b: Int) -> bool {
    pearlite! { { lemma_pow10_mono(a, b); pow10(a) <= pow10(b) } }
}

#[logic(open)]
#[requires(a >= 0 && p >= 1)]
#[ensures(result)]
pub fn mult_ge_holds(a: Int, p: Int) -> bool {
    pearlite! { { lemma_mult_ge(a, p); a * p >= a } }
}

#[logic(open)]
#[requires(a >= 0 && b >= 0)]
#[ensures(result)]
pub fn mult_nonneg_holds(a: Int, b: Int) -> bool {
    pearlite! { { lemma_mult_nonneg(a, b); a * b >= 0 } }
}

#[logic(open)]
#[requires(canonical_dec(s) && s.len() >= 2)]
#[ensures(result)]
pub fn canonical_min_holds(s: Seq<u8>) -> bool {
    pearlite! { { lemma_canonical_min(s); dec_value(s) >= pow10(s.len() - 1) } }
}

// ---------------------------------------------------------------------------
// B2: executable helpers (loops the prod code does via std string methods).
// ---------------------------------------------------------------------------

/// `s.bytes().all(is_ascii_digit)` (prod `headers.rs:211,214`).
#[check(terminates)]
#[ensures(result == all_digits(s@))]
pub fn check_digits(s: &[u8]) -> bool {
    let mut i: usize = 0;
    #[variant(s@.len() - i@)]
    #[invariant(i@ <= s@.len())]
    #[invariant(forall<j: Int> 0 <= j && j < i@ ==> is_digit(s@[j]))]
    while i < s.len() {
        let c = s[i];
        if c < 48 || c > 57 {
            return false;
        }
        i += 1;
    }
    true
}

/// Index of the first `'.'`, or `len` (prod: `split_once('.')`,
/// `headers.rs:201`).
#[check(terminates)]
#[ensures(result@ <= s@.len())]
#[ensures(forall<j: Int> 0 <= j && j < result@ ==> s@[j]@ != 46)]
#[ensures(result@ < s@.len() ==> s@[result@]@ == 46)]
pub fn find_dot(s: &[u8]) -> usize {
    let mut i: usize = 0;
    #[variant(s@.len() - i@)]
    #[invariant(i@ <= s@.len())]
    #[invariant(forall<j: Int> 0 <= j && j < i@ ==> s@[j]@ != 46)]
    while i < s.len() {
        if s[i] == 46 {
            return i;
        }
        i += 1;
    }
    i
}

/// Copy `s[a..b]` into a fresh `Vec` (slice views, made explicit).
#[check(terminates)]
#[requires(a@ <= b@ && b@ <= s@.len())]
#[ensures(result@ == s@.subsequence(a@, b@))]
pub fn copy_range(s: &[u8], a: usize, b: usize) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    let mut i = a;
    #[variant(b@ - i@)]
    #[invariant(a@ <= i@ && i@ <= b@)]
    #[invariant(out@.len() == i@ - a@)]
    #[invariant(forall<j: Int> 0 <= j && j < out@.len() ==> out@[j] == s@[a@ + j])]
    while i < b {
        out.push(s[i]);
        i += 1;
    }
    proof_assert!(out@.ext_eq(s@.subsequence(a@, b@)));
    out
}

/// Append `src` to `out` (prod: string concatenation in `format!`).
#[check(terminates)]
#[ensures((^out)@.len() == out@.len() + src@.len())]
#[ensures(forall<j: Int> 0 <= j && j < out@.len() ==> (^out)@[j] == out@[j])]
#[ensures(forall<j: Int> out@.len() <= j && j < out@.len() + src@.len()
          ==> (^out)@[j] == src@[j - out@.len()])]
pub fn append(out: &mut Vec<u8>, src: &Vec<u8>) {
    let base = snapshot!(out@);
    let mut j: usize = 0;
    #[variant(src@.len() - j@)]
    #[invariant(j@ <= src@.len())]
    #[invariant(out@.len() == base.len() + j@)]
    #[invariant(forall<i: Int> 0 <= i && i < base.len() ==> out@[i] == base[i])]
    #[invariant(forall<i: Int> base.len() <= i && i < base.len() + j@
        ==> out@[i] == src@[i - base.len()])]
    while j < src.len() {
        out.push(src[j]);
        j += 1;
    }
}

/// Left-pad with `'0'` to exactly `width` (prod:
/// `format!("{remainder_str:0>decimals$}")`, `headers.rs:176`).
#[check(terminates)]
#[requires(s@.len() <= width@)]
#[ensures(result@.len() == width@)]
#[ensures(forall<j: Int> 0 <= j && j < width@ - s@.len() ==> result@[j]@ == 48)]
#[ensures(forall<j: Int> width@ - s@.len() <= j && j < width@
          ==> result@[j] == s@[j - (width@ - s@.len())])]
pub fn lpad_zeros(s: &Vec<u8>, width: usize) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    let pad = width - s.len();
    let mut k: usize = 0;
    #[variant(pad@ - k@)]
    #[invariant(k@ <= pad@)]
    #[invariant(out@.len() == k@)]
    #[invariant(forall<j: Int> 0 <= j && j < k@ ==> out@[j]@ == 48)]
    while k < pad {
        out.push(48);
        k += 1;
    }
    append(&mut out, s);
    out
}

/// Right-pad with `'0'` to exactly `width` (prod:
/// `format!("{frac_str:0<decimals$}")`, `headers.rs:238`).
#[check(terminates)]
#[requires(s@.len() <= width@)]
#[ensures(result@.len() == width@)]
#[ensures(forall<j: Int> 0 <= j && j < s@.len() ==> result@[j] == s@[j])]
#[ensures(forall<j: Int> s@.len() <= j && j < width@ ==> result@[j]@ == 48)]
pub fn rpad_zeros(s: &Vec<u8>, width: usize) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    append(&mut out, s);
    let mut k = s.len();
    #[variant(width@ - k@)]
    #[invariant(s@.len() <= k@ && k@ <= width@)]
    #[invariant(out@.len() == k@)]
    #[invariant(forall<j: Int> 0 <= j && j < s@.len() ==> out@[j] == s@[j])]
    #[invariant(forall<j: Int> s@.len() <= j && j < k@ ==> out@[j]@ == 48)]
    while k < width {
        out.push(48);
        k += 1;
    }
    out
}

/// Strip trailing `'0'` bytes (prod: `trim_end_matches('0')`,
/// `headers.rs:177`).
#[check(terminates)]
#[ensures(result@.len() <= s@.len())]
#[ensures(result@ == s@.subsequence(0, result@.len()))]
#[ensures(forall<j: Int> result@.len() <= j && j < s@.len() ==> s@[j]@ == 48)]
#[ensures(result@.len() > 0 ==> result@[result@.len() - 1]@ != 48)]
pub fn trim_trailing_zeros(s: &Vec<u8>) -> Vec<u8> {
    let mut end = s.len();
    #[variant(end@)]
    #[invariant(end@ <= s@.len())]
    #[invariant(forall<j: Int> end@ <= j && j < s@.len() ==> s@[j]@ == 48)]
    while end > 0 && s[end - 1] == 48 {
        end -= 1;
    }
    copy_range(s, 0, end)
}

// ---------------------------------------------------------------------------
// B2: the tez string spec (logic) — split shape, denotation, parseability.
// ---------------------------------------------------------------------------

/// `i` is the first-`'.'` split position of `s` (or `len` when no dot).
#[logic(open)]
pub fn dot_split_at(s: Seq<u8>, i: Int) -> bool {
    pearlite! {
        0 <= i && i <= s.len()
        && (forall<j: Int> 0 <= j && j < i ==> s[j]@ != 46)
        && (i == s.len() || s[i]@ == 46)
    }
}

/// The fraction slice under split `i` (empty when no dot).
#[logic(open)]
#[requires(0 <= i && i <= s.len())]
pub fn frac_of(s: Seq<u8>, i: Int) -> Seq<u8> {
    pearlite! {
        if i < s.len() { s.subsequence(i + 1, s.len()) } else { Seq::empty() }
    }
}

/// Kept fraction length at `d` decimals (ADR L2-1004 truncation).
#[logic(open)]
#[requires(0 <= i && i <= s.len())]
pub fn flen(s: Seq<u8>, i: Int, d: Int) -> Int {
    pearlite! {
        if frac_of(s, i).len() <= d { frac_of(s, i).len() } else { d }
    }
}

/// Denotation of a tez decimal string in `10^-d` units:
/// `value(int) · 10^d + value(frac⌈d⌉) · 10^(d − |frac⌈d⌉|)`.
#[logic(open)]
#[requires(0 <= i && i <= s.len() && d >= 0)]
pub fn tez_den(s: Seq<u8>, i: Int, d: Int) -> Int {
    pearlite! {
        dec_value(s.subsequence(0, i)) * pow10(d)
        + dec_value(frac_of(s, i).subsequence(0, flen(s, i, d)))
          * pow10(d - flen(s, i, d))
    }
}

/// What `parse_tez_amount` accepts: non-empty, not a bare `"."`, digit
/// parts, and a denotation that fits the integer type.
#[logic(open)]
#[requires(0 <= i && i <= s.len() && d >= 0)]
pub fn parseable(s: Seq<u8>, i: Int, d: Int) -> bool {
    pearlite! {
        s.len() >= 1
        && !(i == 0 && i < s.len() && i + 1 == s.len())
        && all_digits(s.subsequence(0, i))
        && all_digits(frac_of(s, i))
        && tez_den(s, i, d) <= u128::MAX@
    }
}

// ---------------------------------------------------------------------------
// B2: format_tez_amount / parse_tez_amount (prod structure).
// ---------------------------------------------------------------------------

/// Proof-friendly `format_tez_amount` (prod `headers.rs:160-180`): zero
/// short-circuit, divmod, integer-only fast path, else left-pad the
/// remainder to `decimals` digits and strip trailing zeros.
///
/// The single postcondition is the exact interface the parser needs:
/// the output has a first-dot split that is parseable and denotes `amount`.
#[check(terminates)]
#[requires(decimals@ == 6 || decimals@ == 18)]
#[ensures(exists<i: Int> dot_split_at(result@, i)
          && parseable(result@, i, decimals@)
          && frac_of(result@, i).len() <= decimals@
          && tez_den(result@, i, decimals@) == amount@)]
pub fn format_tez_amount(amount: u128, decimals: usize) -> Vec<u8> {
    if amount == 0 {
        let mut out: Vec<u8> = Vec::new();
        out.push(48);
        proof_assert!(out@.pop_back().ext_eq(Seq::empty()));
        proof_assert!(out@.subsequence(0, 1).ext_eq(out@));
        proof_assert!(dot_split_at(out@, 1));
        proof_assert!(frac_of(out@, 1).len() == 0);
        proof_assert!(tez_den(out@, 1, decimals@) == amount@);
        proof_assert!(parseable(out@, 1, decimals@));
        return out;
    }
    let divisor = pow10_exec(decimals);
    let integer_part = amount / divisor;
    let remainder = amount % divisor;
    if remainder == 0 {
        let out = format_uint(integer_part);
        proof_assert!(out@.subsequence(0, out@.len()).ext_eq(out@));
        proof_assert!(value_bound_holds(out@));
        proof_assert!(amount@ == integer_part@ * pow10(decimals@) + remainder@);
        proof_assert!(frac_of(out@, out@.len()).len() == 0);
        proof_assert!(dot_split_at(out@, out@.len()));
        proof_assert!(tez_den(out@, out@.len(), decimals@) == amount@);
        proof_assert!(parseable(out@, out@.len(), decimals@));
        return out;
    }
    let remainder_str = format_uint(remainder);
    // remainder = amount % 10^d < 10^d, and remainder_str is canonical, so
    // its length is at most d: a canonical numeral of length > d would
    // denote >= 10^(len-1) >= 10^d > remainder.
    proof_assert!(remainder_str@.len() >= 2 ==> canonical_min_holds(remainder_str@));
    proof_assert!(remainder_str@.len() > decimals@
        ==> pow10_mono_holds(decimals@, remainder_str@.len() - 1));
    proof_assert!(remainder_str@.len() <= decimals@);
    let padded = lpad_zeros(&remainder_str, decimals);
    // dec_value(padded) == remainder: zeros prefix + remainder_str suffix.
    proof_assert!(decompose_holds(padded@, decimals@ - remainder_str@.len()));
    proof_assert!(zeros_value_holds(
        padded@.subsequence(0, decimals@ - remainder_str@.len())));
    proof_assert!(padded@
        .subsequence(decimals@ - remainder_str@.len(), decimals@)
        .ext_eq(remainder_str@));
    proof_assert!(dec_value(padded@) == remainder@);
    proof_assert!(all_digits(padded@));
    let trimmed = trim_trailing_zeros(&padded);
    proof_assert!(forall<j: Int> 0 <= j && j < trimmed@.len()
        ==> trimmed@[j] == padded@[j]);
    proof_assert!(all_digits(trimmed@));
    // dec_value(padded) == dec_value(trimmed) * 10^(d - |trimmed|).
    proof_assert!(decompose_holds(padded@, trimmed@.len()));
    proof_assert!(zeros_value_holds(
        padded@.subsequence(trimmed@.len(), padded@.len())));
    // trimmed is non-empty: an all-zero padded would denote 0 != remainder.
    proof_assert!(trimmed@.len() > 0);
    let mut out = format_uint(integer_part);
    let int_len = out.len();
    let int_snap = snapshot!(out@);
    out.push(46);
    append(&mut out, &trimmed);
    // The split witness is int_len: digits, then '.', then trimmed.
    proof_assert!(out@.len() == int_len@ + 1 + trimmed@.len());
    proof_assert!(out@.subsequence(0, int_len@).ext_eq(*int_snap));
    proof_assert!(out@[int_len@]@ == 46);
    proof_assert!(dot_split_at(out@, int_len@));
    proof_assert!(forall<j: Int> 0 <= j && j < trimmed@.len()
        ==> out@[int_len@ + 1 + j] == trimmed@[j]);
    proof_assert!(out@.subsequence(int_len@ + 1, out@.len()).ext_eq(trimmed@));
    proof_assert!(frac_of(out@, int_len@).ext_eq(trimmed@));
    proof_assert!(frac_of(out@, int_len@)
        .subsequence(0, trimmed@.len()).ext_eq(trimmed@));
    proof_assert!(frac_of(out@, int_len@).len() <= decimals@);
    proof_assert!(flen(out@, int_len@, decimals@) == trimmed@.len());
    proof_assert!(dec_value(out@.subsequence(0, int_len@)) == integer_part@);
    proof_assert!(dec_value(padded@)
        == dec_value(trimmed@) * pow10(decimals@ - trimmed@.len()));
    proof_assert!(dec_value(padded@) == remainder@);
    proof_assert!(amount@ == integer_part@ * pow10(decimals@) + remainder@);
    proof_assert!(tez_den(out@, int_len@, decimals@) == amount@);
    proof_assert!(parseable(out@, int_len@, decimals@));
    out
}

/// Proof-friendly `parse_tez_amount` (prod `headers.rs:182-247`): empty /
/// `"0"` short-circuits, first-dot split, full-part digit validation,
/// ADR L2-1004 truncation, right-pad, checked assembly.
///
/// Postcondition: for the (unique) first-dot split, `Some` returns exactly
/// the denotation and `None` happens exactly on non-parseable input.
#[check(terminates)]
#[requires(decimals@ == 6 || decimals@ == 18)]
#[ensures(forall<i: Int> dot_split_at(s@, i) ==> match result {
    Some(v) => v@ == tez_den(s@, i, decimals@) && parseable(s@, i, decimals@),
    None => !parseable(s@, i, decimals@),
})]
pub fn parse_tez_amount(s: &[u8], decimals: usize) -> Option<u128> {
    if s.len() == 0 {
        return None;
    }
    if s.len() == 1 && s[0] == 48 {
        // "0" short-circuit (prod headers.rs:189).
        proof_assert!(forall<i: Int> dot_split_at(s@, i) ==> i == 1);
        proof_assert!(s@.subsequence(0, 1).ext_eq(s@));
        proof_assert!(s@.pop_back().ext_eq(Seq::empty()));
        return Some(0);
    }
    let dot = find_dot(s);
    // Uniqueness: any first-dot split equals the scanned one.
    proof_assert!(forall<i: Int> dot_split_at(s@, i) ==> i == dot@);
    let int_len = dot;
    let frac_start = if dot < s.len() { dot + 1 } else { s.len() };
    if int_len == 0 && dot < s.len() && frac_start == s.len() {
        // "." alone (prod headers.rs:203).
        return None;
    }
    let int_part = copy_range(s, 0, int_len);
    let frac_full = copy_range(s, frac_start, s.len());
    proof_assert!(dot@ < s@.len() ==> frac_of(s@, dot@).ext_eq(frac_full@));
    proof_assert!(dot@ == s@.len() ==> frac_of(s@, dot@).ext_eq(frac_full@));
    // Digit validation on the FULL parts, before truncation
    // (prod headers.rs:211-216).
    if int_len > 0 && !check_digits(&int_part) {
        return None;
    }
    if frac_start < s.len() && !check_digits(&frac_full) {
        return None;
    }
    // Truncate excess decimal places (ADR L2-1004, prod headers.rs:220-224).
    let frac_len_full = s.len() - frac_start;
    let frac_keep = if frac_len_full > decimals { decimals } else { frac_len_full };
    let frac = copy_range(s, frac_start, frac_start + frac_keep);
    proof_assert!(frac@.ext_eq(
        frac_of(s@, dot@).subsequence(0, flen(s@, dot@, decimals@))));
    proof_assert!(all_digits(frac@));
    // Integer part value (prod headers.rs:226-231).
    let int_val: u128 = if int_len == 0 {
        0
    } else {
        match parse_uint(&int_part) {
            Some(v) => v,
            None => {
                // value(int) > MAX ⟹ den >= value(int)·10^d >= value(int) > MAX
                // ⟹ not parseable.
                proof_assert!(value_bound_holds(frac@));
                proof_assert!(lemma_pow10_pos(decimals@) == ());
                proof_assert!(dec_value(int_part@) > u128::MAX@);
                proof_assert!(mult_ge_holds(dec_value(int_part@), pow10(decimals@)));
                proof_assert!(lemma_pow10_pos(decimals@ - flen(s@, dot@, decimals@)) == ());
                proof_assert!(mult_nonneg_holds(
                    dec_value(frac_of(s@, dot@).subsequence(0, flen(s@, dot@, decimals@))),
                    pow10(decimals@ - flen(s@, dot@, decimals@))));
                proof_assert!(dec_value(s@.subsequence(0, dot@)) == dec_value(int_part@));
                proof_assert!(tez_den(s@, dot@, decimals@) > u128::MAX@);
                return None;
            }
        }
    };
    // Fraction value: right-pad to `decimals` then parse
    // (prod headers.rs:233-241).
    let frac_val: u128 = if frac.len() == 0 {
        0
    } else {
        let padded = rpad_zeros(&frac, decimals);
        proof_assert!(decompose_holds(padded@, frac@.len()));
        proof_assert!(padded@.subsequence(0, frac@.len()).ext_eq(frac@));
        proof_assert!(zeros_value_holds(
            padded@.subsequence(frac@.len(), decimals@)));
        proof_assert!(all_digits(padded@));
        match parse_uint(&padded) {
            Some(v) => v,
            None => {
                // parse_uint(None) here means dec_value(padded) > MAX, and the
                // denotation's fraction term IS dec_value(padded), so den > MAX
                // and the input is not parseable. (The branch is in fact
                // unreachable — value < 10^d <= 10^18 — but the postcondition
                // does not need that.)
                proof_assert!(padded@.len() == decimals@ && padded@.len() >= 1);
                proof_assert!(dec_value(padded@) > u128::MAX@);
                proof_assert!(dec_value(padded@)
                    == dec_value(frac@) * pow10(decimals@ - frac@.len()));
                proof_assert!(frac@.len() == flen(s@, dot@, decimals@));
                proof_assert!(dec_value(frac_of(s@, dot@).subsequence(0, flen(s@, dot@, decimals@)))
                    * pow10(decimals@ - flen(s@, dot@, decimals@)) > u128::MAX@);
                proof_assert!(value_bound_holds(s@.subsequence(0, dot@)));
                proof_assert!(lemma_pow10_pos(decimals@) == ());
                proof_assert!(mult_nonneg_holds(
                    dec_value(s@.subsequence(0, dot@)), pow10(decimals@)));
                proof_assert!(tez_den(s@, dot@, decimals@) > u128::MAX@);
                return None;
            }
        }
    };
    proof_assert!(frac_val@
        == dec_value(frac_of(s@, dot@).subsequence(0, flen(s@, dot@, decimals@)))
           * pow10(decimals@ - flen(s@, dot@, decimals@)));
    // Assembly (prod headers.rs:243-247).
    let divisor = pow10_exec(decimals);
    let scaled = match int_val.checked_mul(divisor) {
        Some(x) => x,
        None => {
            proof_assert!(value_bound_holds(
                frac_of(s@, dot@).subsequence(0, flen(s@, dot@, decimals@))));
            proof_assert!(lemma_pow10_pos(decimals@ - flen(s@, dot@, decimals@)) == ());
            proof_assert!(mult_nonneg_holds(
                dec_value(frac_of(s@, dot@).subsequence(0, flen(s@, dot@, decimals@))),
                pow10(decimals@ - flen(s@, dot@, decimals@))));
            proof_assert!(int_val@ == dec_value(s@.subsequence(0, dot@)));
            proof_assert!(dec_value(s@.subsequence(0, dot@)) * pow10(decimals@) > u128::MAX@);
            proof_assert!(tez_den(s@, dot@, decimals@) > u128::MAX@);
            return None;
        }
    };
    proof_assert!(int_val@ == dec_value(s@.subsequence(0, dot@)));
    proof_assert!(scaled@ == dec_value(s@.subsequence(0, dot@)) * pow10(decimals@));
    match scaled.checked_add(frac_val) {
        Some(x) => {
            proof_assert!(x@ == tez_den(s@, dot@, decimals@));
            Some(x)
        }
        None => {
            proof_assert!(tez_den(s@, dot@, decimals@) > u128::MAX@);
            return None;
        }
    }
}

// ===========================================================================
// B3 — the NAC-VAL theorems.
// ===========================================================================

/// Division by a positive divisor shrinks a non-negative dividend
/// (Euclidean `Div_bound`, surfaced as a lemma).
#[logic]
#[requires(a >= 0 && b >= 1)]
#[ensures(0 <= a / b && a / b <= a)]
pub fn lemma_div_le(a: Int, b: Int) {}

#[logic(open)]
#[requires(a >= 0 && b >= 1)]
#[ensures(result)]
pub fn div_le_holds(a: Int, b: Int) -> bool {
    pearlite! { { lemma_div_le(a, b); 0 <= a / b && a / b <= a } }
}

/// **Value-scale identity** (pure arithmetic core of the 18→6 crossing):
/// for `q, a ≥ 0` and a fraction of `fl ≤ 18` digits,
/// `(q·10¹⁸ + a·10^(18−fl)) / 10¹² = q·10⁶ + (a·10^(6−fl) | a/10^(fl−6))`.
#[logic]
#[requires(q >= 0 && a >= 0 && 0 <= fl && fl <= 18)]
#[ensures((q * pow10(18) + a * pow10(18 - fl)) / pow10(12)
          == q * pow10(6)
             + if fl <= 6 { a * pow10(6 - fl) } else { a / pow10(fl - 6) })]
pub fn lemma_value_scale(q: Int, a: Int, fl: Int) {
    pearlite! {
        if fl <= 6 {
            {
                lemma_pow10_pos(12);
                lemma_pow10_add(6 - fl, 12);
                lemma_pow10_add(6, 12);
                lemma_mult_nonneg(q, pow10(6));
                lemma_mult_nonneg(a, pow10(6 - fl));
                lemma_pow10_pos(6 - fl);
                lemma_pow10_pos(6);
                lemma_euclid_div(
                    q * pow10(18) + a * pow10(18 - fl),
                    q * pow10(6) + a * pow10(6 - fl),
                    pow10(12),
                    0,
                )
            }
        } else {
            {
                lemma_pow10_pos(12);
                lemma_pow10_pos(fl - 6);
                lemma_pow10_pos(18 - fl);
                lemma_pow10_pos(6);
                lemma_pow10_add(fl - 6, 18 - fl);
                lemma_pow10_add(6, 12);
                lemma_div_le(a, pow10(fl - 6));
                lemma_mult_lt(a % pow10(fl - 6), pow10(fl - 6), pow10(18 - fl));
                lemma_mult_nonneg(a % pow10(fl - 6), pow10(18 - fl));
                lemma_mult_nonneg(q, pow10(6));
                lemma_euclid_div(
                    q * pow10(18) + a * pow10(18 - fl),
                    q * pow10(6) + a / pow10(fl - 6),
                    pow10(12),
                    (a % pow10(fl - 6)) * pow10(18 - fl),
                )
            }
        }
    }
}

/// Unfolding helper: at 18 decimals a fraction of `fl ≤ 18` digits is kept
/// whole, so the denotation is the raw two-term expression.
#[logic]
#[requires(0 <= i && i <= s.len())]
#[requires(frac_of(s, i).len() <= 18)]
#[ensures(tez_den(s, i, 18)
          == dec_value(s.subsequence(0, i)) * pow10(18)
             + dec_value(frac_of(s, i)) * pow10(18 - frac_of(s, i).len()))]
pub fn lemma_den_unfold18(s: Seq<u8>, i: Int) {
    pearlite! { lemma_subseq_full(frac_of(s, i)) }
}

/// Unfolding helper: at 6 decimals, a short fraction (`fl ≤ 6`) is kept whole.
#[logic]
#[requires(0 <= i && i <= s.len())]
#[requires(frac_of(s, i).len() <= 6)]
#[ensures(tez_den(s, i, 6)
          == dec_value(s.subsequence(0, i)) * pow10(6)
             + dec_value(frac_of(s, i)) * pow10(6 - frac_of(s, i).len()))]
pub fn lemma_den_unfold6_lo(s: Seq<u8>, i: Int) {
    pearlite! { lemma_subseq_full(frac_of(s, i)) }
}

/// Unfolding helper: at 6 decimals, a long fraction (`fl > 6`) is truncated
/// to its first 6 digits, i.e. divided by `10^(fl−6)` (truncation-is-division).
#[logic]
#[requires(0 <= i && i <= s.len())]
#[requires(all_digits(frac_of(s, i)))]
#[requires(frac_of(s, i).len() > 6)]
#[ensures(tez_den(s, i, 6)
          == dec_value(s.subsequence(0, i)) * pow10(6)
             + dec_value(frac_of(s, i)) / pow10(frac_of(s, i).len() - 6))]
pub fn lemma_den_unfold6_hi(s: Seq<u8>, i: Int) {
    pearlite! { lemma_trunc_is_div(frac_of(s, i), 6) }
}

/// **Denotation scale**: reading the same tez string at 6 instead of 18
/// decimals divides the denotation by 10¹² (floor) — digit truncation
/// (ADR L2-1004) is division, end to end.
#[logic]
#[requires(0 <= i && i <= s.len())]
#[requires(all_digits(s.subsequence(0, i)) && all_digits(frac_of(s, i)))]
#[requires(frac_of(s, i).len() <= 18)]
#[ensures(tez_den(s, i, 6) == tez_den(s, i, 18) / pow10(12))]
pub fn lemma_den_scale(s: Seq<u8>, i: Int) {
    pearlite! {
        {
            lemma_value_nonneg(s.subsequence(0, i));
            lemma_value_nonneg(frac_of(s, i));
            lemma_den_unfold18(s, i);
            if frac_of(s, i).len() <= 6 {
                {
                    lemma_den_unfold6_lo(s, i);
                    lemma_value_scale(
                        dec_value(s.subsequence(0, i)),
                        dec_value(frac_of(s, i)),
                        frac_of(s, i).len(),
                    )
                }
            } else {
                {
                    lemma_den_unfold6_hi(s, i);
                    lemma_value_scale(
                        dec_value(s.subsequence(0, i)),
                        dec_value(frac_of(s, i)),
                        frac_of(s, i).len(),
                    )
                }
            }
        }
    }
}

#[logic(open)]
#[requires(0 <= i && i <= s.len())]
#[requires(all_digits(s.subsequence(0, i)) && all_digits(frac_of(s, i)))]
#[requires(frac_of(s, i).len() <= 18)]
#[ensures(result)]
pub fn den_scale_holds(s: Seq<u8>, i: Int) -> bool {
    pearlite! {
        { lemma_den_scale(s, i);
          tez_den(s, i, 6) == tez_den(s, i, 18) / pow10(12) }
    }
}

/// **NAC-VAL-1 / NAC-VAL-2** — same-precision round-trip: parsing a
/// formatted amount (mutez at 6 decimals, wei-scale at 18) always succeeds
/// and returns exactly the amount. No value distortion through the
/// `X-Tezos-Amount` header in either runtime's own precision.
#[check(terminates)]
#[requires(decimals@ == 6 || decimals@ == 18)]
#[ensures(match result {
    Some(v) => v@ == amount@,
    None => false,
})]
pub fn theorem_tez_roundtrip(amount: u128, decimals: usize) -> Option<u128> {
    let s = format_tez_amount(amount, decimals);
    parse_tez_amount(&s, decimals)
}

/// **NAC-VAL-3** — the no-mint crossing: format at 18 decimals (EVM wei
/// side), parse at 6 (Michelson mutez side, ADR L2-1004 truncation). The
/// result is exactly `⌊amount / 10¹²⌋`: a floor, never a ceiling — dust is
/// destroyed, never minted.
#[check(terminates)]
#[ensures(match result {
    Some(v) => v@ == amount@ / pow10(12),
    None => false,
})]
pub fn theorem_no_mint_crossing(amount: u128) -> Option<u128> {
    let s = format_tez_amount(amount, 18);
    proof_assert!(forall<i: Int>
        dot_split_at(s@, i) && all_digits(s@.subsequence(0, i))
            && all_digits(frac_of(s@, i)) && frac_of(s@, i).len() <= 18
        ==> den_scale_holds(s@, i));
    proof_assert!(div_le_holds(amount@, pow10(12)));
    parse_tez_amount(&s, 6)
}

// ===========================================================================
// B4 — the production wrappers (headers.rs:126-158) and the spec-exact
// theorem shapes. `parse_tez_to_mutez` adds the u64 cap on top of
// `parse_tez_amount`; NAC-VAL-1 and NAC-VAL-3 are stated on THESE in the
// spec, so the theorems below restate the proofs at the exact shape.
// ===========================================================================

/// Model of `format_tez_from_mutez` (`headers.rs:133-135`): format a u64
/// mutez amount at 6 decimals.
#[check(terminates)]
#[ensures(exists<i: Int> dot_split_at(result@, i)
          && parseable(result@, i, 6)
          && frac_of(result@, i).len() <= 6
          && tez_den(result@, i, 6) == mutez@)]
pub fn format_tez_from_mutez(mutez: u64) -> Vec<u8> {
    format_tez_amount(mutez as u128, 6)
}

/// Model of `format_tez_from_wei` (`headers.rs:126-128`), u128 standing in
/// for U256 (delta P1): format at 18 decimals.
#[check(terminates)]
#[ensures(exists<i: Int> dot_split_at(result@, i)
          && parseable(result@, i, 18)
          && frac_of(result@, i).len() <= 18
          && tez_den(result@, i, 18) == wei@)]
pub fn format_tez_from_wei(wei: u128) -> Vec<u8> {
    format_tez_amount(wei, 18)
}

/// Model of `parse_tez_to_mutez` (`headers.rs:148-158`): parse at 6
/// decimals, then reject amounts above `u64::MAX` ("TEZ amount too large
/// for mutez"). The cap is the one semantic addition of the prod wrapper.
#[check(terminates)]
#[ensures(forall<i: Int> dot_split_at(s@, i) ==> match result {
    Some(m) => m@ == tez_den(s@, i, 6)
               && parseable(s@, i, 6)
               && tez_den(s@, i, 6) <= u64::MAX@,
    None => !parseable(s@, i, 6) || tez_den(s@, i, 6) > u64::MAX@,
})]
pub fn parse_tez_to_mutez(s: &[u8]) -> Option<u64> {
    match parse_tez_amount(s, 6) {
        Some(amount) => {
            if amount > u64::MAX as u128 {
                return None;
            }
            Some(amount as u64)
        }
        None => None,
    }
}

/// **NAC-VAL-1, exactly as specified**:
/// `∀ m : u64. parse_tez_to_mutez(format_tez_from_mutez(m)) = Some(m)`
/// — through the production wrapper pair, u64 cap included.
#[check(terminates)]
#[ensures(result == Some(mutez))]
pub fn theorem_mutez_roundtrip_exact(mutez: u64) -> Option<u64> {
    let s = format_tez_from_mutez(mutez);
    parse_tez_to_mutez(&s)
}

/// **NAC-VAL-3, exactly as specified**:
/// `∀ w. ⌊w/10¹²⌋ ≤ u64::MAX ⟹
///      parse_tez_to_mutez(format_tez_from_wei(w)) = Some(⌊w/10¹²⌋)`
/// — the wei→string→mutez crossing through the production wrappers is the
/// floor division, u64 cap included (w at u128 scale, delta P1).
#[check(terminates)]
#[requires(wei@ / pow10(12) <= u64::MAX@)]
#[ensures(match result {
    Some(m) => m@ == wei@ / pow10(12),
    None => false,
})]
pub fn theorem_no_mint_to_mutez_exact(wei: u128) -> Option<u64> {
    let s = format_tez_from_wei(wei);
    proof_assert!(forall<i: Int>
        dot_split_at(s@, i) && all_digits(s@.subsequence(0, i))
            && all_digits(frac_of(s@, i)) && frac_of(s@, i).len() <= 18
        ==> den_scale_holds(s@, i));
    proof_assert!(div_le_holds(wei@, pow10(12)));
    parse_tez_to_mutez(&s)
}

/// **NAC-RCPT-VAL, divergence class (ii) — the dust bound (proving-session
/// target 2)**: on the wei→mutez crossing, the gap between the value a
/// receipt leg reports at wei scale and the durable mutez delta is exactly
/// `wei mod 10¹²` — bounded by one sub-µtez unit, debited never minted.
/// Corollary of the proven floor chain (`theorem_no_mint_to_mutez_exact`).
#[check(terminates)]
#[requires(wei@ / pow10(12) <= u64::MAX@)]
#[ensures(result.0@ == wei@ / pow10(12))]
#[ensures(result.1@ == wei@ % pow10(12))]
#[ensures(result.1@ < pow10(12))]
#[ensures(wei@ == result.0@ * pow10(12) + result.1@)]
pub fn theorem_rcptval_dust_bound(wei: u128) -> (u64, u128) {
    let m = match theorem_no_mint_to_mutez_exact(wei) {
        Some(m) => m,
        None => 0, // unreachable: the theorem's None arm is `false`
    };
    proof_assert!(m@ == wei@ / pow10(12));
    proof_assert!(pow10(12) > 0);
    let dust = wei - (m as u128) * 1_000_000_000_000u128;
    proof_assert!((1_000_000_000_000u128)@ == pow10(12));
    proof_assert!(wei@ == m@ * pow10(12) + wei@ % pow10(12));
    (m, dust)
}
