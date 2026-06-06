//! **Faithful port** of MIR's algebraic-constructor handlers vs the Octez spec.
//!
//! Real bodies from `contrib/mir/src/interpreter.rs`:
//! ```ignore
//! I::None  => { stack.push(V::new_option(None)); }
//! I::Some  => { let v = pop_rc!(); stack.push(V::new_option(Some(v))); }
//! I::Nil   => { stack.push(V::List(MichelsonList::new())); }
//! I::Cons  => { let elt = pop_rc!(); let mut lst = pop!(V::List); lst.cons(elt); stack.push(V::List(lst)); }
//! I::Left  => { let left = pop_rc!(); stack.push(V::new_or_rc(Or::Left(left))); }
//! I::Right => { let right = pop_rc!(); stack.push(V::new_or_rc(Or::Right(right))); }
//! ```
//! SURGERY: gas → `#[trusted]`; `Rc<Self>` → `Box<Self>`; `MichelsonList` → a `Box`
//! cons-list (`Nil`/`Cons`) — the positivity move (same as the Coq route).
//! Reference `step` anchored to the Octez Michelson spec:
//! `SOME / x:S => (Some x):S`, `CONS / x:{tl}:S => {x;tl}:S`, `LEFT / x:S => (Left x):S`.

use creusot_std::prelude::*;

/// Real `TypedValue` (subset), SURGERY: `Rc`→`Box`, `MichelsonList`→cons-list.
pub enum TypedValue {
    Int(i64),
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

pub enum Instruction {
    None_,
    Some_,
    Nil,
    Cons,
    Left,
    Right,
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
pub fn is_list(v: TypedValue) -> bool {
    pearlite! { match v { TypedValue::Nil => true, TypedValue::Cons(_, _) => true, _ => false } }
}
#[logic]
pub fn top1(s: Seq<TypedValue>) -> TypedValue {
    pearlite! { s[s.len() - 1] }
}
#[logic]
pub fn top2(s: Seq<TypedValue>) -> TypedValue {
    pearlite! { s[s.len() - 2] }
}
#[logic]
pub fn rep1(s: Seq<TypedValue>, r: TypedValue) -> Seq<TypedValue> {
    pearlite! { s.subsequence(0, s.len() - 1).push_back(r) }
}
#[logic]
pub fn rep2(s: Seq<TypedValue>, r: TypedValue) -> Seq<TypedValue> {
    pearlite! { s.subsequence(0, s.len() - 2).push_back(r) }
}

/// Reference semantics — Octez Michelson spec.
#[logic]
pub fn step(i: Instruction, s: Seq<TypedValue>) -> Seq<TypedValue> {
    pearlite! {
        match i {
            // NONE 'a / S  =>  (None) : S
            Instruction::None_ => s.push_back(TypedValue::None_),
            // SOME / x : S  =>  (Some x) : S
            Instruction::Some_ => rep1(s, TypedValue::Some_(Box::new(top1(s)))),
            // NIL 'a / S  =>  {} : S
            Instruction::Nil => s.push_back(TypedValue::Nil),
            // CONS / x : {tl} : S  =>  {x ; tl} : S
            Instruction::Cons => rep2(s, TypedValue::Cons(Box::new(top1(s)), Box::new(top2(s)))),
            // LEFT 'b / x : S  =>  (Left x) : S
            Instruction::Left => rep1(s, TypedValue::Left(Box::new(top1(s)))),
            // RIGHT 'a / x : S  =>  (Right x) : S
            Instruction::Right => rep1(s, TypedValue::Right(Box::new(top1(s)))),
        }
    }
}

#[logic]
pub fn wf(i: Instruction, s: Seq<TypedValue>) -> bool {
    pearlite! {
        match i {
            Instruction::None_ | Instruction::Nil => true,
            Instruction::Some_ | Instruction::Left | Instruction::Right => s.len() >= 1,
            Instruction::Cons => s.len() >= 2 && is_list(top2(s)),
        }
    }
}

/// Faithful interpreter: real handler bodies, proven `interpret_one ≡ step`.
#[requires(wf(*i, stack@))]
#[ensures(match result {
    Ok(()) => (^stack)@ == step(*i, stack@),
    Err(_) => false,
})]
pub fn interpret_one(i: &Instruction, ctx: &mut Ctx, stack: &mut Stack) -> Result<(), Error> {
    let old = snapshot!(stack@);
    match i {
        Instruction::None_ => {
            ctx.gas(0)?; // SURGERY
            stack.push(TypedValue::None_); // real: V::new_option(None)
        }
        Instruction::Some_ => {
            ctx.gas(0)?;
            let v = match stack.pop() { Some(v) => v, None => return Err(Error::StackOob) };
            stack.push(TypedValue::Some_(Box::new(v))); // real: V::new_option(Some(v))
        }
        Instruction::Nil => {
            ctx.gas(0)?;
            stack.push(TypedValue::Nil); // real: V::List(MichelsonList::new())
        }
        Instruction::Cons => {
            ctx.gas(0)?;
            // real: let elt = pop_rc!(); let mut lst = pop!(V::List); lst.cons(elt); stack.push(V::List(lst));
            let elt = match stack.pop() { Some(v) => v, None => return Err(Error::StackOob) };
            let lst = match stack.pop() {
                Some(l @ TypedValue::Nil) => l,
                Some(l @ TypedValue::Cons(_, _)) => l,
                Some(_) => return Err(Error::TypeMismatch),
                None => return Err(Error::StackOob),
            };
            stack.push(TypedValue::Cons(Box::new(elt), Box::new(lst)));
        }
        Instruction::Left => {
            ctx.gas(0)?;
            let left = match stack.pop() { Some(v) => v, None => return Err(Error::StackOob) };
            stack.push(TypedValue::Left(Box::new(left))); // real: V::new_or_rc(Or::Left(left))
        }
        Instruction::Right => {
            ctx.gas(0)?;
            let right = match stack.pop() { Some(v) => v, None => return Err(Error::StackOob) };
            stack.push(TypedValue::Right(Box::new(right)));
        }
    }
    proof_assert!(stack@.ext_eq(step(*i, *old)));
    Ok(())
}
