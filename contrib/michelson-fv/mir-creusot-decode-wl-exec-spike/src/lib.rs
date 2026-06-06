//! **Step C.3 — the wiring: an EXECUTABLE work-list decoder.** Steps A/B/C/C.2
//! gave: real byte-matching translates (patched), real loops terminate, the
//! work-list is total, and (logic) work-list ≡ recursive. This spike builds the
//! actual IMPERATIVE work-list decoder `decode_wl` — `Vec<Frame>` + a two-mode
//! loop building the tree, the executable shape of `decode_micheline` minus
//! arena/lifetimes/SmallVec (the patch-set types: `Box`). First cut: it COMPILES
//! through Creusot and is TOTAL (terminates + panic-free) on any input. The
//! correctness refinement (`decode_wl` ≡ the recursive `dec`) is the loop
//! invariant tying this to the C.2 denotation — the deepest remaining step.
#![allow(unused)]
use creusot_std::prelude::*;

/// Executable value tree (binary). `Leaf` carries a real `u64` so the decoder can
/// construct it (the C.2 `Mich` used the logic `Int`, not exec-constructible).
pub enum Mich {
    Leaf(u64),
    Pair(Box<Mich>, Box<Mich>),
}

/// Pending-parent frame (owns the already-parsed left child).
pub enum Frame {
    PW0,
    PW1(Mich),
}

// ===========================================================================
// C.2 LOGIC OBJECTS (copied from the worklist-equiv spike, renamed to avoid
// clashing with the exec types: `Mich`->`LMich`, `Frame`->`LFrame`). These are
// the recursive-descent spec `dec` and the stack machine `run`, plus the driver
// proof (mono lemmas, exact cost accounting, simulation lemma, equivalence
// theorem). They re-prove here exactly as in the reference crate.
// ===========================================================================

pub enum LMich {
    Leaf(Int),
    Pair(Box<LMich>, Box<LMich>),
}

/// Recursive descent: parse one value, return (value, remaining bytes).
#[logic]
#[variant(fuel)]
pub fn dec(fuel: Int, b: Seq<Int>) -> Option<(LMich, Seq<Int>)> {
    pearlite! {
        if fuel <= 0 { None }
        else if b.len() == 0 { None }
        else if b[0] == 0 {
            if b.len() >= 2 { Some((LMich::Leaf(b[1]), b.subsequence(2, b.len()))) } else { None }
        } else if b[0] == 1 {
            match dec(fuel - 1, b.tail()) {
                Some((a, b1)) => match dec(fuel - 1, b1) {
                    Some((bb, b2)) => Some((LMich::Pair(Box::new(a), Box::new(bb)), b2)),
                    None => None,
                },
                None => None,
            }
        } else { None }
    }
}

/// Pending-parent frame: a `Pair` awaiting 0 or 1 children (with the left child).
pub enum LFrame {
    PW0,
    PW1(Box<LMich>),
}

/// Machine mode: parse the next value, or deliver a produced value to the stack.
pub enum Mode {
    Parse,
    Deliver(Box<LMich>),
}

