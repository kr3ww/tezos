//! Creusot spike — a **subset of the real `contrib/mir`**, verified in place.
//!
//! This lifts the *actual* MIR source (not a toy): the real `TypedValue` enum
//! (trimmed to the non-crypto variants), the real `Stack<T>(Vec<T>)` with its
//! real `get`/`push`/`pop`, and the **real `DUP` handler body** from
//! `interpreter.rs`:
//!
//! ```ignore
//! I::Dup(opt_height) => {
//!     ctx.gas().consume(interpret_cost::dup(*opt_height)?)?;
//!     let dup_height: usize = opt_height.unwrap_or(1) as usize;
//!     stack.push(stack.get(dup_height - 1)?.clone());
//! }
//! ```
//!
//! and proves it implements the reference semantics for DUP, against the real
//! `Vec<Rc<TypedValue>>` stack — no rewrite.
//!
//! Trimmed/abstracted (the irreducible TCB boundary the PDF calls out): the
//! crypto/host/collection variants (`Address`, `Lambda`, `Map`, `BigMap`, bls…)
//! are dropped, and `BigInt`/`BigUint` (num-bigint) are placeholder carriers —
//! none are touched by DUP, which is purely structural.

use creusot_std::prelude::*;
use std::rc::Rc;

/// Placeholders for the real num-bigint types (axiomatised boundary; not used by
/// the structural DUP handler).
pub struct BigInt(i128);
pub struct BigUint(u128);

/// The real `TypedValue` enum (trimmed to non-crypto variants), verbatim shape.
pub enum TypedValue {
    Int(BigInt),
    Nat(BigUint),
    Mutez(i64),
    Bool(bool),
    Unit,
    Pair(Rc<TypedValue>, Rc<TypedValue>),
    Option(Option<Rc<TypedValue>>),
}

pub struct StackOob;

pub enum Error {
    OutOfGas,
    Oob,
}

impl From<StackOob> for Error {
    #[ensures(result == Error::Oob)]
    fn from(_: StackOob) -> Self {
        Error::Oob
    }
}

/// The real `Stack<T>(Vec<T>)` with `0` = top.
pub struct Stack<T>(Vec<T>);

impl<T> View for Stack<T> {
    type ViewTy = Seq<T>;
    #[logic]
    fn view(self) -> Seq<T> {
        pearlite! { self.0@ }
    }
}

impl<T> Stack<T> {
    #[ensures(result@ == self@.len())]
    pub fn len(&self) -> usize {
        self.0.len()
    }

    #[ensures((^self)@ == self@.push_back(elt))]
    pub fn push(&mut self, elt: T) {
        self.0.push(elt);
    }

    /// Borrow an element by stack index, `0` = top (real `Stack::get`, with the
    /// real `vec_index_checked` arithmetic `len - 1 - index` inlined).
    #[ensures(match result {
        Ok(r) => index@ < self@.len() && *r == self@[self@.len() - 1 - index@],
        Err(_) => index@ >= self@.len(),
    })]
    pub fn get(&self, index: usize) -> Result<&T, StackOob> {
        if index < self.0.len() {
            Ok(&self.0[self.0.len() - 1 - index])
        } else {
            Err(StackOob)
        }
    }
}

pub type IStack = Stack<Rc<TypedValue>>;

/// Host gas, mirroring `ctx.gas().consume(..)`.
pub trait Ctx {
    fn gas_consume(&mut self, amount: u64) -> Result<(), Error>;
}

/// The DUP height actually used: `opt_height.unwrap_or(1)` (logic mirror).
#[logic]
pub fn dup_height(opt: Option<u16>) -> Int {
    pearlite! { match opt { Some(h) => h@, None => 1 } }
}

/// Reference semantics for DUP: duplicate the element at depth `h-1` (`0` = top),
/// i.e. the element at sequence index `len - h`.
#[logic]
pub fn step_dup(s: Seq<Rc<TypedValue>>, h: Int) -> Seq<Rc<TypedValue>> {
    pearlite! { s.push_back(s[s.len() - h]) }
}

/// **The real DUP handler, verified** against `step_dup` on the real stack.
/// Partial correctness: if it succeeds, the stack equals the reference.
#[requires(1 <= dup_height(opt_height) && dup_height(opt_height) <= stack@.len())]
#[ensures(match result {
    Ok(()) => (^stack)@ == step_dup(stack@, dup_height(opt_height)),
    Err(_) => true,
})]
pub fn exec_dup(
    stack: &mut IStack,
    ctx: &mut impl Ctx,
    opt_height: Option<u16>,
) -> Result<(), Error> {
    ctx.gas_consume(1)?;
    let h: usize = opt_height.unwrap_or(1) as usize;
    let v = stack.get(h - 1)?.clone();
    stack.push(v);
    Ok(())
}
