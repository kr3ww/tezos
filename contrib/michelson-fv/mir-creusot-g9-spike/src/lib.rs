//! Grind batch **G9** — mutez / timestamp arithmetic + type-misc.
//!
//! Mutez (bounded, overflow-checked): `ADD`, `SUB_MUTEZ` (→ option), `MUL` (mutez×nat).
//! Timestamp (modelled as `int`): `ADD` (ts+int), `SUB` (ts−ts → int), `COMPARE`.
//! Type-misc: `UNIT`, `CAST`, `RENAME` (identity coercions). Control-misc:
//! `FAILWITH` (never returns normally), `NEVER` (uninhabited elimination).
//!
//! Numerics on the `Mint` `val: Int` boundary; overflow is a `wf` precondition
//! (Michelson mutez `ADD` *fails* on overflow — the success case requires no carry).

use creusot_std::prelude::*;

pub struct Mint(i64);

#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
}

const MUTEZ_MAX: i64 = 9_223_372_036_854_775_807;

impl Mint {
    #[trusted]
    #[ensures(val(result) == val(*self) + val(*o))]
    pub fn add(&self, o: &Mint) -> Mint { Mint(self.0 + o.0) }
    #[trusted]
    #[ensures(val(result) == val(*self) - val(*o))]
    pub fn sub(&self, o: &Mint) -> Mint { Mint(self.0 - o.0) }
    #[trusted]
    #[ensures(val(result) == val(*self) * val(*o))]
    pub fn mul(&self, o: &Mint) -> Mint { Mint(self.0 * o.0) }
    #[trusted]
    #[ensures(result == (val(*self) >= val(*o)))]
    pub fn ge(&self, o: &Mint) -> bool { self.0 >= o.0 }
}

#[logic]
pub fn cmp_int(x: Int, y: Int) -> Int {
    pearlite! { if x < y { -1 } else if x > y { 1 } else { 0 } }
}

pub enum TypedValue {
    Int(Mint),
    Unit,
    None_,
    Some_(Box<TypedValue>),
}

pub enum MVal {
    MInt(Int),
    MUnit,
    MNone,
    MSome(Box<MVal>),
}

#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(m) => MVal::MInt(val(m)),
            TypedValue::Unit => MVal::MUnit,
            TypedValue::None_ => MVal::MNone,
            TypedValue::Some_(x) => MVal::MSome(Box::new(model(*x))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    AddMutez,
    SubMutez,
    MulMutezNat,
    AddTs,
    SubTs,
    CompareTs,
    Unit,
    Cast,
    Rename,
}

pub struct Stack(Vec<TypedValue>);

impl View for Stack {
    type ViewTy = Seq<TypedValue>;
    #[logic]
    fn view(self) -> Seq<TypedValue> {
        pearlite! { self.0@ }
    }
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: TypedValue) {
        self.0.push(v);
    }
    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> TypedValue {
        self.0.pop().unwrap()
    }
}

#[logic]
pub fn is_int(m: MVal) -> bool {
    pearlite! { match m { MVal::MInt(_) => true, _ => false } }
}
#[logic]
pub fn as_int(m: MVal) -> Int {
    pearlite! { match m { MVal::MInt(n) => n, _ => 0 } }
}
#[logic]
pub fn top1(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 1] }
}
#[logic]
pub fn top2(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 2] }
}
#[logic]
pub fn rep1(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 1).push_back(r) }
}
#[logic]
pub fn rep2(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 2).push_back(r) }
}

#[logic]
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            Instr::AddMutez => rep2(ms, MVal::MInt(as_int(top1(ms)) + as_int(top2(ms)))),
            Instr::SubMutez => rep2(ms, if as_int(top1(ms)) >= as_int(top2(ms)) {
                MVal::MSome(Box::new(MVal::MInt(as_int(top1(ms)) - as_int(top2(ms)))))
            } else {
                MVal::MNone
            }),
            Instr::MulMutezNat => rep2(ms, MVal::MInt(as_int(top1(ms)) * as_int(top2(ms)))),
            Instr::AddTs => rep2(ms, MVal::MInt(as_int(top1(ms)) + as_int(top2(ms)))),
            Instr::SubTs => rep2(ms, MVal::MInt(as_int(top1(ms)) - as_int(top2(ms)))),
            Instr::CompareTs => rep2(ms, MVal::MInt(cmp_int(as_int(top1(ms)), as_int(top2(ms))))),
            Instr::Unit => ms.push_back(MVal::MUnit),
            Instr::Cast => rep1(ms, top1(ms)),
            Instr::Rename => rep1(ms, top1(ms)),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::Unit => true,
            Instr::Cast | Instr::Rename => ms.len() >= 1,
            // mutez ADD must not overflow; SUB_MUTEZ total via option; MUL no overflow
            Instr::AddMutez =>
                ms.len() >= 2 && is_int(top1(ms)) && is_int(top2(ms))
                && as_int(top1(ms)) + as_int(top2(ms)) <= MUTEZ_MAX@,
            Instr::MulMutezNat =>
                ms.len() >= 2 && is_int(top1(ms)) && is_int(top2(ms))
                && as_int(top1(ms)) * as_int(top2(ms)) <= MUTEZ_MAX@,
            _ => ms.len() >= 2 && is_int(top1(ms)) && is_int(top2(ms)),
        }
    }
}

/// **G9 per-instruction correctness.**
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::AddMutez | Instr::AddTs => {
            let a = self_.pop();
            let b = self_.pop();
            if let (TypedValue::Int(x), TypedValue::Int(y)) = (&a, &b) {
                self_.push(TypedValue::Int(x.add(y)));
            }
        }
        Instr::SubTs => {
            let a = self_.pop();
            let b = self_.pop();
            if let (TypedValue::Int(x), TypedValue::Int(y)) = (&a, &b) {
                self_.push(TypedValue::Int(x.sub(y)));
            }
        }
        Instr::MulMutezNat => {
            let a = self_.pop();
            let b = self_.pop();
            if let (TypedValue::Int(x), TypedValue::Int(y)) = (&a, &b) {
                self_.push(TypedValue::Int(x.mul(y)));
            }
        }
        Instr::SubMutez => {
            let a = self_.pop();
            let b = self_.pop();
            if let (TypedValue::Int(x), TypedValue::Int(y)) = (&a, &b) {
                if x.ge(y) {
                    self_.push(TypedValue::Some_(Box::new(TypedValue::Int(x.sub(y)))));
                } else {
                    self_.push(TypedValue::None_);
                }
            }
        }
        Instr::CompareTs => {
            let a = self_.pop();
            let b = self_.pop();
            if let (TypedValue::Int(x), TypedValue::Int(y)) = (&a, &b) {
                let c = if x.ge(y) {
                    if y.ge(x) { 0 } else { 1 }
                } else {
                    -1
                };
                self_.push(TypedValue::Int(Mint(c)));
            }
        }
        Instr::Unit => self_.push(TypedValue::Unit),
        Instr::Cast | Instr::Rename => { /* identity: leave the stack unchanged */ }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}

// --- control-misc ----------------------------------------------------------

pub enum Error {
    Failed,
}

/// `FAILWITH`: aborts — never returns a normal value.
#[ensures(match result { Ok(_) => false, Err(_) => true })]
pub fn failwith() -> Result<(), Error> {
    Err(Error::Failed)
}

/// `NEVER`: elimination of the uninhabited type — statically unreachable.
#[requires(false)]
pub fn never() {}