/// The defunctionalised work-list machine (single recursion via `fuel`; mode in
/// the state, so NO mutual recursion).
#[logic]
#[variant(fuel)]
pub fn run(fuel: Int, mode: Mode, stack: Seq<LFrame>, b: Seq<Int>) -> Option<(LMich, Seq<Int>)> {
    pearlite! {
        if fuel <= 0 { None }
        else {
            match mode {
                Mode::Parse => {
                    if b.len() == 0 { None }
                    else if b[0] == 0 {
                        if b.len() >= 2 {
                            run(fuel - 1, Mode::Deliver(Box::new(LMich::Leaf(b[1]))), stack, b.subsequence(2, b.len()))
                        } else { None }
                    } else if b[0] == 1 {
                        run(fuel - 1, Mode::Parse, stack.push_back(LFrame::PW0), b.tail())
                    } else { None }
                }
                Mode::Deliver(v) => {
                    if stack.len() == 0 { Some((*v, b)) }
                    else {
                        let top = stack[stack.len() - 1];
                        let rest = stack.subsequence(0, stack.len() - 1);
                        match top {
                            LFrame::PW0 => run(fuel - 1, Mode::Parse, rest.push_back(LFrame::PW1(v)), b),
                            LFrame::PW1(left) => run(fuel - 1, Mode::Deliver(Box::new(LMich::Pair(left, v))), rest, b),
                        }
                    }
                }
            }
        }
    }
}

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
pub fn lemma_mono_run(f1: Int, f2: Int, mode: Mode, stack: Seq<LFrame>, b: Seq<Int>) {
    pearlite! {
        if f1 <= 0 { () }
        else {
            match mode {
                Mode::Parse => {
                    if b.len() == 0 { () }
                    else if b[0] == 0 {
                        if b.len() >= 2 {
                            lemma_mono_run(f1 - 1, f2 - 1, Mode::Deliver(Box::new(LMich::Leaf(b[1]))), stack, b.subsequence(2, b.len()));
                        } else { () }
                    } else if b[0] == 1 {
                        lemma_mono_run(f1 - 1, f2 - 1, Mode::Parse, stack.push_back(LFrame::PW0), b.tail());
                    } else { () }
                }
                Mode::Deliver(v) => {
                    if stack.len() == 0 { () }
                    else {
                        match stack[stack.len() - 1] {
                            LFrame::PW0 => lemma_mono_run(f1 - 1, f2 - 1, Mode::Parse, stack.subsequence(0, stack.len() - 1).push_back(LFrame::PW1(v)), b),
                            LFrame::PW1(left) => lemma_mono_run(f1 - 1, f2 - 1, Mode::Deliver(Box::new(LMich::Pair(left, v))), stack.subsequence(0, stack.len() - 1), b),
                        }
                    }
                }
            }
        }
    }
}

/// Exact number of `run` steps to parse one value out of `b`.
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

/// `cost(fd, b)` is bounded by the exponential budget `rf(fd)`.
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

/// Exponential run-fuel budget bounding `cost(fd, b)` uniformly over `b`.
#[logic]
#[variant(fd)]
#[requires(fd >= 1)]
#[ensures(result >= 4)]
pub fn rf(fd: Int) -> Int {
    pearlite! {
        if fd <= 1 { 4 } else { 2 * rf(fd - 1) + 4 }
    }
}

/// Seq facts for a `push_back` (`snoc`): length, last element, drop-last.
#[logic]
#[ensures(stack.push_back(x).len() == stack.len() + 1)]
#[ensures(stack.push_back(x)[stack.len()] == x)]
#[ensures(stack.push_back(x).subsequence(0, stack.len()) == stack)]
pub fn snoc_facts(stack: Seq<LFrame>, x: LFrame) {
    pearlite! { () }
}

/// One `run` step: Deliver onto a `PW0` top → `PW1` and resume parsing.
#[logic]
#[requires(n >= 1)]
#[ensures(run(n, Mode::Deliver(Box::new(a)), stack.push_back(LFrame::PW0), b)
    == run(n - 1, Mode::Parse, stack.push_back(LFrame::PW1(Box::new(a))), b))]
pub fn step_deliver_pw0(n: Int, a: LMich, stack: Seq<LFrame>, b: Seq<Int>) {
    pearlite! {
        snoc_facts(stack, LFrame::PW0);
    }
}

/// One `run` step: Deliver onto a `PW1 left` top → `Pair(left, v)` delivered.
#[logic]
#[requires(n >= 1)]
#[ensures(run(n, Mode::Deliver(Box::new(v)), stack.push_back(LFrame::PW1(Box::new(left))), b)
    == run(n - 1, Mode::Deliver(Box::new(LMich::Pair(Box::new(left), Box::new(v)))), stack, b))]
pub fn step_deliver_pw1(n: Int, left: LMich, v: LMich, stack: Seq<LFrame>, b: Seq<Int>) {
    pearlite! {
        snoc_facts(stack, LFrame::PW1(Box::new(left)));
    }
}

/// **Simulation lemma.** Parsing one value with a pending stack equals: decode
/// one value, then deliver it through the stack — with EXACT fuel accounting.
#[logic]
#[variant(fd)]
#[requires(fd >= 1)]
#[requires(dec(fd, b) != None)]
#[requires(n >= cost(fd, b))]
#[ensures(forall<v: LMich, b2: Seq<Int>> dec(fd, b) == Some((v, b2)) ==>
    run(n, Mode::Parse, stack, b) == run(n - cost(fd, b), Mode::Deliver(Box::new(v)), stack, b2))]
