//! **Integrated faithful interpreter** — one `interpret_one` over the real
//! `TypedValue`, with **real handler bodies** from `contrib/mir/src/interpreter.rs`,
//! proven `interpret_one ≡ step` against the Octez Michelson semantics, built up
//! **package by package**.
//!
//! Production fidelity, surgically adapted (each change flagged `// SURGERY:`):
//!  - `TypedValue`: real variants, `Rc<Self>` → `Box<Self>` (positivity);
//!  - `BigInt`/`BigUint` → `#[trusted]` `Mint` (`val: Int`);
//!  - `ctx.gas().consume(..)?` → `#[trusted]` gas boundary;
//!  - real `Stack<T>(Vec<T>)` (top = rightmost), methods over unspecced `Vec`
//!    primitives (`truncate`/`swap`) are `#[trusted]` boundaries.
//!
//! Value model `MVal` (bignum leaf → `Int`) unifies value-moving and
//! value-constructing/arithmetic packages. `step` is anchored to the Octez spec.
//!
//! ## Package 1 — stack ops: `DROP`, `DUP`, `SWAP`.

use creusot_std::prelude::*;

// SURGERY: real BigInt/BigUint modelled as a trusted bignum.
pub struct Mint(i128);
#[trusted]
#[logic]
pub fn val(m: Mint) -> Int { pearlite! { m.0@ } }

// SURGERY: real BigInt arithmetic → trusted Mint ops (assumed to implement Int arithmetic).
impl Mint {
    #[trusted]
    #[ensures(val(result) == val(*self) + val(*o))]
    fn add(&self, o: &Mint) -> Mint { Mint(self.0 + o.0) }
    #[trusted]
    #[ensures(val(result) == val(*self) - val(*o))]
    fn sub(&self, o: &Mint) -> Mint { Mint(self.0 - o.0) }
    #[trusted]
    #[ensures(val(result) == val(*self) * val(*o))]
    fn mul(&self, o: &Mint) -> Mint { Mint(self.0 * o.0) }
    #[trusted]
    #[ensures(val(result) == -val(*self))]
    fn neg(&self) -> Mint { Mint(-self.0) }
    #[trusted]
    #[ensures(val(result) == if val(*self) >= 0 { val(*self) } else { -val(*self) })]
    fn abs(&self) -> Mint { Mint(if self.0 >= 0 { self.0 } else { -self.0 }) }
    #[trusted]
    #[ensures(result == (val(*self) == 0))]
    fn is_zero(&self) -> bool { self.0 == 0 }
    #[trusted]
    #[ensures(result == (val(*self) > 0))]
    fn is_positive(&self) -> bool { self.0 > 0 }
    #[trusted]
    #[ensures(result == (val(*self) < 0))]
    fn is_negative(&self) -> bool { self.0 < 0 }
    /// real `l.partial_cmp(&r) as i8` ∈ {-1,0,1}
    #[trusted]
    #[ensures(val(result) == cmp_int(val(*self), val(*o)))]
    fn compare(&self, o: &Mint) -> Mint {
        Mint(if self.0 < o.0 { -1 } else if self.0 > o.0 { 1 } else { 0 })
    }
}

#[logic]
pub fn cmp_int(x: Int, y: Int) -> Int {
    pearlite! { if x < y { -1 } else if x > y { 1 } else { 0 } }
}

// SURGERY: real `TypedValue` subset, `Rc<Self>` → `Box<Self>`.
pub enum TypedValue {
    Int(Mint),
    Nat(Mint),       // SURGERY: real V::Nat(BigUint) — a non-negative, nat-typed bignum
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
    None_,
    Some_(Box<TypedValue>),
    Left(Box<TypedValue>),
    Right(Box<TypedValue>),
    Nil,
    Cons(Box<TypedValue>, Box<TypedValue>),
}

/// Denotational mirror (bignum leaf → `Int`); recursive through `Box`.
pub enum MVal {
    MInt(Int),
    MNat(Int),       // nat-typed model node, distinct from MInt (carries the magnitude)
    MBool(bool),
    MUnit,
    MPair(Box<MVal>, Box<MVal>),
    MNone,
    MSome(Box<MVal>),
    MLeft(Box<MVal>),
    MRight(Box<MVal>),
    MNil,
    MCons(Box<MVal>, Box<MVal>),
}

