//! NAC-EVT — CRAC-ID event merge uniqueness (proving-session target 3).
//!
//! Recopy of `merge_crac_internals` (`kernel/src/apply.rs:477-537`, master
//! `0766a884b0`) over a structural internal-op model. Audited patches
//! (P-ledger in SPIKE-FINDINGS): iterator `partition`/`extend`/`mem::take`
//! rewritten as index loops building a fresh vector — same final sequence.
#![cfg_attr(not(creusot), allow(unused))]
use creusot_std::logic::Seq;
use creusot_std::prelude::*;

/// Structural internal operation: the synthetic CRAC-ID event vs anything
/// else (regular transfer / origination / user EMIT), payload opaque.
pub enum Iop {
    Synth,
    Other(u64),
}

#[logic]
pub fn is_synth(i: Iop) -> bool {
    match i {
        Iop::Synth => true,
        Iop::Other(_) => false,
    }
}

/// Number of synthetic CRAC-ID events in a sequence.
#[logic]
#[variant(s.len())]
pub fn count_synth(s: Seq<Iop>) -> Int {
    if s.len() == 0 {
        0
    } else {
        (if is_synth(s[0]) { 1 } else { 0 }) + count_synth(s.subsequence(1, s.len()))
    }
}

/// Unfolding lemma: count over `push_back`.
#[logic]
#[variant(s.len())]
#[ensures(count_synth(s.push_back(x))
          == count_synth(s) + if is_synth(x) { 1 } else { 0 })]
pub fn lemma_count_push(s: Seq<Iop>, x: Iop) {
    if s.len() > 0 {
        proof_assert!(s.push_back(x).subsequence(1, s.len() + 1)
                      == s.subsequence(1, s.len()).push_back(x));
        lemma_count_push(s.subsequence(1, s.len()), x);
    } else {
        proof_assert!(s.push_back(x).subsequence(1, 1) == Seq::empty());
    }
}

/// Non-negativity of the count (needed: SMT cannot induct).
#[logic]
#[variant(s.len())]
#[ensures(count_synth(s) >= 0)]
pub fn lemma_count_nonneg(s: Seq<Iop>) {
    if s.len() > 0 {
        lemma_count_nonneg(s.subsequence(1, s.len()))
    }
}

/// Executable mirror of `is_synthetic_crac_event`.
#[check(terminates)]
#[ensures(result == is_synth(*i))]
pub fn is_synth_exec(i: &Iop) -> bool {
    matches!(i, Iop::Synth)
}

/// Contractual copy (the spikes avoid derives — DeepModel/ambiguity traps).
#[check(terminates)]
#[ensures(result == *i)]
pub fn dup(i: &Iop) -> Iop {
    match i {
        Iop::Synth => Iop::Synth,
        Iop::Other(v) => Iop::Other(*v),
    }
}

/// `merge_crac_internals`, structurally recopied: partition `other` into
/// synthetic events and the rest; if `target` has no synthetic event and
/// `other` has at least one, prepend exactly one; append the rest in order.
#[check(terminates)]
#[ensures(count_synth((^target)@)
          == count_synth((*target)@)
             + if count_synth((*target)@) == 0 && count_synth(other@) > 0 { 1 } else { 0 })]
