//! **Faithful port** of MIR's arithmetic handlers — real bodies, surgically
//! Creusot-adapted, vs the Octez Michelson spec.
//!
//! Real bodies from `contrib/mir/src/interpreter.rs` (`I::Add`/`Sub`/`Mul`/`Neg`/
//! `Abs`/`Compare`, the `Int`/`Nat` overloads):
//! ```ignore
//! I::Add(IntInt) => { let o1 = pop!(V::Int); let o2 = pop!(V::Int); let sum = o1 + o2; stack.push(V::Int(sum)); }
//! I::Neg(Int)    => { let v = pop!(V::Int); stack.push(V::Int(-v)); }
//! I::Compare     => { let l = pop_rc!(); let r = pop_rc!(); let cmp = l.partial_cmp(&r) as i8; stack.push(V::Int(cmp.into())); }
//! ```
//! SURGERY: gas → `#[trusted]`; `Rc`→`Box`; `BigInt`/`BigUint` → `#[trusted]` `Mint`
//! whose `+`/`-`/`*`/`-`(neg)/`abs`/`partial_cmp` are assumed to implement `Int`
//! arithmetic (the bignum boundary, the bls recipe on the numeric leaf).
//!
//! Arithmetic *constructs* an `Int`, so this slice carries the `MVal` value model
//! (`Int(Mint) → MInt(val)`). Reference `step` anchored to the Octez spec:
//! `ADD / x:y:S => (x+y):S`, `NEG / x:S => (-x):S`, `COMPARE / x:y:S => cmp:S`.
//!
//! SCOPE NOTE (drift audit D2): faithfulness here is **value-level**. Production
//! `I::Abs` pushes `V::Nat(|x|)` (a `nat`-typed result); this model has no `Nat`
//! constructor, so `ABS` pushes an `Int` with value `|x|` — the magnitude is exact
//! but the production *type tag* (`nat`) is not represented. Likewise only the
//! `Int`/`Nat` overloads are modelled; `Mutez` overflow (`checked_add`) and
//! `Nat`-`Nat` `SUB`→`Int` widening are out of scope (highest-risk arms if claimed).

use creusot_std::prelude::*;

/// SURGERY: real `BigInt`/`BigUint` → `#[trusted]` bignum, `val: Int`.
pub struct Mint(i128);

#[trusted]
#[logic]
pub fn val(m: Mint) -> Int {
    pearlite! { m.0@ }
}

#[logic]
pub fn cmp_int(x: Int, y: Int) -> Int {
    pearlite! { if x < y { -1 } else if x > y { 1 } else { 0 } }
}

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
    #[ensures(val(result) == -val(*self))]
    pub fn neg(&self) -> Mint { Mint(-self.0) }
    #[trusted]
    #[ensures(val(result) == if val(*self) >= 0 { val(*self) } else { -val(*self) })]
    pub fn abs(&self) -> Mint { Mint(if self.0 >= 0 { self.0 } else { -self.0 }) }
    /// real `l.partial_cmp(&r) as i8` ∈ {-1,0,1}
    #[trusted]
    #[ensures(val(result) == cmp_int(val(*self), val(*o)))]
    pub fn compare(&self, o: &Mint) -> Mint {
        Mint(if self.0 < o.0 { -1 } else if self.0 > o.0 { 1 } else { 0 })
    }
}

/// Real `TypedValue` (subset), SURGERY: `Rc<Self>` → `Box<Self>`.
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

/// Real `Instruction` (subset).
pub enum Instruction {
    Add,
    Sub,
    Mul,
    Neg,
    Abs,
    Compare,
}

pub enum Error {
    StackOob,
    TypeMismatch,
    OutOfGas,
}