#[logic]
pub fn model(v: TypedValue) -> MVal {
    pearlite! {
        match v {
            TypedValue::Int(m) => MVal::MInt(val(m)),
            TypedValue::Nat(m) => MVal::MNat(val(m)),
            TypedValue::Bool(b) => MVal::MBool(b),
            TypedValue::Unit => MVal::MUnit,
            TypedValue::Pair(l, r) => MVal::MPair(Box::new(model(*l)), Box::new(model(*r))),
            TypedValue::None_ => MVal::MNone,
            TypedValue::Some_(x) => MVal::MSome(Box::new(model(*x))),
            TypedValue::Left(x) => MVal::MLeft(Box::new(model(*x))),
            TypedValue::Right(x) => MVal::MRight(Box::new(model(*x))),
            TypedValue::Nil => MVal::MNil,
            TypedValue::Cons(h, t) => MVal::MCons(Box::new(model(*h)), Box::new(model(*t))),
        }
    }
}

#[logic]
pub fn model_stack(s: Seq<TypedValue>) -> Seq<MVal> {
    pearlite! { Seq::create(s.len(), |i: Int| model(s[i])) }
}

// --- model_stack bridges (commute with the stack rearrangements) -------------

#[logic]
#[ensures(model_stack(s.push_back(v)) == model_stack(s).push_back(model(v)))]
pub fn lemma_model_push(s: Seq<TypedValue>, v: TypedValue) {
    proof_assert!(model_stack(s.push_back(v)).ext_eq(model_stack(s).push_back(model(v))));
}

#[logic]
#[requires(0 <= a && a <= b && b <= s.len())]
#[ensures(model_stack(s.subsequence(a, b)) == model_stack(s).subsequence(a, b))]
pub fn lemma_model_subseq(s: Seq<TypedValue>, a: Int, b: Int) {
    proof_assert!(model_stack(s.subsequence(a, b)).ext_eq(model_stack(s).subsequence(a, b)));
}

#[logic]
#[requires(0 <= i && i < s.len())]
#[ensures(model_stack(s)[i] == model(s[i]))]
pub fn lemma_model_get(s: Seq<TypedValue>, i: Int) {}

// === real Stack<T>(Vec<T>) (top = rightmost) =================================

pub struct Stack(Vec<TypedValue>);

impl View for Stack {
    type ViewTy = Seq<TypedValue>;
    #[logic]
    fn view(self) -> Seq<TypedValue> { pearlite! { self.0@ } }
}

pub enum Error { StackOob, TypeMismatch, OutOfGas }

// SURGERY: gas as a trusted boundary (sufficient-gas model).
pub struct Ctx;
impl Ctx {
    #[trusted]
    #[ensures(match result { Ok(_) => true, Err(_) => false })]
    fn gas(&mut self, _cost: u64) -> Result<(), Error> { Ok(()) }
}

impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: TypedValue) { self.0.push(v); }

    #[ensures(result@ == self@.len())]
    fn len(&self) -> usize { self.0.len() }

    #[requires(self@.len() > 0)]
    #[ensures(result == self@[self@.len() - 1])]
    #[ensures(self@ == (^self)@.push_back(result))]
    fn pop(&mut self) -> TypedValue { self.0.pop().unwrap() }

    /// `get(index)`, `0` = top (real: `self.0.get(len-1-index)`).
    #[ensures(match result {
        Some(t) => index@ < self@.len() && *t == self@[self@.len() - 1 - index@],
        None => index@ >= self@.len(),
    })]
    fn get(&self, index: usize) -> Option<&TypedValue> {
        if index < self.0.len() { self.0.get(self.0.len() - 1 - index) } else { None }
    }

    /// `drop_top(size)`. SURGERY: wraps unspecced `Vec::truncate` → trusted boundary.
    #[trusted]
    #[ensures(match result {
        Ok(()) => size@ <= self@.len() && (^self)@ == self@.subsequence(0, self@.len() - size@),
        Err(_) => size@ > self@.len() && (^self)@ == self@,
    })]
    fn drop_top(&mut self, size: usize) -> Result<(), Error> {
        match self.0.len().checked_sub(size) {
            Some(n) => { self.0.truncate(n); Ok(()) }
            None => Err(Error::StackOob),
        }
    }

    /// `swap(0, 1)`. SURGERY: wraps unspecced `<[T]>::swap` → trusted boundary.
    #[trusted]
    #[requires(self@.len() >= 2)]
    #[ensures((^self)@ == self@.subsequence(0, self@.len() - 2)
        .push_back(self@[self@.len() - 1]).push_back(self@[self@.len() - 2]))]
    fn swap01(&mut self) {
        let n = self.0.len();
        self.0.swap(n - 1, n - 2);
    }
}

