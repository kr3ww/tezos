//! **Step C.2 — the capstone: work-list ≡ recursive denotation.**
//! The defunctionalised work-list that the real `decode_micheline` uses is only
//! correct if it computes the SAME result as the recursive descent it replaced.
//! Here, at the logic level (no prophecy), we define both for a binary Micheline
//! tree (`Leaf | Pair`) — the recursive `dec` and a two-mode stack machine `run`
//! (Parse / Deliver, a single recursion, no mutual recursion) — and prove
//! `run(Parse, [], b) ≡ dec(b)`: the work-list simulates the recursion. This is
//! the loop-invariant content of the real capstone, isolated from the imperative
//! plumbing (Steps A/B/C already showed that plumbing translates).
#![allow(unused)]
use creusot_std::prelude::*;

pub enum Mich {
    Leaf(Int),
    Pair(Box<Mich>, Box<Mich>),
}

/// Recursive descent: parse one value, return (value, remaining bytes).
#[logic]
#[variant(fuel)]
pub fn dec(fuel: Int, b: Seq<Int>) -> Option<(Mich, Seq<Int>)> {
    pearlite! {
        if fuel <= 0 { None }
        else if b.len() == 0 { None }
        else if b[0] == 0 {
            if b.len() >= 2 { Some((Mich::Leaf(b[1]), b.subsequence(2, b.len()))) } else { None }
        } else if b[0] == 1 {
            match dec(fuel - 1, b.tail()) {
                Some((a, b1)) => match dec(fuel - 1, b1) {
                    Some((bb, b2)) => Some((Mich::Pair(Box::new(a), Box::new(bb)), b2)),
                    None => None,
                },
                None => None,
            }
        } else { None }
    }
}

/// Pending-parent frame: a `Pair` awaiting 0 or 1 children (with the left child).
pub enum Frame {
    PW0,
    PW1(Box<Mich>),
}

/// Machine mode: parse the next value, or deliver a produced value to the stack.
pub enum Mode {
    Parse,
    Deliver(Box<Mich>),
}

/// The defunctionalised work-list machine (single recursion via `fuel`; mode in
/// the state, so NO mutual recursion).
#[logic]
#[variant(fuel)]
pub fn run(fuel: Int, mode: Mode, stack: Seq<Frame>, b: Seq<Int>) -> Option<(Mich, Seq<Int>)> {
    pearlite! {
        if fuel <= 0 { None }
        else {
            match mode {
                Mode::Parse => {
                    if b.len() == 0 { None }
                    else if b[0] == 0 {
                        if b.len() >= 2 {
                            run(fuel - 1, Mode::Deliver(Box::new(Mich::Leaf(b[1]))), stack, b.subsequence(2, b.len()))
                        } else { None }
                    } else if b[0] == 1 {
                        run(fuel - 1, Mode::Parse, stack.push_back(Frame::PW0), b.tail())
                    } else { None }
                }
                Mode::Deliver(v) => {
                    if stack.len() == 0 { Some((*v, b)) }
                    else {
                        let top = stack[stack.len() - 1];
                        let rest = stack.subsequence(0, stack.len() - 1);
                        match top {
                            Frame::PW0 => run(fuel - 1, Mode::Parse, rest.push_back(Frame::PW1(v)), b),
                            Frame::PW1(left) => run(fuel - 1, Mode::Deliver(Box::new(Mich::Pair(left, v))), rest, b),
                        }
                    }
                }
            }
        }
    }
}

/// Sanity: the structures and both functions translate. (Equivalence theorem next.)
#[logic]
#[ensures(true)]
pub fn compiles() {}

// ===========================================================================
// Equivalence: run(Parse, [], b) ≡ dec(b). Driver-proof pattern (fuel
// monotonicity + a parse/deliver simulation lemma).
// ===========================================================================

/// Fuel monotonicity of `dec`: once it succeeds, more fuel gives the same answer.
#[logic]
#[variant(f1)]
#[requires(f1 <= f2)]
#[requires(dec(f1, b) != None)]
#[ensures(dec(f2, b) == dec(f1, b))]
pub fn lemma_mono_dec(f1: Int, f2: Int, b: Seq<Int>) {
    pearlite! {
        if f1 <= 0 { () }
        else if b.len() == 0 { () }
        else if b[0] == 1 {
            match dec(f1 - 1, b.tail()) {
                Some((a, b1)) => {
                    lemma_mono_dec(f1 - 1, f2 - 1, b.tail());
                    lemma_mono_dec(f1 - 1, f2 - 1, b1);
                }
                None => (),
            }
        } else { () }
    }
}