pub fn lemma_sim(fd: Int, n: Int, stack: Seq<LFrame>, b: Seq<Int>) {
    pearlite! {
        if b.len() == 0 { () }
        else if b[0] == 0 { () }
        else if b[0] == 1 {
            match dec(fd - 1, b.tail()) {
                Some((a, b1)) => match dec(fd - 1, b1) {
                    Some((bb, b2)) => {
                        let cl = cost(fd - 1, b.tail());
                        let cr = cost(fd - 1, b1);
                        lemma_cost_pos(fd - 1, b.tail());
                        lemma_cost_pos(fd - 1, b1);
                        lemma_sim(fd - 1, n - 1, stack.push_back(LFrame::PW0), b.tail());
                        step_deliver_pw0(n - 1 - cl, a, stack, b1);
                        lemma_sim(fd - 1, n - cl - 2, stack.push_back(LFrame::PW1(Box::new(a))), b1);
                        step_deliver_pw1(n - cl - 2 - cr, a, bb, stack, b2);
                    }
                    None => (),
                },
                None => (),
            }
        } else { () }
    }
}

/// **Capstone equivalence.** `dec(fd, b) = Some((v, b2)) ⟹ run(rf(fd), Parse, [], b) = Some((v, b2))`.
#[logic]
#[requires(fd >= 1)]
#[requires(dec(fd, b) != None)]
#[ensures(forall<v: LMich, b2: Seq<Int>> dec(fd, b) == Some((v, b2)) ==>
    run(rf(fd), Mode::Parse, Seq::empty(), b) == Some((v, b2)))]
pub fn theorem_equiv(fd: Int, b: Seq<Int>) {
    pearlite! {
        lemma_cost_le_rf(fd, b);
        lemma_sim(fd, rf(fd), Seq::empty(), b);
    }
}

// ===========================================================================
// EXEC <-> LOGIC bridge: views mapping the executable tree/stack to the C.2
// logic objects, and helpers for the loop invariant.
// ===========================================================================

/// View an executable `Mich` as the logic `LMich`.
#[logic(open)]
pub fn view(m: Mich) -> LMich {
    pearlite! {
        match m {
            Mich::Leaf(v) => LMich::Leaf(v@),
            Mich::Pair(a, b) => LMich::Pair(Box::new(view(*a)), Box::new(view(*b))),
        }
    }
}

/// View an executable `Frame` as the logic `LFrame`.
#[logic(open)]
pub fn view_frame(f: Frame) -> LFrame {
    pearlite! {
        match f {
            Frame::PW0 => LFrame::PW0,
            Frame::PW1(m) => LFrame::PW1(Box::new(view(m))),
        }
    }
}

/// View a `Seq<Frame>` (the exec stack model) as the logic `Seq<LFrame>`,
/// element by element. Defined recursively from the BACK so that the exec
/// loop's `push`/`pop` (which act on the back) align with definitional unfolds.
#[logic]
#[variant(s.len())]
pub fn view_stack(s: Seq<Frame>) -> Seq<LFrame> {
    pearlite! {
        if s.len() == 0 { Seq::empty() }
        else { view_stack(s.subsequence(0, s.len() - 1)).push_back(view_frame(s[s.len() - 1])) }
    }
}

/// The logic mode denoted by the exec `delivering` field.
#[logic(open)]
pub fn view_mode(d: Option<Mich>) -> Mode {
    pearlite! {
        match d {
            Option::None => Mode::Parse,
            Option::Some(v) => Mode::Deliver(Box::new(view(v))),
        }
    }
}

/// `view_stack` distributes over `push_back`: pushing one frame on the exec
/// stack pushes its view on the logic stack. A direct definitional unfold of the
/// back-recursive `view_stack` on the non-empty `s.push_back(f)`.
#[logic]
#[ensures(view_stack(s.push_back(f)) == view_stack(s).push_back(view_frame(f)))]
pub fn view_stack_push(s: Seq<Frame>, f: Frame) {
    pearlite! { () }
}

/// Popping the last frame: relates the view of the popped exec stack to the
/// view of the original. Used in the Deliver branch. A direct unfold.
#[logic]
#[requires(s.len() >= 1)]
#[ensures(view_stack(s) == view_stack(s.subsequence(0, s.len() - 1)).push_back(view_frame(s[s.len() - 1])))]
pub fn view_stack_pop(s: Seq<Frame>) {
    pearlite! { () }
}