/// Model-preserving deep clone (real `.clone()` shares via `Rc`).
#[trusted]
#[ensures(model(result) == model(*v))]
fn clone_value(v: &TypedValue) -> TypedValue {
    match v {
        TypedValue::Int(Mint(n)) => TypedValue::Int(Mint(*n)),
        TypedValue::Nat(Mint(n)) => TypedValue::Nat(Mint(*n)),
        TypedValue::Bool(b) => TypedValue::Bool(*b),
        TypedValue::Unit => TypedValue::Unit,
        TypedValue::Pair(l, r) => TypedValue::Pair(Box::new(clone_value(l)), Box::new(clone_value(r))),
        TypedValue::None_ => TypedValue::None_,
        TypedValue::Some_(x) => TypedValue::Some_(Box::new(clone_value(x))),
        TypedValue::Left(x) => TypedValue::Left(Box::new(clone_value(x))),
        TypedValue::Right(x) => TypedValue::Right(Box::new(clone_value(x))),
        TypedValue::Nil => TypedValue::Nil,
        TypedValue::Cons(h, t) => TypedValue::Cons(Box::new(clone_value(h)), Box::new(clone_value(t))),
    }
}

// === instruction set (grows package by package) ==============================

pub enum Instruction {
    Drop(Option<u16>),
    Dup(Option<u16>),
    Swap,
    // Package 2 — pairs
    Car,
    Cdr,
    Pair,
    Unpair,
    // Package 3 — option / union / list constructors
    Some_,
    None_,
    Left,
    Right,
    Nil,
    Cons,
    // Package 4 — arithmetic (Int/Nat overloads)
    Add,
    Sub,
    Mul,
    Neg,
    Abs,
    // Package 5 — comparison
    Compare,
    Eq,
    Neq,
    Lt,
    Gt,
    Le,
    Ge,
}

#[logic]
pub fn is_mlist(m: MVal) -> bool {
    pearlite! { match m { MVal::MNil => true, MVal::MCons(_, _) => true, _ => false } }
}
#[logic]
pub fn is_mint(m: MVal) -> bool {
    pearlite! { match m { MVal::MInt(_) => true, _ => false } }
}
#[logic]
pub fn as_int(m: MVal) -> Int {
    pearlite! { match m { MVal::MInt(n) => n, _ => 0 } }
}

#[logic]
pub fn is_mpair(m: MVal) -> bool {
    pearlite! { match m { MVal::MPair(_, _) => true, _ => false } }
}
#[logic]
pub fn mcar(m: MVal) -> MVal {
    pearlite! { match m { MVal::MPair(l, _) => *l, _ => MVal::MUnit } }
}
#[logic]
pub fn mcdr(m: MVal) -> MVal {
    pearlite! { match m { MVal::MPair(_, r) => *r, _ => MVal::MUnit } }
}

/// `DROP`/`DUP` depth (real: `opt_height.unwrap_or(1)`).
#[logic]
pub fn height(h: Option<u16>) -> Int {
    pearlite! { match h { Some(n) => n@, None => 1 } }
}

// === reference semantics — Octez Michelson spec ==============================

