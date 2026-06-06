//! **De-risk: type soundness** (progress + preservation) — the property that the
//! typechecker's static discipline soundly predicts the interpreter's runtime
//! behaviour: *a well-typed program never gets stuck and produces a stack of the
//! statically-computed type.*
//!
//! `typecheck(instr, T)` = the static stack-type transformer (`Some(T')` or `None`).
//! `has_type(v, t)` = a runtime value conforms to a Michelson type.
//! Theorem (`lemma_sound`):
//!
//!     typecheck(instr, T) == Some(T')  &&  all_typed(ms, T)
//!        ⟹  wf(instr, ms)                       (PROGRESS — no stuck/type-error)
//!        &&  all_typed(step(instr, ms), T')      (PRESERVATION — output well-typed)
//!
//! Combined with the proven `interpret_one ≡ step` (under `wf`), this gives full
//! progress+preservation for the real interpreter: *typechecker-accepted ⟹ runs to
//! a value of the right type, no internal type-mismatch error.*
//!
//! The crux is `CAR`/`CDR`: the static type guarantees the top is a *pair*, so the
//! runtime value is `MPair` (`is_mpair`) — the interpreter cannot get stuck.

use creusot_std::prelude::*;

pub enum MVal {
    MInt(Int),
    MBool(bool),
    MUnit,
    MPair(Box<MVal>, Box<MVal>),
}

pub enum Ty {
    TInt,
    TBool,
    TUnit,
    TPair(Box<Ty>, Box<Ty>),
}

/// A runtime value conforms to a Michelson type.
#[logic]
pub fn has_type(m: MVal, t: Ty) -> bool {
    pearlite! {
        match t {
            Ty::TInt => match m { MVal::MInt(_) => true, _ => false },
            Ty::TBool => match m { MVal::MBool(_) => true, _ => false },
            Ty::TUnit => match m { MVal::MUnit => true, _ => false },
            Ty::TPair(a, b) => match m {
                MVal::MPair(l, r) => has_type(*l, *a) && has_type(*r, *b),
                _ => false,
            },
        }
    }
}

/// A stack conforms to a stack-type (same length, pointwise).
#[logic]
pub fn all_typed(ms: Seq<MVal>, ts: Seq<Ty>) -> bool {
    pearlite! {
        ms.len() == ts.len()
        && forall<i: Int> 0 <= i && i < ms.len() ==> has_type(ms[i], ts[i])
    }
}

// --- typed-stack helper lemmas (break the `forall` into reusable pieces) ------

#[logic]
#[requires(all_typed(ms, ts) && 0 <= i && i < ms.len())]
#[ensures(has_type(ms[i], ts[i]))]
pub fn lemma_get_typed(ms: Seq<MVal>, ts: Seq<Ty>, i: Int) {}

#[logic]
#[requires(all_typed(ms, ts) && 0 <= a && a <= b && b <= ms.len())]
#[ensures(all_typed(ms.subsequence(a, b), ts.subsequence(a, b)))]
pub fn lemma_subseq_typed(ms: Seq<MVal>, ts: Seq<Ty>, a: Int, b: Int) {
    pearlite! {
        let msb = ms.subsequence(a, b);
        let tsb = ts.subsequence(a, b);
        proof_assert!(forall<i: Int> 0 <= i && i < (b - a) ==> msb[i] == ms[a + i] && tsb[i] == ts[a + i]);
    }
}

#[logic]
#[requires(all_typed(ms, ts) && has_type(v, t))]
#[ensures(all_typed(ms.push_back(v), ts.push_back(t)))]
pub fn lemma_push_typed(ms: Seq<MVal>, ts: Seq<Ty>, v: MVal, t: Ty) {
    pearlite! {
        let mp = ms.push_back(v);
        let tp = ts.push_back(t);
        proof_assert!(forall<i: Int> 0 <= i && i < ms.len() ==> mp[i] == ms[i] && tp[i] == ts[i]);
        proof_assert!(mp[ms.len()] == v);
        proof_assert!(tp[ms.len()] == t);
    }
}

// === instructions, runtime semantics, runtime well-formedness ================

pub enum Instruction { Drop, Dup, Swap, Car, Cdr, Pair, Add, Eq }

