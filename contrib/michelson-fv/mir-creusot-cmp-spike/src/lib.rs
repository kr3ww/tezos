//! Creusot spike — **comparison, boolean and unary-arithmetic instructions**.
//!
//! Breadth batch, all landing in the already-proven recipes (bignum `#[trusted]`
//! boundary + `Box`-recursive value model). Proven `exec_one ≡ step`:
//!
//! - `COMPARE` : `a : b : S -> cmp(a,b) : S`  (`-1`/`0`/`1`)
//! - `EQ` / `LT` / `GT` : `n : S -> (n ⋈ 0) : S`  (bool)
//! - `AND` / `OR` / `NOT` : boolean logic
//! - `NEG` / `ABS` : unary arithmetic
//!
//! Booleans are concrete (`bool`), so `AND`/`OR`/`NOT` are SMT-trivial. The
//! numeric ops go through the same `#[trusted]` `Mint` axioms as `ADD`/`SUB`/`MUL`.

use creusot_std::prelude::*;

pub struct Mint(i128);

#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
}

/// Michelson `cmp`: `-1` / `0` / `1`.
#[logic]
pub fn cmp_int(x: Int, y: Int) -> Int {
    pearlite! { if x < y { -1 } else if x > y { 1 } else { 0 } }
}

impl Mint {
    #[trusted]
    #[ensures(val(result) == cmp_int(val(*self), val(*other)))]
    pub fn compare(&self, other: &Mint) -> Mint {
        Mint(if self.0 < other.0 { -1 } else if self.0 > other.0 { 1 } else { 0 })
    }

    #[trusted]
    #[ensures(result == (val(*self) == 0))]
    pub fn eqz(&self) -> bool {
        self.0 == 0
    }

    #[trusted]
    #[ensures(result == (val(*self) < 0))]
    pub fn ltz(&self) -> bool {
        self.0 < 0
    }

    #[trusted]
    #[ensures(result == (val(*self) > 0))]
    pub fn gtz(&self) -> bool {
        self.0 > 0
    }

    #[trusted]
    #[ensures(val(result) == -val(*self))]
    pub fn neg(&self) -> Mint {
        Mint(-self.0)
    }

    #[trusted]
    #[ensures(val(result) == if val(*self) >= 0 { val(*self) } else { -val(*self) })]
    pub fn abs(&self) -> Mint {
        Mint(if self.0 >= 0 { self.0 } else { -self.0 })
    }
}

pub enum TypedValue {
    Int(Mint),
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
}

pub enum MVal {
    MInt(Int),
    MBool(bool),
    MUnit,
    MPair(Box<MVal>, Box<MVal>),
}

#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(m) => MVal::MInt(val(m)),
            TypedValue::Bool(b) => MVal::MBool(b),
            TypedValue::Unit => MVal::MUnit,
            TypedValue::Pair(l, r) => MVal::MPair(Box::new(model(*l)), Box::new(model(*r))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

pub enum Instr {
    Compare,
    Eq,
    Lt,
    Gt,
    And,
    Or,
    Not,
    Neg,
    Abs,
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

// --- model accessors -------------------------------------------------------

#[logic]
pub fn is_int(m: MVal) -> bool {
    pearlite! { match m { MVal::MInt(_) => true, _ => false } }
}
#[logic]
pub fn is_bool(m: MVal) -> bool {
    pearlite! { match m { MVal::MBool(_) => true, _ => false } }
}
#[logic]
pub fn as_int(m: MVal) -> Int {
    pearlite! { match m { MVal::MInt(n) => n, _ => 0 } }
}
#[logic]
pub fn as_bool(m: MVal) -> bool {
    pearlite! { match m { MVal::MBool(b) => b, _ => false } }
}

// --- reference semantics ---------------------------------------------------

#[logic]
pub fn top1(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 1] }
}
#[logic]
pub fn top2(ms: Seq<MVal>) -> MVal {
    pearlite! { ms[ms.len() - 2] }
}
/// drop top, push `r`
#[logic]
pub fn rep1(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 1).push_back(r) }
}
/// drop top two, push `r`
#[logic]
pub fn rep2(ms: Seq<MVal>, r: MVal) -> Seq<MVal> {
    pearlite! { ms.subsequence(0, ms.len() - 2).push_back(r) }
}

#[logic]
pub fn step(i: Instr, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            Instr::Compare => rep2(ms, MVal::MInt(cmp_int(as_int(top1(ms)), as_int(top2(ms))))),
            Instr::Eq => rep1(ms, MVal::MBool(as_int(top1(ms)) == 0)),
            Instr::Lt => rep1(ms, MVal::MBool(as_int(top1(ms)) < 0)),
            Instr::Gt => rep1(ms, MVal::MBool(as_int(top1(ms)) > 0)),
            Instr::And => rep2(ms, MVal::MBool(as_bool(top1(ms)) && as_bool(top2(ms)))),
            Instr::Or => rep2(ms, MVal::MBool(as_bool(top1(ms)) || as_bool(top2(ms)))),
            Instr::Not => rep1(ms, MVal::MBool(!as_bool(top1(ms)))),
            Instr::Neg => rep1(ms, MVal::MInt(-as_int(top1(ms)))),
            Instr::Abs => rep1(ms, MVal::MInt(if as_int(top1(ms)) >= 0 { as_int(top1(ms)) } else { -as_int(top1(ms)) })),
        }
    }
}

#[logic]
pub fn wf(i: Instr, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instr::Compare => ms.len() >= 2 && is_int(top1(ms)) && is_int(top2(ms)),
            Instr::Eq | Instr::Lt | Instr::Gt | Instr::Neg | Instr::Abs =>
                ms.len() >= 1 && is_int(top1(ms)),
            Instr::And | Instr::Or => ms.len() >= 2 && is_bool(top1(ms)) && is_bool(top2(ms)),
            Instr::Not => ms.len() >= 1 && is_bool(top1(ms)),
        }
    }
}

/// **Per-instruction correctness** for the comparison / boolean / unary batch.
#[requires(wf(*instr, model_stack(self_@)))]
#[ensures(model_stack((^self_)@) == step(*instr, model_stack(self_@)))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Compare => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Int(x), TypedValue::Int(y)) => self_.push(TypedValue::Int(x.compare(y))),
                _ => {}
            }
        }
        Instr::Eq => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Bool(x.eqz())),
                _ => {}
            }
        }
        Instr::Lt => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Bool(x.ltz())),
                _ => {}
            }
        }
        Instr::Gt => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Bool(x.gtz())),
                _ => {}
            }
        }
        Instr::And => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Bool(x), TypedValue::Bool(y)) => self_.push(TypedValue::Bool(*x && *y)),
                _ => {}
            }
        }
        Instr::Or => {
            let a = self_.pop();
            let b = self_.pop();
            match (&a, &b) {
                (TypedValue::Bool(x), TypedValue::Bool(y)) => self_.push(TypedValue::Bool(*x || *y)),
                _ => {}
            }
        }
        Instr::Not => {
            let a = self_.pop();
            match &a {
                TypedValue::Bool(x) => self_.push(TypedValue::Bool(!*x)),
                _ => {}
            }
        }
        Instr::Neg => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Int(x.neg())),
                _ => {}
            }
        }
        Instr::Abs => {
            let a = self_.pop();
            match &a {
                TypedValue::Int(x) => self_.push(TypedValue::Int(x.abs())),
                _ => {}
            }
        }
    }
    proof_assert!(model_stack(self_@).ext_eq(step(*instr, model_stack(*old))));
}
