//! **De-risk: gas** — the consensus-critical resource discipline.
//!
//! Gas must be **deterministic** (all nodes agree on consumption) and the
//! out-of-gas point must be **exact and reproducible**. We instrument a straight-line
//! interpreter with a real gas counter (`consume` decrements, fails on exhaustion)
//! and prove:
//!
//!   * **exact accounting:** on success `gas_final == gas_initial − total_cost(code)`;
//!   * **exact threshold:**  success ⟺ `gas_initial ≥ total_cost(code)`, where
//!     `total_cost` is the deterministic sum of per-instruction costs;
//!   * **functional result unchanged:** on success the stack is `denote(code, ·)`
//!     (gas accounting does not perturb the computed value);
//!   * **determinism:** `run_gas` is a pure function of `(code, stack, gas)` — Creusot
//!     verifies it as a deterministic Rust function.
//!
//! `cost` is a deterministic, non-negative per-instruction cost (the abstraction of
//! `gas.rs`/`interpret_cost::*`); the accounting theorem holds for *any* such cost.

use creusot_std::prelude::*;

pub enum Value { Int(i64), Bool(bool) }
pub enum Instr { Push(Value), Drop }
pub enum Code { Halt, Op(Instr, Box<Code>) }

// === per-instruction cost (deterministic, non-negative) ======================

#[logic]
pub fn cost(i: Instr) -> Int {
    pearlite! { match i { Instr::Push(_) => 10, Instr::Drop => 5 } }
}

/// Total cost of a program — the deterministic sum (structural on `Code`).
#[logic]
pub fn total_cost(c: Code) -> Int {
    pearlite! {
        match c {
            Code::Halt => 0,
            Code::Op(i, k) => cost(i) + total_cost(*k),
        }
    }
}

#[ensures(result@ == cost(*i))]
fn cost_of(i: &Instr) -> u64 {
    match i { Instr::Push(_) => 10, Instr::Drop => 5 }
}

/// Costs are non-negative, so `total_cost` is non-negative (used by the out-of-gas case).
#[logic]
#[ensures(total_cost(c) >= 0)]
pub fn lemma_total_cost_nonneg(c: Code) {
    pearlite! {
        match c {
            Code::Halt => (),
            Code::Op(_, k) => { lemma_total_cost_nonneg(*k); },
        }
    }
}

// === straight-line semantics (functional reference) ==========================

#[logic]
pub fn step(i: Instr, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match i {
            Instr::Push(v) => stk.push_back(v),
            Instr::Drop => stk.subsequence(0, stk.len() - 1),
        }
    }
}

#[logic]
pub fn safe(c: Code, stk: Seq<Value>) -> bool {
    pearlite! {
        match c {
            Code::Halt => true,
            Code::Op(i, k) => {
                let ok = match i { Instr::Push(_) => true, Instr::Drop => stk.len() >= 1 };
                ok && safe(*k, step(i, stk))
            }
        }
    }
}

#[logic]
pub fn denote(c: Code, stk: Seq<Value>) -> Seq<Value> {
    pearlite! {
        match c {
            Code::Halt => stk,
            Code::Op(i, k) => denote(*k, step(i, stk)),
        }
    }
}

pub struct Stack(Vec<Value>);
impl View for Stack {
    type ViewTy = Seq<Value>;
    #[logic]
    fn view(self) -> Seq<Value> { pearlite! { self.0@ } }
}
impl Stack {
    #[ensures((^self)@ == self@.push_back(v))]
    fn push(&mut self, v: Value) { self.0.push(v); }
    #[requires(self@.len() > 0)]
    #[ensures((^self)@ == self@.subsequence(0, self@.len() - 1))]
    fn drop_top(&mut self) { let _ = self.0.pop(); }
    #[ensures(result@ == self@.len())]
    fn len(&self) -> usize { self.0.len() }
}

#[trusted]
#[ensures(result == *v)]
fn clone_value(v: &Value) -> Value {
    match v { Value::Int(n) => Value::Int(*n), Value::Bool(b) => Value::Bool(*b) }
}

/// One straight-line step, proven `≡ step`.
#[requires(match instr { Instr::Drop => stack@.len() >= 1, _ => true })]
#[ensures((^stack)@ == step(*instr, stack@))]
fn exec_one(instr: &Instr, stack: &mut Stack) {
    match instr {
        Instr::Push(v) => stack.push(clone_value(v)),
        Instr::Drop => stack.drop_top(),
    }
}

// === THE GAS THEOREM =========================================================

/// Gas-instrumented interpreter. **Deterministic** (pure fn of `(code, stack, gas)`).
/// On `Some(g)`: exact accounting (`g == gas − total_cost`) and the computed stack is
/// `denote(code, ·)`. `None` (out of gas) ⟺ `gas < total_cost(code)`.
#[requires(safe(*code, stack@))]
#[requires(total_cost(*code) <= i64::MAX@)]
#[ensures(match result {
    Some(g) => g@ == gas@ - total_cost(*code) && (^stack)@ == denote(*code, stack@),
    None => gas@ < total_cost(*code),
})]
pub fn run_gas(code: &Code, stack: &mut Stack, gas: u64) -> Option<u64> {
    match code {
        Code::Halt => Some(gas),
        Code::Op(instr, rest) => {
            let c = cost_of(instr);
            if gas < c {
                // remaining gas can't even cover this instruction → out of gas.
                // gas < cost(instr) <= cost(instr) + total_cost(rest) == total_cost(code)
                proof_assert!(lemma_total_cost_nonneg(**rest); true);
                None
            } else {
                exec_one(instr, stack);
                run_gas(rest, stack, gas - c)
            }
        }
    }
}

/// Corollaries (consensus-critical), as a checkable lemma over the theorem:
/// sufficient gas always succeeds with the exact remainder; insufficient always fails.
#[requires(safe(*code, stack@))]
#[requires(total_cost(*code) <= i64::MAX@)]
#[ensures(gas@ >= total_cost(*code) ==> match result {
    Some(g) => g@ == gas@ - total_cost(*code) && (^stack)@ == denote(*code, stack@),
    None => false,
})]
#[ensures(gas@ < total_cost(*code) ==> result == None)]
pub fn run_gas_threshold(code: &Code, stack: &mut Stack, gas: u64) -> Option<u64> {
    run_gas(code, stack, gas)
}
