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
