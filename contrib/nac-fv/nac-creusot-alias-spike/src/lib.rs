//! Creusot spike — **NAC-ALIAS: the alias system, generic over N runtimes**.
//!
//! **Sources**: the Registry trait + dispatcher
//! (`tezosx-interfaces/src/lib.rs`, `kernel/src/registry_impl.rs`),
//! `resolve_routing` (`tezosx-types/src/lib.rs:213-224`), the per-runtime
//! `ensure_alias` branch structure
//! (`tezosx-tezos-runtime/src/lib.rs:959-1100`: branch 1 recorded-alias
//! early return, the **Native-refusal capture guard**, branch 2/3
//! materialization), and the Linear RFCs *Cross-runtime contract calls in
//! Tezos X* (§ Accounts) and *Generalised alias code*.
//!
//! **The model.** Runtimes are arbitrary `usize` ids — nothing fixes their
//! number, so every theorem below holds for N runtimes (prod has two and
//! marks the `Transitive` routing arm "unreachable in two runtime mode";
//! here it is exercised and proven). Addresses are structural:
//! a native is `(rt, id)`, a derived alias is `(rt, basis_rt, basis_id)` —
//! making A2 (digest injectivity) and the repr-disjointness requirement
//! (address strings of distinct runtimes never collide) structural, and
//! making alias-of-alias **unrepresentable**, which encodes the
//! at-most-one-derivation design goal in the types (deltas PA1/PA2).
//!
//! The registry is the recorded classification store; `translate` is
//! `resolve_routing` recopied over it. Its `requires` captures the
//! **registry-completeness discipline** (translate only natives or
//! recorded aliases — prod guarantees it by ensuring before resolving,
//! `revm/src/journal.rs:673-777`): on an unrecorded alias, prod's
//! `Native` fallback would re-derive *from the alias itself* — a double
//! derivation that breaks chain collapse. See invariant I-11.

#![allow(unused)]
use creusot_std::prelude::*;

/// A model address: native to `rt`, or the derived alias **in** `rt` of
/// the native `(basis_rt, basis_id)`.
pub enum MAddr {
    Native { rt: usize, id: u64 },
    Derived { rt: usize, basis_rt: usize, basis_id: u64 },
}

/// The pure derivation `d_target(repr(native))` — what `compute_alias`
/// computes and what off-chain tools can recompute (RFC § Accounts:
/// "deterministically derived entirely from the origin address").
#[check(terminates)]
#[ensures(match result {
    MAddr::Derived { rt, basis_rt: b_rt, basis_id: b_id }
        => rt == target && b_rt == basis_rt && b_id == basis_id,
    _ => false,
})]
pub fn derive(target: usize, basis_rt: usize, basis_id: u64) -> MAddr {
    MAddr::Derived {
        rt: target,
        basis_rt,
        basis_id,
    }
}

/// A classification record for the derived address
/// `(rt, basis_rt, basis_id)`. `native = true` models an address recorded
/// `Origin::Native` (the state the capture guard protects).
pub struct Entry {
    pub rt: usize,
    pub basis_rt: usize,
    pub basis_id: u64,
    pub native: bool,
}

/// The registry: the durable classification store (prod: per-account
/// `/origin` records under each runtime's storage).
pub struct AliasRegistry {
    pub records: Vec<Entry>,
}

/// Record-key match.
#[logic(open)]
pub fn entry_matches(e: Entry, rt: Int, basis_rt: Int, basis_id: Int) -> bool {
    pearlite! { e.rt@ == rt && e.basis_rt@ == basis_rt && e.basis_id@ == basis_id }
}

/// Some record for this key exists.
#[logic(open)]
pub fn recorded(reg: AliasRegistry, rt: Int, basis_rt: Int, basis_id: Int) -> bool {
    pearlite! {
        exists<i: Int> 0 <= i && i < reg.records@.len()
            && entry_matches(reg.records@[i], rt, basis_rt, basis_id)
    }
}

/// Some **alias** (non-Native) record for this key exists.
#[logic(open)]
pub fn recorded_alias(reg: AliasRegistry, rt: Int, basis_rt: Int, basis_id: Int) -> bool {
    pearlite! {
        exists<i: Int> 0 <= i && i < reg.records@.len()
            && entry_matches(reg.records@[i], rt, basis_rt, basis_id)
            && !reg.records@[i].native
    }
}