pub fn merge_crac_internals(target: &mut Vec<Iop>, other: Vec<Iop>) {
    // Partition `other` (prod: Iterator::partition) — index loop, audited.
    let mut non_synth: Vec<Iop> = Vec::new();
    let mut synth: Vec<Iop> = Vec::new();
    let mut i: usize = 0;
    #[invariant(i@ <= other@.len())]
    #[invariant(count_synth(synth@) == synth@.len())]
    #[invariant(forall<q: Int> 0 <= q && q < synth@.len() ==> is_synth(synth@[q]))]
    #[invariant(count_synth(non_synth@) == 0)]
    #[invariant(synth@.len() <= count_synth(other@.subsequence(0, i@))
                && count_synth(other@.subsequence(0, i@)) <= synth@.len())]
    #[variant(other@.len() - i@)]
    while i < other.len() {
        let pre = snapshot!(i@);
        let s = snapshot!(synth@);
        let n = snapshot!(non_synth@);
        let x = dup(&other[i]);
        if is_synth_exec(&x) {
            synth.push(x);
            proof_assert!(lemma_count_push(*s, other@[*pre]); true);
        } else {
            non_synth.push(x);
            proof_assert!(lemma_count_push(*n, other@[*pre]); true);
        }
        proof_assert!(other@.subsequence(0, *pre + 1)
                      == other@.subsequence(0, *pre).push_back(other@[*pre]));
        proof_assert!(lemma_count_push(other@.subsequence(0, *pre), other@[*pre]); true);
        i += 1;
    }
    proof_assert!(other@.subsequence(0, other@.len()) == other@);
    proof_assert!(synth@.len() == count_synth(other@));

    // has_synthetic_event = any synth already in target (prod: .any()).
    let mut has = false;
    let mut j: usize = 0;
    #[invariant(j@ <= target@.len())]
    #[invariant(has == (count_synth(target@.subsequence(0, j@)) > 0))]
    #[variant(target@.len() - j@)]
    while j < target.len() {
        let pre = snapshot!(j@);
        if is_synth_exec(&target[j]) {
            has = true;
        }
        proof_assert!(target@.subsequence(0, *pre + 1)
                      == target@.subsequence(0, *pre).push_back(target@[*pre]));
        proof_assert!(lemma_count_push(target@.subsequence(0, *pre), target@[*pre]); true);
        proof_assert!(lemma_count_nonneg(target@.subsequence(0, *pre)); true);
        proof_assert!(lemma_count_nonneg(target@.subsequence(0, *pre + 1)); true);
        j += 1;
    }
    proof_assert!(target@.subsequence(0, target@.len()) == target@);
    proof_assert!(has == (count_synth(target@) > 0));

    // Rebuild (prod: mem::take + extend, audited): [one synth?] ++ old ++ rest.
    let mut out: Vec<Iop> = Vec::new();
    if !has && synth.len() > 0 {
        let e = snapshot!(out@);
        out.push(dup(&synth[0]));
        proof_assert!(lemma_count_push(*e, synth@[0]); true);
    }
    let base = snapshot!(out@);
    proof_assert!(count_synth(*base)
                  == if !has && synth@.len() > 0 { 1 } else { 0 });
    let mut k: usize = 0;
    #[invariant(k@ <= target@.len())]
    #[invariant(count_synth(out@)
                == count_synth(*base) + count_synth(target@.subsequence(0, k@)))]
    #[variant(target@.len() - k@)]
    while k < target.len() {
        let pre = snapshot!(k@);
        let o = snapshot!(out@);
        out.push(dup(&target[k]));
        proof_assert!(lemma_count_push(*o, target@[*pre]); true);
        proof_assert!(target@.subsequence(0, *pre + 1)
                      == target@.subsequence(0, *pre).push_back(target@[*pre]));
        proof_assert!(lemma_count_push(target@.subsequence(0, *pre), target@[*pre]); true);
        k += 1;
    }
    proof_assert!(target@.subsequence(0, target@.len()) == target@);
    let mid = snapshot!(out@);
    proof_assert!(count_synth(*mid) == count_synth(*base) + count_synth(target@));
    let mut m: usize = 0;
    #[invariant(m@ <= non_synth@.len())]
    #[invariant(count_synth(out@) == count_synth(*mid)
                + count_synth(non_synth@.subsequence(0, m@)))]
    #[variant(non_synth@.len() - m@)]
    while m < non_synth.len() {
        let pre = snapshot!(m@);
        let o = snapshot!(out@);
        out.push(dup(&non_synth[m]));
        proof_assert!(lemma_count_push(*o, non_synth@[*pre]); true);
        proof_assert!(non_synth@.subsequence(0, *pre + 1)
                      == non_synth@.subsequence(0, *pre).push_back(non_synth@[*pre]));
        proof_assert!(lemma_count_push(non_synth@.subsequence(0, *pre), non_synth@[*pre]); true);
        m += 1;
    }
    proof_assert!(non_synth@.subsequence(0, non_synth@.len()) == non_synth@);
    proof_assert!(lemma_count_nonneg(target@); true);
    proof_assert!(lemma_count_nonneg(other@); true);
    proof_assert!(count_synth(out@) == count_synth(*base) + count_synth(target@));
    proof_assert!(synth@.len() > 0 ==> count_synth(other@) > 0);
    proof_assert!(count_synth(other@) > 0 ==> synth@.len() > 0);
    proof_assert!(count_synth(out@)
                  == count_synth(target@)
                     + if count_synth(target@) == 0 && count_synth(other@) > 0 { 1 } else { 0 });
    *target = out;
}

/// **NAC-EVT merge uniqueness**: from per-receipt discipline (the target
/// receipt carries ≤ 1 synthetic CRAC-ID event), the merged receipt
/// carries **exactly one** iff either side carried one — never two,
/// never zero.
#[check(terminates)]
#[requires(count_synth(target@) <= 1)]
#[ensures(count_synth((^target)@) <= 1)]
#[ensures((count_synth((*target)@) > 0 || count_synth(other@) > 0)
          ==> count_synth((^target)@) == 1)]
#[ensures((count_synth((*target)@) == 0 && count_synth(other@) == 0)
          ==> count_synth((^target)@) == 0)]
pub fn theorem_evt_merge_unique(target: &mut Vec<Iop>, other: Vec<Iop>) {
    proof_assert!(lemma_count_nonneg(other@); true);
    proof_assert!(lemma_count_nonneg(target@); true);
    merge_crac_internals(target, other)
}