#[logic]
pub fn step(i: Instruction, ms: Seq<MVal>) -> Seq<MVal> {
    pearlite! {
        match i {
            // DROP n / drops the top n
            Instruction::Drop(h) => ms.subsequence(0, ms.len() - height(h)),
            // DUP n / copies the n-th from the top
            Instruction::Dup(h) => ms.push_back(ms[ms.len() - height(h)]),
            // SWAP / x : y : S => y : x : S
            Instruction::Swap => ms.subsequence(0, ms.len() - 2)
                .push_back(ms[ms.len() - 1]).push_back(ms[ms.len() - 2]),
            // CAR / (Pair a b) : S => a : S
            Instruction::Car => ms.subsequence(0, ms.len() - 1).push_back(mcar(ms[ms.len() - 1])),
            // CDR / (Pair a b) : S => b : S
            Instruction::Cdr => ms.subsequence(0, ms.len() - 1).push_back(mcdr(ms[ms.len() - 1])),
            // PAIR / a : b : S => (Pair a b) : S
            Instruction::Pair => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MPair(Box::new(ms[ms.len() - 1]), Box::new(ms[ms.len() - 2]))),
            // UNPAIR / (Pair a b) : S => a : b : S
            Instruction::Unpair => ms.subsequence(0, ms.len() - 1)
                .push_back(mcdr(ms[ms.len() - 1])).push_back(mcar(ms[ms.len() - 1])),
            // SOME / x : S => (Some x) : S
            Instruction::Some_ => ms.subsequence(0, ms.len() - 1).push_back(MVal::MSome(Box::new(ms[ms.len() - 1]))),
            // NONE 'a / S => (None) : S
            Instruction::None_ => ms.push_back(MVal::MNone),
            // LEFT 'b / x : S => (Left x) : S
            Instruction::Left => ms.subsequence(0, ms.len() - 1).push_back(MVal::MLeft(Box::new(ms[ms.len() - 1]))),
            // RIGHT 'a / x : S => (Right x) : S
            Instruction::Right => ms.subsequence(0, ms.len() - 1).push_back(MVal::MRight(Box::new(ms[ms.len() - 1]))),
            // NIL 'a / S => {} : S
            Instruction::Nil => ms.push_back(MVal::MNil),
            // CONS / x : {tl} : S => {x ; tl} : S
            Instruction::Cons => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MCons(Box::new(ms[ms.len() - 1]), Box::new(ms[ms.len() - 2]))),
            // ADD / x : y : S => (x + y) : S
            Instruction::Add => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) + as_int(ms[ms.len() - 2]))),
            // SUB / x : y : S => (x - y) : S
            Instruction::Sub => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) - as_int(ms[ms.len() - 2]))),
            // MUL / x : y : S => (x * y) : S
            Instruction::Mul => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MInt(as_int(ms[ms.len() - 1]) * as_int(ms[ms.len() - 2]))),
            // NEG / x : S => (- x) : S
            Instruction::Neg => ms.subsequence(0, ms.len() - 1).push_back(MVal::MInt(-as_int(ms[ms.len() - 1]))),
            // ABS / x : S => |x| : S   (result is NAT-typed, per Octez `ABS : int -> nat`)
            Instruction::Abs => ms.subsequence(0, ms.len() - 1).push_back(MVal::MNat(
                if as_int(ms[ms.len() - 1]) >= 0 { as_int(ms[ms.len() - 1]) } else { -as_int(ms[ms.len() - 1]) })),
            // COMPARE / x : y : S => cmp(x,y) : S
            Instruction::Compare => ms.subsequence(0, ms.len() - 2)
                .push_back(MVal::MInt(cmp_int(as_int(ms[ms.len() - 1]), as_int(ms[ms.len() - 2])))),
            // EQ / x : S => (x == 0) : S   (and NEQ/LT/GT/LE/GE analogously)
            Instruction::Eq => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) == 0)),
            Instruction::Neq => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) != 0)),
            Instruction::Lt => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) < 0)),
            Instruction::Gt => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) > 0)),
            Instruction::Le => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) <= 0)),
            Instruction::Ge => ms.subsequence(0, ms.len() - 1).push_back(MVal::MBool(as_int(ms[ms.len() - 1]) >= 0)),
        }
    }
}

#[logic]
pub fn wf(i: Instruction, ms: Seq<MVal>) -> bool {
    pearlite! {
        match i {
            Instruction::Drop(h) => height(h) <= ms.len(),
            Instruction::Dup(h) => height(h) >= 1 && height(h) <= ms.len(),
            Instruction::Swap => ms.len() >= 2,
            Instruction::Car | Instruction::Cdr | Instruction::Unpair =>
                ms.len() >= 1 && is_mpair(ms[ms.len() - 1]),
            Instruction::Pair => ms.len() >= 2,
            Instruction::None_ | Instruction::Nil => true,
            Instruction::Some_ | Instruction::Left | Instruction::Right => ms.len() >= 1,
            Instruction::Cons => ms.len() >= 2 && is_mlist(ms[ms.len() - 2]),
            Instruction::Add | Instruction::Sub | Instruction::Mul =>
                ms.len() >= 2 && is_mint(ms[ms.len() - 1]) && is_mint(ms[ms.len() - 2]),
            Instruction::Neg | Instruction::Abs => ms.len() >= 1 && is_mint(ms[ms.len() - 1]),
            Instruction::Compare => ms.len() >= 2 && is_mint(ms[ms.len() - 1]) && is_mint(ms[ms.len() - 2]),
            Instruction::Eq | Instruction::Neq | Instruction::Lt
                | Instruction::Gt | Instruction::Le | Instruction::Ge =>
                ms.len() >= 1 && is_mint(ms[ms.len() - 1]),
        }
    }
}

