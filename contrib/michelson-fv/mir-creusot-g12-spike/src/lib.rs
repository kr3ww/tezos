//! Grind batch **G12** — string / bytes operations.
//!
//! `SIZE`, `CONCAT`, `SLICE`, `COMPARE` (string and bytes share the code). Strings
//! model as `Seq` (bytes as `Seq` of octets). `SIZE` is **non-trusted** (`Vec::len`);
//! `CONCAT`/`SLICE` are the container boundary (`Seq` ensures, body uses unspecced
//! `Vec` growth — same trusted-boundary status as `big_map`); `COMPARE` is the opaque
//! lexicographic order. A length-conservation law is proven on top.

use creusot_std::macros::trusted;
use creusot_std::prelude::*;

/// A Michelson `string`/`bytes` value.
pub struct Str(Vec<i64>);

impl Str {
    /// Logical view: the sequence of code units / octets.
    #[logic]
    pub fn sview(self) -> Seq<i64> {
        pearlite! { self.0@ }
    }

    /// `SIZE`: number of code units (non-trusted — `Vec::len`).
    #[ensures(result@ == self.sview().len())]
    pub fn size(&self) -> usize {
        self.0.len()
    }

    /// `CONCAT`: `a ++ b` (container boundary).
    #[trusted]
    #[ensures(result.sview() == self.sview().concat(other.sview()))]
    pub fn concat(&self, other: &Str) -> Str {
        let mut v = self.0.clone();
        v.extend_from_slice(&other.0);
        Str(v)
    }

    /// `SLICE`: `Some(substring)` if `[offset, offset+len)` is in range, else `None`.
    #[trusted]
    #[ensures(match result {
        Some(s) => offset@ + len@ <= self.sview().len()
            && s.sview() == self.sview().subsequence(offset@, offset@ + len@),
        None => offset@ + len@ > self.sview().len(),
    })]
    pub fn slice(&self, offset: usize, len: usize) -> Option<Str> {
        if offset + len <= self.0.len() {
            Some(Str(self.0[offset..offset + len].to_vec()))
        } else {
            None
        }
    }

    /// `COMPARE`: lexicographic order as `-1`/`0`/`1` (opaque reference).
    #[trusted]
    #[ensures(result@ == strcmp(self.sview(), other.sview()))]
    pub fn compare(&self, other: &Str) -> i64 {
        // real impl would be a lexicographic compare; opaque for the spike
        if self.0.len() < other.0.len() { -1 } else if self.0.len() > other.0.len() { 1 } else { 0 }
    }
}

/// Opaque lexicographic order (the reference defines `COMPARE` by this symbol).
#[logic(opaque)]
pub fn strcmp(a: Seq<i64>, b: Seq<i64>) -> Int { dead }

// --- conservation law -------------------------------------------------------

/// **Length conservation:** `SIZE(CONCAT a b) == SIZE a + SIZE b` — the byte count
/// is exactly additive, proven from the `concat`/`size` contracts.
#[requires(a.sview().len() + b.sview().len() <= usize::MAX@)]
#[ensures(result@ == a.sview().len() + b.sview().len())]
pub fn concat_size_additive(a: &Str, b: &Str) -> usize {
    let c = a.concat(b);
    c.size()
}