pub struct Ctx;
impl Ctx {
    #[trusted]
    #[ensures(match result { Ok(_) => true, Err(_) => false })]
    fn gas(&mut self, _cost: u64) -> Result<(), Error> {
        Ok(())
    }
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
    #[ensures((^self)@ == self@.push_back(elt))]
    fn push(&mut self, elt: TypedValue) {
        self.0.push(elt)
    }
    #[ensures(match result {
        Some(t) => self@.len() > 0 && t == self@[self@.len() - 1]
            && (^self)@ == self@.subsequence(0, self@.len() - 1),
        None => self@.len() == 0 && (^self)@ == self@,
    })]
    fn pop(&mut self) -> Option<TypedValue> {
        self.0.pop()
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

/// Reference semantics — Octez Michelson spec (octez.tezos.com/docs/active/michelson.html).
#[logic]
pub fn step(i: Instruction, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            // ADD / x : y : S  =>  (x + y) : S
            Instruction::Add => rep2(ms, MVal::MInt(as_int(top1(ms)) + as_int(top2(ms)))),
            // SUB / x : y : S  =>  (x - y) : S
            Instruction::Sub => rep2(ms, MVal::MInt(as_int(top1(ms)) - as_int(top2(ms)))),
            // MUL / x : y : S  =>  (x * y) : S
            Instruction::Mul => rep2(ms, MVal::MInt(as_int(top1(ms)) * as_int(top2(ms)))),
            // NEG / x : S  =>  (- x) : S
            Instruction::Neg => rep1(ms, MVal::MInt(-as_int(top1(ms)))),
            // ABS / x : S  =>  |x| : S
            Instruction::Abs => rep1(ms, MVal::MInt(
                if as_int(top1(ms)) >= 0 { as_int(top1(ms)) } else { -as_int(top1(ms)) })),
            // COMPARE / x : y : S  =>  cmp(x, y) : S
            Instruction::Compare => rep2(ms, MVal::MInt(cmp_int(as_int(top1(ms)), as_int(top2(ms))))),
        }
    }
}

#[logic]
pub fn wf(i: Instruction, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instruction::Neg | Instruction::Abs => ms.len() >= 1 && is_int(top1(ms)),
            _ => ms.len() >= 2 && is_int(top1(ms)) && is_int(top2(ms)),
        }
    }
}

/// Faithful interpreter: real handler bodies, proven `interpret_one ≡ step`.
#[requires(wf(*i, model_stack(stack@)))]
#[ensures(match result {
    Ok(()) => model_stack((^stack)@) == step(*i, model_stack(stack@)),
    Err(_) => false,
})]
pub fn interpret_one(i: &Instruction, ctx: &mut Ctx, stack: &mut Stack) -> Result<(), Error> {
    let old = snapshot!(stack@);
    match i {
        Instruction::Add => {
            // real: let o1 = pop!(V::Int); let o2 = pop!(V::Int); let sum = o1 + o2; stack.push(V::Int(sum));
            let o1 = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            let o2 = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            ctx.gas(0)?; // SURGERY
            let sum = o1.add(&o2);
            stack.push(TypedValue::Int(sum));
        }
        Instruction::Sub => {
            let o1 = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            let o2 = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            ctx.gas(0)?;
            let diff = o1.sub(&o2);
            stack.push(TypedValue::Int(diff));
        }
        Instruction::Mul => {
            let x1 = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            let x2 = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            ctx.gas(0)?;
            let res = x1.mul(&x2);
            stack.push(TypedValue::Int(res));
        }
        Instruction::Neg => {
            // real: let v = pop!(V::Int); stack.push(V::Int(-v));
            let v = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            ctx.gas(0)?;
            stack.push(TypedValue::Int(v.neg()));
        }
        Instruction::Abs => {
            // real: let i = pop!(V::Int); stack.push(V::Nat(i.into_parts().1));
            let v = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            ctx.gas(0)?;
            stack.push(TypedValue::Int(v.abs()));
        }
        Instruction::Compare => {
            // real: let l = pop_rc!(); let r = pop_rc!(); let cmp = l.partial_cmp(&r) as i8; stack.push(V::Int(cmp.into()));
            let l = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            let r = match stack.pop() { Some(TypedValue::Int(n)) => n, Some(_) => return Err(Error::TypeMismatch), None => return Err(Error::StackOob) };
            ctx.gas(0)?;
            stack.push(TypedValue::Int(l.compare(&r)));
        }
    }
    proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
    Ok(())
}