/// Imperative work-list decoder: `Vec<Frame>` work-list + a two-mode loop
/// (`delivering == None` ⇒ Parse a value; `Some(v)` ⇒ Deliver v to the stack),
/// building the tree. Mirrors `decode_micheline`'s structure. Returns
/// `(value, bytes_consumed)`.
// One-step EXACT unfolds of `run` (Parse mode), companions to `step_deliver_pw0`
// / `step_deliver_pw1`. They turn one fuel unit (g -> g-1) into one machine
// transition. No monotonicity: the loop carries a ghost fuel that decrements by
// exactly one per iteration, so g and g-1 line up across iterations.

// Bool-valued one-step `run` unfolds. Defined so the body IS the step equation
// and `#[ensures(result)]` proves it once (the `run` unfold) in a clean context;
// then `proof_assert!(step_*_holds(..))` re-exports that equation into the
// `decode_wl` VC without forcing the cluttered loop context to unfold `run`.

/// Parse step on a `Leaf` (b[0]==0, b.len()>=2): one Parse->Deliver fuel unit.
#[logic(open)]
#[requires(g >= 1)]
#[requires(b.len() >= 2)]
#[requires(b[0] == 0)]
#[ensures(result)]
pub fn step_parse_leaf_holds(g: Int, stack: Seq<LFrame>, b: Seq<Int>) -> bool {
    pearlite! {
        run(g, Mode::Parse, stack, b)
            == run(g - 1, Mode::Deliver(Box::new(LMich::Leaf(b[1]))), stack, b.subsequence(2, b.len()))
    }
}

/// Parse step on a `Pair` (b[0]==1): push `PW0`, stay in Parse, one fuel unit.
#[logic(open)]
#[requires(g >= 1)]
#[requires(b.len() >= 1)]
#[requires(b[0] == 1)]
#[ensures(result)]
pub fn step_parse_pair_holds(g: Int, stack: Seq<LFrame>, b: Seq<Int>) -> bool {
    pearlite! {
        run(g, Mode::Parse, stack, b)
            == run(g - 1, Mode::Parse, stack.push_back(LFrame::PW0), b.tail())
    }
}

/// Delivering from an EMPTY stack yields the value with the remaining bytes.
#[logic(open)]
#[requires(g >= 1)]
#[ensures(result)]
pub fn step_deliver_empty_holds(g: Int, v: LMich, b: Seq<Int>) -> bool {
    pearlite! {
        run(g, Mode::Deliver(Box::new(v)), Seq::empty(), b) == Some((v, b))
    }
}

/// Deliver step onto a `PW0` top (bool form): Deliver(a) on `stack+PW0`
/// -1-> Parse on `stack+PW1(a)`.
#[logic(open)]
#[requires(g >= 1)]
#[ensures(result)]
pub fn step_deliver_pw0_holds(g: Int, a: LMich, stack: Seq<LFrame>, b: Seq<Int>) -> bool {
    pearlite! {
        {
            snoc_facts(stack, LFrame::PW0);
            run(g, Mode::Deliver(Box::new(a)), stack.push_back(LFrame::PW0), b)
                == run(g - 1, Mode::Parse, stack.push_back(LFrame::PW1(Box::new(a))), b)
        }
    }
}

/// Deliver step onto a `PW1 left` top (bool form): Deliver(v) on `stack+PW1(left)`
/// -1-> Deliver(Pair(left,v)) on `stack`.
#[logic(open)]
#[requires(g >= 1)]
#[ensures(result)]
pub fn step_deliver_pw1_holds(g: Int, left: LMich, v: LMich, stack: Seq<LFrame>, b: Seq<Int>) -> bool {
    pearlite! {
        {
            snoc_facts(stack, LFrame::PW1(Box::new(left)));
            run(g, Mode::Deliver(Box::new(v)), stack.push_back(LFrame::PW1(Box::new(left))), b)
                == run(g - 1, Mode::Deliver(Box::new(LMich::Pair(Box::new(left), Box::new(v)))), stack, b)
        }
    }
}

/// `rf` dominates the linear run-step budget `2*k`: lets us bridge the linear
/// loop fuel `2n+1` up to the `rf(n+1)` quoted by `theorem_equiv`.
#[logic]
#[variant(k)]
#[requires(k >= 1)]
#[ensures(rf(k) >= 2 * k + 2)]
pub fn lemma_rf_ge_linear(k: Int) {
    pearlite! {
        if k <= 1 { () } else { lemma_rf_ge_linear(k - 1); }
    }
}