#[logic]
pub fn is_mpair(m: MVal) -> bool { pearlite! { match m { MVal::MPair(_, _) => true, _ => false } } }
#[logic]
pub fn is_mint(m: MVal) -> bool { pearlite! { match m { MVal::MInt(_) => true, _ => false } } }
#[logic]
pub fn is_tint(t: Ty) -> bool { pearlite! { match t { Ty::TInt => true, _ => false } } }
#[logic]
pub fn as_int(m: MVal) -> Int { pearlite! { match m { MVal::MInt(n) => n, _ => 0 } } }
#[logic]
pub fn mcar(m: MVal) -> MVal { pearlite! { match m { MVal::MPair(l, _) => *l, _ => MVal::MUnit } } }
#[logic]
pub fn mcdr(m: MVal) -> MVal { pearlite! { match m { MVal::MPair(_, r) => *r, _ => MVal::MUnit } } }

#[logic]
pub fn step(i: Instruction, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            Instruction::Drop => ms.subsequence(0, ms.len() - 1),
            Instruction::Dup => ms.push_back(ms[ms.len() - 1]),
            Instruction::Swap => ms.subsequence(0, ms.len() - 2)
                .push_back(ms[ms.len() - 1]).push_back(ms[ms.len() - 2]),
            Instruction::Car => ms.subsequence(0, ms.len() - 1).push_back(mcar(ms[ms.len() - 1])),
            Instruction::Cdr => ms.subsequence(0, ms.len() - 1).push_back(mcdr(ms[ms.len() - 1])),
            Instruction::Pair => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MPair(Box::new(ms[ms.len() - 1]), Box::new(ms[ms.len() - 2]))),
            Instruction::Add => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) + as_int(ms[ms.len() - 2]))),
            Instruction::Eq => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) == 0)),
        }
    }
}

#[logic]
pub fn wf(i: Instruction, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instruction::Drop | Instruction::Dup => ms.len() >= 1,
            Instruction::Swap | Instruction::Pair => ms.len() >= 2,
            Instruction::Car | Instruction::Cdr => ms.len() >= 1 && is_mpair(ms[ms.len() - 1]),
            Instruction::Add => ms.len() >= 2 && is_mint(ms[ms.len() - 1]) && is_mint(ms[ms.len() - 2]),
            Instruction::Eq => ms.len() >= 1 && is_mint(ms[ms.len() - 1]),
        }
    }
}

// === the static typechecker (stack-type transformer) =========================

#[logic]
pub fn typecheck(i: Instruction, ts: Seq<Ty>) -> Option<Seq<Ty>> {
    pearlite! {
        match i {
            Instruction::Drop => if ts.len() >= 1 { Some(ts.subsequence(0, ts.len() - 1)) } else { None },
            Instruction::Dup => if ts.len() >= 1 { Some(ts.push_back(ts[ts.len() - 1])) } else { None },
            Instruction::Swap => if ts.len() >= 2 {
                Some(ts.subsequence(0, ts.len() - 2).push_back(ts[ts.len() - 1]).push_back(ts[ts.len() - 2]))
            } else { None },
            Instruction::Car => if ts.len() >= 1 {
                match ts[ts.len() - 1] {
                    Ty::TPair(a, _) => Some(ts.subsequence(0, ts.len() - 1).push_back(*a)),
                    _ => None,
                }
            } else { None },
            Instruction::Cdr => if ts.len() >= 1 {
                match ts[ts.len() - 1] {
                    Ty::TPair(_, b) => Some(ts.subsequence(0, ts.len() - 1).push_back(*b)),
                    _ => None,
                }
            } else { None },
            Instruction::Pair => if ts.len() >= 2 {
                Some(ts.subsequence(0, ts.len() - 2)
                    .push_back(Ty::TPair(Box::new(ts[ts.len() - 1]), Box::new(ts[ts.len() - 2]))))
            } else { None },
            Instruction::Add => if ts.len() >= 2 && is_tint(ts[ts.len() - 1]) && is_tint(ts[ts.len() - 2]) {
                Some(ts.subsequence(0, ts.len() - 2).push_back(Ty::TInt))
            } else { None },
            Instruction::Eq => if ts.len() >= 1 && is_tint(ts[ts.len() - 1]) {
                Some(ts.subsequence(0, ts.len() - 1).push_back(Ty::TBool))
            } else { None },
        }
    }
}