/// A healthy registry: no derived address is recorded `Native` — the
/// state A2 (collision resistance) keeps prod in, and exactly what the
/// ensure-time capture guard refuses to corrupt.
#[logic(open)]
pub fn healthy(reg: AliasRegistry) -> bool {
    pearlite! {
        forall<i: Int> 0 <= i && i < reg.records@.len()
            ==> !reg.records@[i].native
    }
}

/// INV-REG: at most one record per derived address (key uniqueness) —
/// what makes the classification a function.
#[logic(open)]
pub fn inv_reg(reg: AliasRegistry) -> bool {
    pearlite! {
        forall<i: Int, k: Int> 0 <= i && i < k && k < reg.records@.len()
            ==> !(reg.records@[i].rt@ == reg.records@[k].rt@
                  && reg.records@[i].basis_rt@ == reg.records@[k].basis_rt@
                  && reg.records@[i].basis_id@ == reg.records@[k].basis_id@)
    }
}

impl AliasRegistry {
    #[check(terminates)]
    #[ensures(inv_reg(result) && result.records@.len() == 0)]
    pub fn new() -> Self {
        AliasRegistry {
            records: Vec::new(),
        }
    }

    /// `read_origin` over the record store (back-stop evidence out of
    /// scope — delta PA3): `None` = Unknown, `Some(true)` = Native,
    /// `Some(false)` = Alias.
    #[check(terminates)]
    #[requires(inv_reg(*self))]
    #[ensures(match result {
        Some(n) => exists<i: Int> 0 <= i && i < self.records@.len()
            && entry_matches(self.records@[i], rt@, basis_rt@, basis_id@)
            && self.records@[i].native == n,
        None => !recorded(*self, rt@, basis_rt@, basis_id@),
    })]
    pub fn lookup(&self, rt: usize, basis_rt: usize, basis_id: u64) -> Option<bool> {
        let mut i: usize = 0;
        #[variant(self.records@.len() - i@)]
        #[invariant(i@ <= self.records@.len())]
        #[invariant(forall<k: Int> 0 <= k && k < i@
            ==> !entry_matches(self.records@[k], rt@, basis_rt@, basis_id@))]
        while i < self.records.len() {
            let e = &self.records[i];
            if e.rt == rt && e.basis_rt == basis_rt && e.basis_id == basis_id {
                return Some(e.native);
            }
            i += 1;
        }
        None
    }

    /// `ensure_alias` (generic): branch 1 — already recorded as alias,
    /// return the derived address with **no state change**; capture guard
    /// — recorded `Native`, refuse (`tezosx-tezos-runtime/src/lib.rs:
    /// 1017-1021`); branch 2/3 — record + materialize (forwarder
    /// deployment collapsed into the record write, delta PA4).
    #[check(terminates)]
    #[requires(inv_reg(*self))]
    #[ensures(inv_reg(^self))]
    #[ensures(match result {
        // The returned address is exactly the pure derivation
        // (NAC-ALIAS-1: ensure ≡ compute, no ghost address) …
        Ok(a) => match a {
            MAddr::Derived { rt, basis_rt: b_rt, basis_id: b_id }
                => rt == target && b_rt == basis_rt && b_id == basis_id,
            _ => false,
        },
        // … and the only refusal is the capture guard.
        Err(_) => exists<i: Int> 0 <= i && i < self.records@.len()
            && entry_matches(self.records@[i], target@, basis_rt@, basis_id@)
            && self.records@[i].native,
    })]
    #[ensures(match result {
        Ok(_) => recorded_alias(^self, target@, basis_rt@, basis_id@),
        Err(_) => (^self).records@ == self.records@,
    })]
    // Frame: at most one record appended; existing records untouched.
    #[ensures(forall<i: Int> 0 <= i && i < self.records@.len()
              ==> (^self).records@[i] == self.records@[i])]
    #[ensures((^self).records@.len() == self.records@.len()
              || (^self).records@.len() == self.records@.len() + 1)]
    // Idempotence shape: if already recorded as alias, nothing changes.
    #[ensures(recorded_alias(*self, target@, basis_rt@, basis_id@)
              ==> (^self).records@ == self.records@)]
    // Any appended record is an alias record: health is preserved.
    #[ensures(forall<i: Int> self.records@.len() <= i && i < (^self).records@.len()
              ==> !(^self).records@[i].native)]
    pub fn ensure_alias(
        &mut self,
        target: usize,
        basis_rt: usize,
        basis_id: u64,
    ) -> Result<MAddr, ()> {
        match self.lookup(target, basis_rt, basis_id) {
            Some(false) => Ok(derive(target, basis_rt, basis_id)),
            Some(true) => Err(()),
            None => {
                self.records.push(Entry {
                    rt: target,
                    basis_rt,
                    basis_id,
                    native: false,
                });
                Ok(derive(target, basis_rt, basis_id))
            }
        }
    }

    /// `resolve_routing` + derivation, recopied generically
    /// (`tezosx-types/src/lib.rs:196-224`): a native source derives from
    /// its own repr; a recorded alias routes **from its recorded basis** —
    /// `RoundTrip` when the target is the basis runtime, `Transitive`
    /// otherwise (the arm prod marks "unreachable in two runtime mode").
    /// The `requires` is the registry-completeness discipline (I-11):
    /// prod always ensures before resolving; an unrecorded alias would
    /// fall into the `Native` arm and be re-derived from itself.
    #[check(terminates)]
    #[requires(inv_reg(*self))]
    #[requires(match source {
        MAddr::Native { .. } => true,
        MAddr::Derived { rt, basis_rt, basis_id }
            => recorded_alias(*self, rt@, basis_rt@, basis_id@),
    })]
    #[ensures(match source {
        // Native source: identity at home, pure derivation elsewhere.
        MAddr::Native { rt, id } =>
            (rt@ == target@ ==> result == MAddr::Native { rt: *rt, id: *id })
            && (rt@ != target@
                ==> result == MAddr::Derived { rt: target, basis_rt: *rt, basis_id: *id }),
        // Recorded alias: RoundTrip to the basis runtime, Transitive
        // (re-derive from the BASIS, never from the alias) elsewhere.
        MAddr::Derived { rt, basis_rt, basis_id } =>
            (basis_rt@ == target@
                ==> result == MAddr::Native { rt: *basis_rt, id: *basis_id })
            && (basis_rt@ != target@
                ==> result == MAddr::Derived {
                        rt: target, basis_rt: *basis_rt, basis_id: *basis_id }),
    })]
    pub fn translate(&self, source: &MAddr, target: usize) -> MAddr {
        match source {
            MAddr::Native { rt, id } => {
                if *rt == target {
                    MAddr::Native { rt: *rt, id: *id }
                } else {
                    derive(target, *rt, *id)
                }
            }
            MAddr::Derived {
                rt: _,
                basis_rt,
                basis_id,
            } => {
                if *basis_rt == target {
                    MAddr::Native {
                        rt: *basis_rt,
                        id: *basis_id,
                    }
                } else {
                    derive(target, *basis_rt, *basis_id)
                }
            }
        }
    }
}

