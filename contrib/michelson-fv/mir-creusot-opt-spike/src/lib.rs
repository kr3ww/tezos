//! Creusot spike — a **non-trivial generic metatheorem**, and the template for
//! "harder cases": optimisation correctness in an *arbitrary context*.
//!
//! We prove the constant-folding peephole `PUSH a ; PUSH b ; ADD  ≡  PUSH (a+b)`
//! holds **inside any surrounding program and from any initial stack** — a
//! ∀-program, ∀-stack property. It rests on a **composition lemma** for the
//! denotational semantics, proved by *induction* — and induction in Creusot is
//! encoded as a **recursive lemma function** (`#[variant]` = the decreasing
//! measure, the recursive call = the induction hypothesis). That pattern is how
//! the harder, unbounded cases are handled.

use creusot_std::prelude::*;

pub enum Instr {
    Push(i64),
    Add,
}

/// Denotational reference semantics (pure): fold a program over a model stack.
#[logic]
#[variant(prog.len())]
pub fn denote(prog: Seq<Instr>, stk: Seq<Int>) -> Seq<Int> {
    pearlite! {
        if prog.len() == 0 {
            stk
        } else {
            let stk2 = match prog[0] {
                Instr::Push(n) => stk.push_back(n@),
                Instr::Add =>
                    if stk.len() >= 2 {
                        stk.subsequence(0, stk.len() - 2)
                           .push_back(stk[stk.len() - 1] + stk[stk.len() - 2])
                    } else {
                        stk
                    },
            };
            denote(prog.subsequence(1, prog.len()), stk2)
        }
    }
}

/// **Composition lemma** (the inductive metatheorem): running `p` then `q` is the
/// same as running `p ++ q`. `∀ p q s`. Proof: induction on `p` — the recursive
/// call IS the induction hypothesis; the `ext_eq` hints discharge the
/// `concat`/`subsequence` head-tail facts SMT won't find alone.
#[logic]
#[variant(p.len())]
#[ensures(denote(p.concat(q), s) == denote(q, denote(p, s)))]
pub fn denote_compose(p: Seq<Instr>, q: Seq<Instr>, s: Seq<Int>) {
    pearlite! {
        if p.len() == 0 {
            // p.concat(q) == q, and denote(p, s) == s
            proof_assert!(p.concat(q).ext_eq(q));
        } else {
            // head/tail of the concatenation
            proof_assert!(p.concat(q)[0] == p[0]);
            proof_assert!(
                p.concat(q).subsequence(1, p.len() + q.len())
                    == p.subsequence(1, p.len()).concat(q));
            // induction hypothesis on the tail, with the stepped stack
            let s2 = denote(Seq::singleton(p[0]), s);
            denote_compose(p.subsequence(1, p.len()), q, s2);
        }
    }
}

/// **Peephole correctness in an arbitrary context** (∀ a b c rest s, with
/// `c == a + b`): folding `PUSH a ; PUSH b ; ADD` to `PUSH c` preserves the
/// denotation of the whole program. Proof: reduce both sides through the same
/// suffix `rest` via the composition lemma, then the two 3-step / 1-step heads
/// denote to the same stack.
#[logic]
#[requires(c@ == a@ + b@)]
#[ensures(
    denote(Seq::singleton(Instr::Push(a))
              .push_back(Instr::Push(b))
              .push_back(Instr::Add)
              .concat(rest), s)
    == denote(Seq::singleton(Instr::Push(c)).concat(rest), s))]
pub fn peephole_correct(a: i64, b: i64, c: i64, rest: Seq<Instr>, s: Seq<Int>) {
    pearlite! {
        let triple = Seq::singleton(Instr::Push(a))
            .push_back(Instr::Push(b))
            .push_back(Instr::Add);
        let folded = Seq::singleton(Instr::Push(c));
        // peel the common suffix `rest` off both sides
        denote_compose(triple, rest, s);
        denote_compose(folded, rest, s);

        // Unfold `denote` on the concrete head, one instruction at a time
        // (SMT won't unfold a recursive logic fn on its own).
        let pair = Seq::singleton(Instr::Push(b)).push_back(Instr::Add);
        let single_add = Seq::singleton(Instr::Add);
        // structure of the built sequences
        proof_assert!(triple[0] == Instr::Push(a));
        proof_assert!(triple.subsequence(1, 3).ext_eq(pair));
        proof_assert!(pair[0] == Instr::Push(b));
        proof_assert!(pair.subsequence(1, 2).ext_eq(single_add));
        // step PUSH a, then PUSH b, then ADD
        proof_assert!(denote(triple, s) == denote(pair, s.push_back(a@)));
        proof_assert!(
            denote(pair, s.push_back(a@))
                == denote(single_add, s.push_back(a@).push_back(b@)));
        proof_assert!(
            s.push_back(a@).push_back(b@).subsequence(0, s.len()).ext_eq(s));
        proof_assert!(
            denote(single_add, s.push_back(a@).push_back(b@)) == s.push_back(a@ + b@));
        proof_assert!(denote(triple, s) == s.push_back(a@ + b@));
        proof_assert!(denote(folded, s) == s.push_back(c@));
        // the heads denote to the same stack: both push a+b == c
        proof_assert!(denote(triple, s) == denote(folded, s));
    }
}