// === THE TYPE-SOUNDNESS THEOREM (progress + preservation) ====================

/// `typecheck = Some(t_out)` and a `t_in`-typed stack ⟹ the instruction is runtime
/// well-formed (PROGRESS) and its result is `t_out`-typed (PRESERVATION).
#[logic]
#[requires(all_typed(ms, t_in))]
#[requires(typecheck(*i, t_in) == Some(t_out))]
#[ensures(wf(*i, ms))]
#[ensures(all_typed(step(*i, ms), t_out))]
pub fn lemma_sound(i: &Instruction, ms: Seq<MVal>, t_in: Seq<Ty>, t_out: Seq<Ty>) {
    pearlite! {
        match i {
            Instruction::Drop => {
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 1); true);
            }
            Instruction::Dup => {
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1);
                    lemma_push_typed(ms, t_in, ms[ms.len() - 1], t_in[ms.len() - 1]); true);
            }
            Instruction::Swap => {
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1); true);
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 2); true);
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 2); true);
                proof_assert!(lemma_push_typed(ms.subsequence(0, ms.len() - 2),
                    t_in.subsequence(0, ms.len() - 2), ms[ms.len() - 1], t_in[ms.len() - 1]); true);
                proof_assert!(lemma_push_typed(
                    ms.subsequence(0, ms.len() - 2).push_back(ms[ms.len() - 1]),
                    t_in.subsequence(0, ms.len() - 2).push_back(t_in[ms.len() - 1]),
                    ms[ms.len() - 2], t_in[ms.len() - 2]); true);
            }
            Instruction::Car => {
                // PROGRESS: has_type(top, TPair(a,_)) forces top == MPair, so is_mpair.
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1); true);
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 1); true);
                proof_assert!(lemma_push_typed(ms.subsequence(0, ms.len() - 1),
                    t_in.subsequence(0, ms.len() - 1), mcar(ms[ms.len() - 1]), tcar(t_in[ms.len() - 1])); true);
            }
            Instruction::Cdr => {
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1); true);
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 1); true);
                proof_assert!(lemma_push_typed(ms.subsequence(0, ms.len() - 1),
                    t_in.subsequence(0, ms.len() - 1), mcdr(ms[ms.len() - 1]), tcdr(t_in[ms.len() - 1])); true);
            }
            Instruction::Pair => {
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1); true);
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 2); true);
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 2); true);
                proof_assert!(lemma_push_typed(ms.subsequence(0, ms.len() - 2),
                    t_in.subsequence(0, ms.len() - 2),
                    MVal::MPair(Box::new(ms[ms.len() - 1]), Box::new(ms[ms.len() - 2])),
                    Ty::TPair(Box::new(t_in[ms.len() - 1]), Box::new(t_in[ms.len() - 2]))); true);
            }
            Instruction::Add => {
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1); true);
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 2); true);
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 2); true);
                proof_assert!(lemma_push_typed(ms.subsequence(0, ms.len() - 2),
                    t_in.subsequence(0, ms.len() - 2),
                    MVal::MInt(as_int(ms[ms.len() - 1]) + as_int(ms[ms.len() - 2])), Ty::TInt); true);
            }
            Instruction::Eq => {
                proof_assert!(lemma_get_typed(ms, t_in, ms.len() - 1); true);
                proof_assert!(lemma_subseq_typed(ms, t_in, 0, ms.len() - 1); true);
                proof_assert!(lemma_push_typed(ms.subsequence(0, ms.len() - 1),
                    t_in.subsequence(0, ms.len() - 1),
                    MVal::MBool(as_int(ms[ms.len() - 1]) == 0), Ty::TBool); true);
            }
        }
    }
}

/// car/cdr of a pair *type* (for the Car/Cdr proof).
#[logic]
fn tcar(t: Ty) -> Ty { pearlite! { match t { Ty::TPair(a, _) => *a, _ => Ty::TUnit } } }
#[logic]
fn tcdr(t: Ty) -> Ty { pearlite! { match t { Ty::TPair(_, b) => *b, _ => Ty::TUnit } } }