// ===========================================================================
// Theorems.
// ===========================================================================

/// **NAC-ALIAS-G2 — read/write agreement** (H-0056, generic): the address
/// `ensure_alias` materializes is byte-identical to the pure
/// `compute_alias` derivation — no ghost addresses, for any runtime pair.
#[check(terminates)]
#[requires(inv_reg(*reg))]
#[requires(!recorded(*reg, target@, basis_rt@, basis_id@)
           || recorded_alias(*reg, target@, basis_rt@, basis_id@))]
#[ensures(match result {
    Ok(a) => a == MAddr::Derived { rt: target, basis_rt, basis_id },
    Err(_) => false,
})]
pub fn theorem_compute_equals_ensure(
    reg: &mut AliasRegistry,
    target: usize,
    basis_rt: usize,
    basis_id: u64,
) -> Result<MAddr, ()> {
    reg.ensure_alias(target, basis_rt, basis_id)
}

/// **NAC-ALIAS-G3 — idempotence**: a second `ensure_alias` returns the
/// same address and leaves the registry bit-for-bit unchanged
/// (prod branch 1, `tezosx-tezos-runtime/src/lib.rs:1011-1016`).
#[check(terminates)]
#[requires(inv_reg(*reg))]
#[requires(!recorded(*reg, target@, basis_rt@, basis_id@))]
#[ensures(inv_reg(^reg))]
#[ensures(match (result.0, result.1) {
    (Ok(a), Ok(b)) => a == b,
    _ => false,
})]
pub fn theorem_ensure_idempotent(
    reg: &mut AliasRegistry,
    target: usize,
    basis_rt: usize,
    basis_id: u64,
) -> (Result<MAddr, ()>, Result<MAddr, ()>) {
    let first = reg.ensure_alias(target, basis_rt, basis_id);
    let snap = snapshot!(reg.records@);
    let second = reg.ensure_alias(target, basis_rt, basis_id);
    proof_assert!(reg.records@ == *snap);
    (first, second)
}