/// Fuel monotonicity of `run`.
#[logic]
#[variant(f1)]
#[requires(f1 <= f2)]
#[requires(run(f1, mode, stack, b) != None)]
#[ensures(run(f2, mode, stack, b) == run(f1, mode, stack, b))]
pub fn lemma_mono_run(f1: Int, f2: Int, mode: Mode, stack: Seq<Frame>, b: Seq<Int>) {
    pearlite! {
        if f1 <= 0 { () }
        else {
            match mode {
                Mode::Parse => {
                    if b.len() == 0 { () }
                    else if b[0] == 0 {
                        if b.len() >= 2 {
                            lemma_mono_run(f1 - 1, f2 - 1, Mode::Deliver(Box::new(Mich::Leaf(b[1]))), stack, b.subsequence(2, b.len()));
                        } else { () }
                    } else if b[0] == 1 {
                        lemma_mono_run(f1 - 1, f2 - 1, Mode::Parse, stack.push_back(Frame::PW0), b.tail());
                    } else { () }
                }
                Mode::Deliver(v) => {
                    if stack.len() == 0 { () }
                    else {
                        match stack[stack.len() - 1] {
                            Frame::PW0 => lemma_mono_run(f1 - 1, f2 - 1, Mode::Parse, stack.subsequence(0, stack.len() - 1).push_back(Frame::PW1(v)), b),
                            Frame::PW1(left) => lemma_mono_run(f1 - 1, f2 - 1, Mode::Deliver(Box::new(Mich::Pair(left, v))), stack.subsequence(0, stack.len() - 1), b),
                        }
                    }
                }
            }
        }
    }
}

/// Exact number of `run` steps to parse one value out of `b` (the value whose
/// recursive descent is `dec(fd, b)`), mirroring `dec`'s case split. A `Leaf`
/// costs one step (Parse → Deliver); a `Pair` costs `cost(left) + cost(right) + 3`
/// (push PW0, the PW0 → PW1 Parse step, and the final PW1 → Deliver(Pair) step).
/// Defined to be `1` on the malformed/out-of-fuel branches (never reached when
/// `dec(fd, b) != None`).
#[logic]
#[variant(fd)]
pub fn cost(fd: Int, b: Seq<Int>) -> Int {
    pearlite! {
        if fd <= 0 { 1 }
        else if b.len() == 0 { 1 }
        else if b[0] == 0 { 1 }
        else if b[0] == 1 {
            match dec(fd - 1, b.tail()) {
                Some((a, b1)) => cost(fd - 1, b.tail()) + cost(fd - 1, b1) + 3,
                None => 1,
            }
        } else { 1 }
    }
}

/// `cost` is always positive — used to discharge the "fuel stays > 0" side goals.
#[logic]
#[variant(fd)]
#[requires(fd >= 1)]
#[ensures(cost(fd, b) >= 1)]
pub fn lemma_cost_pos(fd: Int, b: Seq<Int>) {
    pearlite! {
        if b.len() == 0 { () }
        else if b[0] == 1 {
            match dec(fd - 1, b.tail()) {
                Some((a, b1)) => {
                    lemma_cost_pos(fd - 1, b.tail());
                    lemma_cost_pos(fd - 1, b1);
                }
                None => (),
            }
        } else { () }
    }
}

/// `cost(fd, b)` is bounded by the exponential budget `rf(fd)`: the capstone can
/// therefore quote a closed fuel constant `rf(fd)` independent of `b`.
#[logic]
#[variant(fd)]
#[requires(fd >= 1)]
#[requires(dec(fd, b) != None)]
#[ensures(cost(fd, b) < rf(fd))]
pub fn lemma_cost_le_rf(fd: Int, b: Seq<Int>) {
    pearlite! {
        if b.len() == 0 { () }
        else if b[0] == 0 { () }
        else if b[0] == 1 {
            match dec(fd - 1, b.tail()) {
                Some((a, b1)) => {
                    lemma_cost_le_rf(fd - 1, b.tail());
                    lemma_cost_le_rf(fd - 1, b1);
                }
                None => (),
            }
        } else { () }
    }
}

/// Exponential run-fuel budget bounding `cost(fd, b)` uniformly over `b`. A binary
/// tree of recursive-descent depth `fd` can have up to ~2^fd nodes, each costing
/// O(1) run steps, hence the exponential growth.
#[logic]
#[variant(fd)]
#[requires(fd >= 1)]
#[ensures(result >= 4)]
pub fn rf(fd: Int) -> Int {
    pearlite! {
        if fd <= 1 { 4 } else { 2 * rf(fd - 1) + 4 }
    }
}

/// Seq facts for a `push_back` (`snoc`): its length, its last element, and that
/// dropping the last element recovers the original sequence. Needed to evaluate
/// the `Deliver` branch of `run`, which inspects `stack[len-1]` and
/// `stack.subsequence(0, len-1)`.
#[logic]
#[ensures(stack.push_back(x).len() == stack.len() + 1)]
#[ensures(stack.push_back(x)[stack.len()] == x)]
#[ensures(stack.push_back(x).subsequence(0, stack.len()) == stack)]
pub fn snoc_facts(stack: Seq<Frame>, x: Frame) {
    pearlite! { () }
}

/// One `run` step: delivering a value `a` onto a `PW0` top turns it into a `PW1 a`
/// frame and resumes parsing. A bare definitional unfold, isolated so the Seq
/// facts about `push_back` (top element / pop) are discharged once.
#[logic]
#[requires(n >= 1)]
#[ensures(run(n, Mode::Deliver(Box::new(a)), stack.push_back(Frame::PW0), b)
    == run(n - 1, Mode::Parse, stack.push_back(Frame::PW1(Box::new(a))), b))]