// === the faithful interpreter: real handler bodies, proven `interpret_one ≡ step`

#[requires(wf(*i, model_stack(stack@)))]
#[ensures(match result {
    Ok(()) => model_stack((^stack)@) == step(*i, model_stack(stack@)),
    Err(_) => false,
})]
pub fn interpret_one(i: &Instruction, ctx: &mut Ctx, stack: &mut Stack) -> Result<(), Error> {
    let old = snapshot!(stack@);
    match i {
        Instruction::Drop(opt_height) => {
            ctx.gas(0)?; // SURGERY
            let drop_height: usize = opt_height.unwrap_or(1) as usize;
            stack.drop_top(drop_height)?;
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - height(*opt_height)); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Dup(opt_height) => {
            ctx.gas(0)?; // SURGERY
            let dup_height: usize = opt_height.unwrap_or(1) as usize;
            // real: stack.push(stack.get(dup_height - 1)?.clone());
            let v = match stack.get(dup_height - 1) {
                Some(e) => clone_value(e),
                None => return Err(Error::StackOob),
            };
            stack.push(v);
            proof_assert!(lemma_model_push(*old, model_of_top(*old, height(*opt_height))); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - height(*opt_height)); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Swap => {
            ctx.gas(0)?; // SURGERY
            stack.swap01(); // real: stack.swap(0, 1)?
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2), (*old)[(*old).len() - 1]); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2).push_back((*old)[(*old).len() - 1]), (*old)[(*old).len() - 2]); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Car => {
            ctx.gas(0)?; // SURGERY
            // real: pop!(V::Pair, l, _r); stack.push(l);
            match stack.pop() {
                TypedValue::Pair(l, _r) => stack.push(*l),
                _ => return Err(Error::TypeMismatch),
            }
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), car_of(*old)); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Cdr => {
            ctx.gas(0)?; // SURGERY
            // real: pop!(V::Pair, _l, r); stack.push(r);
            match stack.pop() {
                TypedValue::Pair(_l, r) => stack.push(*r),
                _ => return Err(Error::TypeMismatch),
            }
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), cdr_of(*old)); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Pair => {
            ctx.gas(0)?; // SURGERY
            // real: let l = pop_rc!(); let r = pop_rc!(); stack.push(V::new_pair_rc(l, r));
            let l = stack.pop();
            let r = stack.pop();
            stack.push(TypedValue::Pair(Box::new(l), Box::new(r)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2),
                TypedValue::Pair(Box::new((*old)[(*old).len() - 1]), Box::new((*old)[(*old).len() - 2]))); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Unpair => {
            ctx.gas(0)?; // SURGERY
            // real: pop!(V::Pair, l, r); stack.push(r); stack.push(l);
            match stack.pop() {
                TypedValue::Pair(l, r) => {
                    stack.push(*r);
                    stack.push(*l);
                }
                _ => return Err(Error::TypeMismatch),
            }
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), cdr_of(*old)); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1).push_back(cdr_of(*old)), car_of(*old)); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Some_ => {
            ctx.gas(0)?; // SURGERY
            // real: let v = pop_rc!(); stack.push(V::new_option(Some(v)));
            let v = stack.pop();
            stack.push(TypedValue::Some_(Box::new(v)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1),
                TypedValue::Some_(Box::new((*old)[(*old).len() - 1]))); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::None_ => {
            ctx.gas(0)?; // SURGERY
            stack.push(TypedValue::None_); // real: V::new_option(None)
            proof_assert!(lemma_model_push(*old, TypedValue::None_); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Left => {
            ctx.gas(0)?; // SURGERY
            // real: let left = pop_rc!(); stack.push(V::new_or_rc(Or::Left(left)));
            let x = stack.pop();
            stack.push(TypedValue::Left(Box::new(x)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1),
                TypedValue::Left(Box::new((*old)[(*old).len() - 1]))); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Right => {
            ctx.gas(0)?; // SURGERY
            let x = stack.pop();
            stack.push(TypedValue::Right(Box::new(x)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1),
                TypedValue::Right(Box::new((*old)[(*old).len() - 1]))); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Nil => {
            ctx.gas(0)?; // SURGERY
            stack.push(TypedValue::Nil); // real: V::List(MichelsonList::new())
            proof_assert!(lemma_model_push(*old, TypedValue::Nil); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Cons => {
            ctx.gas(0)?; // SURGERY
            // real: let elt = pop_rc!(); let mut lst = pop!(V::List); lst.cons(elt); stack.push(V::List(lst));
            let elt = stack.pop();
            let lst = stack.pop();
            stack.push(TypedValue::Cons(Box::new(elt), Box::new(lst)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2),
                TypedValue::Cons(Box::new((*old)[(*old).len() - 1]), Box::new((*old)[(*old).len() - 2]))); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Add => {
            ctx.gas(0)?; // SURGERY
            // real: let o1 = pop!(V::Int); let o2 = pop!(V::Int); let sum = o1 + o2; stack.push(V::Int(sum));
            let o1 = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            let o2 = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Int(o1.add(&o2)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Sub => {
            ctx.gas(0)?; // SURGERY
            let o1 = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            let o2 = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Int(o1.sub(&o2)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Mul => {
            ctx.gas(0)?; // SURGERY
            let o1 = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            let o2 = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Int(o1.mul(&o2)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Neg => {
            ctx.gas(0)?; // SURGERY
            // real: let v = pop!(V::Int); stack.push(V::Int(-v));
            let v = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Int(v.neg()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Abs => {
            ctx.gas(0)?; // SURGERY
            // real: let i = pop!(V::Int); stack.push(V::Nat(i.into_parts().1));
            let v = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Nat(v.abs()));   // FIXED: faithful Nat tag (was Int — drift-audit D2)
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Compare => {
            ctx.gas(0)?; // SURGERY
            // real: let l = pop_rc!(); let r = pop_rc!(); let cmp = l.partial_cmp(&r) as i8; stack.push(V::Int(cmp.into()));
            let l = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            let r = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Int(l.compare(&r)));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 2); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 2); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 2), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Eq => {
            ctx.gas(0)?; // SURGERY
            // real: let i = pop!(V::Int); stack.push(V::Bool(i.is_zero()));
            let n = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Bool(n.is_zero()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Neq => {
            ctx.gas(0)?; // SURGERY
            let n = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Bool(!n.is_zero()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Lt => {
            ctx.gas(0)?; // SURGERY
            let n = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Bool(n.is_negative()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Gt => {
            ctx.gas(0)?; // SURGERY
            let n = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Bool(n.is_positive()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Le => {
            ctx.gas(0)?; // SURGERY
            let n = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Bool(!n.is_positive()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
        Instruction::Ge => {
            ctx.gas(0)?; // SURGERY
            let n = match stack.pop() { TypedValue::Int(n) => n, _ => return Err(Error::TypeMismatch) };
            stack.push(TypedValue::Bool(!n.is_negative()));
            proof_assert!(lemma_model_subseq(*old, 0, (*old).len() - 1); true);
            proof_assert!(lemma_model_get(*old, (*old).len() - 1); true);
            proof_assert!(lemma_model_push((*old).subsequence(0, (*old).len() - 1), stack@[stack@.len() - 1]); true);
            proof_assert!(model_stack(stack@).ext_eq(step(*i, model_stack(*old))));
        }
    }
    Ok(())
}


/// car/cdr of the top `Pair` (for the proof hints).
#[logic]
fn car_of(s: Seq<TypedValue>) -> TypedValue {
    pearlite! { match s[s.len() - 1] { TypedValue::Pair(l, _) => *l, _ => TypedValue::Unit } }
}
#[logic]
fn cdr_of(s: Seq<TypedValue>) -> TypedValue {
    pearlite! { match s[s.len() - 1] { TypedValue::Pair(_, r) => *r, _ => TypedValue::Unit } }
}

/// helper for the Dup hint: the value being duplicated.
#[logic]
fn model_of_top(s: Seq<TypedValue>, h: Int) -> TypedValue {
    pearlite! { s[s.len() - h] }
}