/// **NAC-ALIAS-G6a — round-trip**: translating an ensured alias back to
/// its basis runtime returns exactly the recorded native — the
/// `RoutingDecision::RoundTrip` arm, with no re-derivation drift.
#[check(terminates)]
#[requires(inv_reg(*reg))]
#[requires(!recorded(*reg, target@, basis_rt@, basis_id@)
           || recorded_alias(*reg, target@, basis_rt@, basis_id@))]
#[requires(target@ != basis_rt@)]
#[ensures(result == MAddr::Native { rt: basis_rt, id: basis_id })]
pub fn theorem_roundtrip(
    reg: &mut AliasRegistry,
    target: usize,
    basis_rt: usize,
    basis_id: u64,
) -> MAddr {
    let alias = match reg.ensure_alias(target, basis_rt, basis_id) {
        Ok(a) => a,
        Err(_) => unreachable_addr(basis_rt, basis_id),
    };
    reg.translate(&alias, basis_rt)
}

/// Dead-branch placeholder (the capture guard cannot fire under the
/// theorem preconditions; proven unreachable by the `Err(_) => false`
/// style obligations at call sites).
#[check(terminates)]
#[ensures(result == MAddr::Native { rt, id })]
pub fn unreachable_addr(rt: usize, id: u64) -> MAddr {
    MAddr::Native { rt, id }
}

/// **NAC-ALIAS-G6b — transitive collapse (the N ≥ 3 theorem)**: routing an
/// ensured alias toward ANY third runtime re-derives from the recorded
/// native basis, so the chained translation equals the direct one:
/// `translate(translate(n, r2), r3) == translate(n, r3)`. This is the
/// `RoutingDecision::Transitive` arm prod documents as "unreachable in
/// two runtime mode" — proven correct for when a third runtime lands.
#[check(terminates)]
#[requires(inv_reg(*reg))]
#[requires(!recorded(*reg, r2@, basis_rt@, basis_id@)
           || recorded_alias(*reg, r2@, basis_rt@, basis_id@))]
#[requires(r2@ != basis_rt@ && r3@ != basis_rt@ && r3@ != r2@)]
#[ensures(match result {
    (chained, direct) => chained == direct
        && chained == MAddr::Derived { rt: r3, basis_rt, basis_id },
})]
pub fn theorem_transitive_collapse(
    reg: &mut AliasRegistry,
    basis_rt: usize,
    basis_id: u64,
    r2: usize,
    r3: usize,
) -> (MAddr, MAddr) {
    let native = MAddr::Native {
        rt: basis_rt,
        id: basis_id,
    };
    // Chained: hop through r2 (ensuring, as prod does before resolving).
    let alias_r2 = match reg.ensure_alias(r2, basis_rt, basis_id) {
        Ok(a) => a,
        Err(_) => unreachable_addr(basis_rt, basis_id),
    };
    let chained = reg.translate(&alias_r2, r3);
    // Direct: one hop from the native.
    let direct = reg.translate(&native, r3);
    (chained, direct)
}

/// A chain of hop targets (Box cons-list, as in the J-COMPOSE trace).
pub enum Hops {
    Done,
    Hop(usize, Box<Hops>),
}