/// Bool form of `lemma_rf_ge_linear`, assertable in `decode_wl`.
#[logic(open)]
#[variant(k)]
#[requires(k >= 1)]
#[ensures(result)]
pub fn rf_ge_linear_holds(k: Int) -> bool {
    pearlite! {
        { lemma_rf_ge_linear(k); rf(k) >= 2 * k + 2 }
    }
}

/// Bool form of `lemma_mono_run`, assertable in `decode_wl`.
#[logic(open)]
#[requires(f1 <= f2)]
#[requires(run(f1, mode, stack, b) != None)]
#[ensures(result)]
pub fn lemma_mono_run_holds(f1: Int, f2: Int, mode: Mode, stack: Seq<LFrame>, b: Seq<Int>) -> bool {
    pearlite! {
        { lemma_mono_run(f1, f2, mode, stack, b);
          run(f2, mode, stack, b) == run(f1, mode, stack, b) }
    }
}

/// Imperative work-list decoder: `Vec<Frame>` work-list + a two-mode loop
/// (`delivering == None` ⇒ Parse a value; `Some(v)` ⇒ Deliver v to the stack),
/// building the tree. Mirrors `decode_micheline`'s structure. Returns
/// `(value, bytes_consumed)`.
///
/// **Correctness (refinement).** When it returns `Some((m, k))`, the stack
/// machine `run` (with the exponential `rf(n+1)` fuel of the capstone) starting
/// from `Parse`/empty-stack on the whole input yields exactly the *view* of `m`
/// and the bytes after `k`. Composed with `theorem_equiv`, this is the recursive
/// `dec` spec: `decode_wl` decodes the recursively-specified value.
#[ensures(forall<m: Mich, k: usize> result == Some((m, k)) ==>
    run(rf(b@.len() + 1), Mode::Parse, Seq::empty(), b.deep_model())
        == Some((view(m), b.deep_model().subsequence(k@, b@.len()))))]