pub fn step_deliver_pw0(n: Int, a: Mich, stack: Seq<Frame>, b: Seq<Int>) {
    pearlite! {
        snoc_facts(stack, Frame::PW0);
    }
}

/// One `run` step: delivering a value `v` onto a `PW1 left` top completes the
/// `Pair(left, v)` and delivers it to the rest of the stack.
#[logic]
#[requires(n >= 1)]
#[ensures(run(n, Mode::Deliver(Box::new(v)), stack.push_back(Frame::PW1(Box::new(left))), b)
    == run(n - 1, Mode::Deliver(Box::new(Mich::Pair(Box::new(left), Box::new(v)))), stack, b))]
pub fn step_deliver_pw1(n: Int, left: Mich, v: Mich, stack: Seq<Frame>, b: Seq<Int>) {
    pearlite! {
        snoc_facts(stack, Frame::PW1(Box::new(left)));
    }
}

/// **Simulation lemma.** Parsing one value with a pending stack equals: decode
/// one value, then deliver it through the stack — with EXACT fuel accounting, so
/// no monotonicity bridging is needed. The run-fuel `n` is threaded as an explicit
/// parameter (kept concrete through the recursion, so the SMT solver never has to
/// instantiate a `forall n`): for `n >= cost(fd, b)`, `run(n, Parse, stack, b)`
/// reaches `(Deliver(v), stack, b2)` having consumed exactly `cost(fd, b)` steps.
/// The crux of the equivalence.
#[logic]
#[variant(fd)]
#[requires(fd >= 1)]
#[requires(dec(fd, b) != None)]
#[requires(n >= cost(fd, b))]
#[ensures(forall<v: Mich, b2: Seq<Int>> dec(fd, b) == Some((v, b2)) ==>
    run(n, Mode::Parse, stack, b) == run(n - cost(fd, b), Mode::Deliver(Box::new(v)), stack, b2))]
pub fn lemma_sim(fd: Int, n: Int, stack: Seq<Frame>, b: Seq<Int>) {
    pearlite! {
        if b.len() == 0 { () }
        else if b[0] == 0 { () }            // Leaf: one Parse->Deliver step, direct unfold
        else if b[0] == 1 {                 // Pair
            match dec(fd - 1, b.tail()) {
                Some((a, b1)) => match dec(fd - 1, b1) {
                    Some((bb, b2)) => {
                        let cl = cost(fd - 1, b.tail());
                        let cr = cost(fd - 1, b1);
                        lemma_cost_pos(fd - 1, b.tail());
                        lemma_cost_pos(fd - 1, b1);
                        // Parse·b -1-> Parse·(stack+PW0)·tail   [auto unfold of run, b[0]==1]
                        // IH on the left child, at fuel n-1.
                        lemma_sim(fd - 1, n - 1, stack.push_back(Frame::PW0), b.tail());
                        //   == Deliver(a)·(stack+PW0)·b1
                        // PW0 step: Deliver(a)·(stack+PW0) -1-> Parse·(stack+PW1 a), at fuel n-1-cl.
                        step_deliver_pw0(n - 1 - cl, a, stack, b1);
                        // IH on the right child, at fuel n-cl-2.
                        lemma_sim(fd - 1, n - cl - 2, stack.push_back(Frame::PW1(Box::new(a))), b1);
                        //   == Deliver(bb)·(stack+PW1 a)·b2
                        // PW1 step: Deliver(bb)·(stack+PW1 a) -1-> Deliver(Pair(a,bb))·stack, at fuel n-cl-2-cr.
                        step_deliver_pw1(n - cl - 2 - cr, a, bb, stack, b2);
                    }
                    None => (),
                },
                None => (),
            }
        } else { () }
    }
}

/// **Capstone equivalence.** The work-list machine starting from `Parse` with an
/// empty stack computes exactly what the recursive `dec` computes:
/// `dec(fd, b) = Some((v, b2)) ⟹ run(rf(fd), Parse, [], b) = Some((v, b2))`.
/// `rf(fd)` is the exponential run-fuel budget (≥ `cost(fd, b) + 1`).
#[logic]
#[requires(fd >= 1)]
#[requires(dec(fd, b) != None)]
#[ensures(forall<v: Mich, b2: Seq<Int>> dec(fd, b) == Some((v, b2)) ==>
    run(rf(fd), Mode::Parse, Seq::empty(), b) == Some((v, b2)))]
pub fn theorem_equiv(fd: Int, b: Seq<Int>) {
    pearlite! {
        lemma_cost_le_rf(fd, b);              // cost(fd, b) < rf(fd), so rf(fd) >= cost+1
        lemma_sim(fd, rf(fd), Seq::empty(), b); // run(rf, Parse, [], b) == run(rf - cost, Deliver(v), [], b2)
        // empty stack + (rf - cost) >= 1 ==> run(rf - cost, Deliver(v), [], b2) == Some((v, b2)).
    }
}