/// **NAC-ALIAS-G6c — chain canonicalization at any length**: walk a chain
/// of translations through ANY sequence of runtimes, ensuring at every
/// hop (the prod discipline); the running address never strays more than
/// **one derivation** from the original native — it is, at every step,
/// either the native itself or its direct alias somewhere.
#[check(terminates)]
#[variant(fuel@)]
#[requires(inv_reg(*reg) && healthy(*reg))]
#[requires(match current {
    MAddr::Native { rt, id } => rt@ == basis_rt@ && id@ == basis_id@,
    MAddr::Derived { rt, basis_rt: b_rt, basis_id: b_id }
        => b_rt@ == basis_rt@ && b_id@ == basis_id@
           && recorded_alias(*reg, rt@, b_rt@, b_id@),
})]
#[ensures(inv_reg(^reg) && healthy(^reg))]
#[ensures(match result {
    Ok(a) => match a {
        MAddr::Native { rt, id } => rt@ == basis_rt@ && id@ == basis_id@,
        MAddr::Derived { rt, basis_rt: b_rt, basis_id: b_id }
            => b_rt@ == basis_rt@ && b_id@ == basis_id@,
    },
    Err(_) => false,
})]
pub fn theorem_chain_canonical(
    fuel: u64,
    reg: &mut AliasRegistry,
    current: MAddr,
    hops: &Hops,
    basis_rt: usize,
    basis_id: u64,
) -> Result<MAddr, ()> {
    if fuel == 0 {
        return Ok(current);
    }
    match hops {
        Hops::Done => Ok(current),
        Hops::Hop(t, rest) => {
            let next = reg.translate(&current, *t);
            // Prod discipline: materialize before the next resolution.
            let next = match next {
                MAddr::Native { rt, id } => MAddr::Native { rt, id },
                MAddr::Derived {
                    rt,
                    basis_rt: b_rt,
                    basis_id: b_id,
                } => match reg.ensure_alias(rt, b_rt, b_id) {
                    Ok(a) => a,
                    Err(_) => return Err(()),
                },
            };
            theorem_chain_canonical(fuel - 1, reg, next, rest, basis_rt, basis_id)
        }
    }
}

/// **NAC-ALIAS-G4 — injectivity** (structural A2): two derived aliases in
/// the same runtime coincide only if their native bases do — no two
/// accounts ever share an alias, across ALL source runtimes (the model's
/// pairing also encodes the repr-disjointness requirement: address
/// strings of different runtimes cannot collide as derivation inputs).
#[logic]
#[ensures(forall<t: usize, r1: usize, i1: u64, r2: usize, i2: u64>
          MAddr::Derived { rt: t, basis_rt: r1, basis_id: i1 }
              == MAddr::Derived { rt: t, basis_rt: r2, basis_id: i2 }
          ==> r1 == r2 && i1 == i2)]
pub fn lemma_alias_injective() {}

/// **NAC-IDENT round-trip (pending item (b), proving-session target 1)**:
/// a native caller in `rt` that crosses to `r2` and whose alias calls back
/// home speaks as the **recorded native exactly** — never the double
/// derivation `d_rt(repr(d_r2(repr(a))))`. Composition of the NAC-IDENT-1
/// sender injection (hop 1: the callee in `r2` sees the caller's ensured
/// alias, never the raw caller) with G6a's `RoundTrip` arm (hop 2), under
/// the I-11 ensure-before-resolve discipline.
#[check(terminates)]
#[requires(inv_reg(*reg))]
#[requires(!recorded(*reg, r2@, rt@, id@)
           || recorded_alias(*reg, r2@, rt@, id@))]
#[requires(rt@ != r2@)]
#[ensures(result == MAddr::Native { rt, id })]
pub fn theorem_ident_roundtrip(
    reg: &mut AliasRegistry,
    rt: usize, // the caller's native runtime
    id: u64,   // the caller's native id
    r2: usize, // the runtime crossed into
) -> MAddr {
    // Hop 1 — sender injection into r2: the ensured alias, never the raw
    // caller (NAC-IDENT-1).
    let sender_in_r2 = match reg.ensure_alias(r2, rt, id) {
        Ok(a) => a,
        Err(_) => unreachable_addr(rt, id),
    };
    proof_assert!(sender_in_r2 == MAddr::Derived { rt: r2, basis_rt: rt, basis_id: id });
    // Hop 2 — the alias calls back home: resolve_routing's RoundTrip arm
    // returns the recorded native, with no re-derivation.
    reg.translate(&sender_in_r2, rt)
}