fn decode_wl(b: &[u8]) -> Option<(Mich, usize)> {
    let mut stack: Vec<Frame> = Vec::new();
    let mut pos: usize = 0;
    let mut delivering: Option<Mich> = None;
    let n = snapshot!(b@.len());
    let bseq = snapshot!(b.deep_model());
    // Linear run-fuel snapshot. Each loop iteration is exactly one `run` step and
    // the loop runs at most `V0 = 2n` times (the totality variant), so `2n+1`
    // run-steps suffice. `g` decrements by exactly 1 per iteration; the invariant
    // `g >= V + 1` (V = current variant) keeps `g >= 1` through to the return.
    let mut g: Snapshot<Int> = snapshot!(2 * *n + 1);
    // Initial invariant: empty stack views to empty, full slice is the whole seq.
    proof_assert! { view_stack(stack@) == Seq::<LFrame>::empty() };
    proof_assert! { (*bseq).subsequence(0int, *n) == *bseq };
    // TARGET: the run from the start, at this fixed linear fuel. The invariant
    // pins the current imperative state's `run(*g, ·)` to it.
    #[invariant(pos@ <= b@.len())]
    #[invariant(b@.len() == *n)]
    #[invariant((*bseq).len() == *n)]
    #[invariant(*g >= 2 * (*n - pos@) + stack@.len() + if delivering == None { 0int } else { 1int } + 1)]
    #[invariant(run(*g, view_mode(delivering), view_stack(stack@), (*bseq).subsequence(pos@, *n))
        == run(2 * *n + 1, Mode::Parse, Seq::empty(), *bseq))]
    #[variant(2 * (b@.len() - pos@) + stack@.len() + if delivering == None { 0int } else { 1int })]
    loop {
        // Snapshot the head state so re-establishment can quote the loop
        // invariant literally (same stack/pos/mode terms the solver matched).
        let hstack = snapshot!(stack@);
        let hpos = snapshot!(pos@);
        let hmode = snapshot!(view_mode(delivering));
        // The loop invariant, restated with head snapshots (TARGET on the right).
        proof_assert! {
            run(*g, *hmode, view_stack(*hstack), (*bseq).subsequence(*hpos, *n))
                == run(2int * *n + 1int, Mode::Parse, Seq::empty(), *bseq) };
        // One machine step consumes one fuel unit.
        g = snapshot!(*g - 1);
        match delivering.take() {
            None => {
                // Parse mode: read a tag. (Pre-step: view_mode(None) == Parse.)
                let tag = match b.get(pos) {
                    Some(t) => *t,
                    None => return None,
                };
                pos += 1;
                if tag == 0 {
                    // Leaf: one value byte.
                    let v = match b.get(pos) {
                        Some(t) => *t,
                        None => return None,
                    };
                    pos += 1;
                    delivering = Some(Mich::Leaf(v as u64));
                    // run: Parse -1-> Deliver(Leaf(b[pos-1])), bytes advance by 2.
                    // Byte facts: the pre-step slice starts with tag 0, its [1] is v,
                    // and dropping its first two bytes is the post-step slice.
                    proof_assert! { (*bseq).subsequence(pos@ - 2int, *n)[0int] == 0 };
                    proof_assert! { (*bseq).subsequence(pos@ - 2int, *n)[1int] == (v as u64)@ };
                    proof_assert! {
                        (*bseq).subsequence(pos@ - 2int, *n)
                            .subsequence(2int, (*bseq).subsequence(pos@ - 2int, *n).len())
                            == (*bseq).subsequence(pos@, *n) };
                    proof_assert! { view(Mich::Leaf(v as u64)) == LMich::Leaf((v as u64)@) };
                    proof_assert! { step_parse_leaf_holds(*g + 1int, view_stack(stack@),
                        (*bseq).subsequence(pos@ - 2int, *n)) };
                    proof_assert! {
                        run(*g + 1int, Mode::Parse, view_stack(stack@), (*bseq).subsequence(pos@ - 2int, *n))
                            == run(*g, Mode::Deliver(Box::new(LMich::Leaf((v as u64)@))),
                                   view_stack(stack@), (*bseq).subsequence(pos@, *n)) };
                } else if tag == 1 {
                    // Pair: needs two children.
                    stack.push(Frame::PW0);
                    // stay in Parse (delivering is None)
                    proof_assert! { (*bseq).subsequence(pos@ - 1int, *n)[0int] == 1 };
                    proof_assert! { (*bseq).subsequence(pos@ - 1int, *n).tail() == (*bseq).subsequence(pos@, *n) };
                    proof_assert! { view_stack(stack@) == view_stack(stack@.subsequence(0int, stack@.len() - 1int))
                        .push_back(view_frame(stack@[stack@.len() - 1int])) };
                    proof_assert! { stack@[stack@.len() - 1int] == Frame::PW0 };
                    // Head stack is the popped stack; head pos is pos-1; head mode Parse.
                    proof_assert! { *hstack == stack@.subsequence(0int, stack@.len() - 1int) };
                    proof_assert! { *hpos == pos@ - 1int };
                    proof_assert! { *hmode == Mode::Parse };
                    proof_assert! { step_parse_pair_holds(*g + 1int, view_stack(*hstack),
                        (*bseq).subsequence(*hpos, *n)) };
                    proof_assert! {
                        run(*g + 1int, Mode::Parse, view_stack(*hstack), (*bseq).subsequence(*hpos, *n))
                            == run(*g, Mode::Parse, view_stack(stack@), (*bseq).subsequence(pos@, *n)) };
                    // Re-establish the loop invariant for this (Parse) branch.
                    proof_assert! {
                        run(*g, Mode::Parse, view_stack(stack@), (*bseq).subsequence(pos@, *n))
                            == run(2int * *n + 1int, Mode::Parse, Seq::empty(), *bseq) };
                } else {
                    return None;
                }
            }
            Some(v) => {
                // Deliver mode: apply pending frames. (Pre-step: Deliver(view(v)).)
                let pre = snapshot!(stack@);
                match stack.pop() {
                    None => {
                        // Empty stack: machine delivers (view v, remaining bytes).
                        proof_assert! { view_stack(stack@) == Seq::empty() };
                        proof_assert! { step_deliver_empty_holds(*g + 1int, view(v), (*bseq).subsequence(pos@, *n)) };
                        proof_assert! {
                            run(*g + 1int, Mode::Deliver(Box::new(view(v))), Seq::empty(),
                                (*bseq).subsequence(pos@, *n))
                                == Some((view(v), (*bseq).subsequence(pos@, *n))) };
                        // Bridge the linear loop fuel up to the capstone's rf(n+1):
                        // run(2n+1, ·) is Some here, so monotonicity transports it.
                        proof_assert! { rf_ge_linear_holds(*n + 1int) };
                        proof_assert! { rf(*n + 1int) >= 2int * (*n + 1int) + 2int };
                        proof_assert! { run(2int * *n + 1int, Mode::Parse, Seq::empty(), *bseq) != None };
                        proof_assert! { lemma_mono_run_holds(2int * *n + 1int, rf(*n + 1int),
                            Mode::Parse, Seq::empty(), *bseq) };
                        proof_assert! {
                            run(rf(*n + 1int), Mode::Parse, Seq::empty(), *bseq)
                                == run(2int * *n + 1int, Mode::Parse, Seq::empty(), *bseq) };
                        return Some((v, pos));
                    }
                    Some(Frame::PW0) => {
                        // Capture v's view before it is moved into the PW1 frame.
                        let vv = snapshot!(view(v));
                        // Pre-pop stack `*pre` viewed as popped.push_back(PW0).
                        proof_assert! { (*pre)[(*pre).len() - 1int] == Frame::PW0 };
                        proof_assert! { (*pre).subsequence(0int, (*pre).len() - 1int) == stack@ };
                        proof_assert! { view_stack(*pre) == view_stack(stack@).push_back(LFrame::PW0) };
                        stack.push(Frame::PW1(v));
                        proof_assert! { view_frame(stack@[stack@.len() - 1int]) == LFrame::PW1(Box::new(*vv)) };
                        proof_assert! { stack@.subsequence(0int, stack@.len() - 1int) == (*pre).subsequence(0int, (*pre).len() - 1int) };
                        proof_assert! {
                            view_stack(stack@) == view_stack(stack@.subsequence(0int, stack@.len() - 1int))
                                .push_back(LFrame::PW1(Box::new(*vv))) };
                        // run: Deliver(view v) onto PW0 -1-> Parse with PW1(view v).
                        // Base stack is the popped stack `pre[..len-1]` (== pre-push).
                        proof_assert! { step_deliver_pw0_holds(*g + 1int, *vv,
                            view_stack((*pre).subsequence(0int, (*pre).len() - 1int)),
                            (*bseq).subsequence(pos@, *n)) };
                        proof_assert! {
                            run(*g + 1int, Mode::Deliver(Box::new(*vv)), view_stack(*pre),
                                (*bseq).subsequence(pos@, *n))
                                == run(*g, Mode::Parse, view_stack(stack@), (*bseq).subsequence(pos@, *n)) };
                        // back to Parse for the right child
                    }
                    Some(Frame::PW1(left)) => {
                        let lv = snapshot!(view(left));
                        let vv = snapshot!(view(v));
                        // Pre-pop stack `*pre` viewed as popped.push_back(PW1(left)).
                        proof_assert! { view_frame((*pre)[(*pre).len() - 1int]) == LFrame::PW1(Box::new(*lv)) };
                        proof_assert! { (*pre).subsequence(0int, (*pre).len() - 1int) == stack@ };
                        proof_assert! { view_stack(*pre) == view_stack(stack@).push_back(LFrame::PW1(Box::new(*lv))) };
                        proof_assert! { view(Mich::Pair(Box::new(left), Box::new(v))) == LMich::Pair(Box::new(*lv), Box::new(*vv)) };
                        // run: Deliver(view v) onto PW1(view left) -1-> Deliver(Pair(view left, view v)).
                        // Base stack is the popped stack `stack@` (== pre[..len-1]).
                        proof_assert! { step_deliver_pw1_holds(*g + 1int, *lv, *vv, view_stack(stack@),
                            (*bseq).subsequence(pos@, *n)) };
                        proof_assert! {
                            run(*g + 1int, Mode::Deliver(Box::new(*vv)), view_stack(*pre),
                                (*bseq).subsequence(pos@, *n))
                                == run(*g, Mode::Deliver(Box::new(LMich::Pair(Box::new(*lv), Box::new(*vv)))),
                                       view_stack(stack@), (*bseq).subsequence(pos@, *n)) };
                        delivering = Some(Mich::Pair(Box::new(left), Box::new(v)));
                    }
                }
            }
        }
    }
}
