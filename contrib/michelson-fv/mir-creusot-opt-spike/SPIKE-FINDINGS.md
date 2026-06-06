# Creusot spike — a non-trivial generic metatheorem (+ how harder cases scale)

**Date:** 2026-06-02
**Question:** (1) can we prove a non-trivial **∀-program** property (not just
concrete programs)? (2) how do the *harder* cases scale in Creusot?

**Verdict:** yes — `Proved (3 files) ✔`. We prove **optimisation correctness in
an arbitrary context**: the constant-folding peephole
`PUSH a ; PUSH b ; ADD  ≡  PUSH (a+b)` preserves the denotation **for every
surrounding program and every initial stack** (`∀ a b c rest s, c == a+b`). It
rests on a **composition lemma proved by induction**. 113 lines, 26 spec/proof.

## What was proven
- `denote` — the denotational reference semantics (pure fold).
- `denote_compose` — `denote(p ++ q, s) == denote(q, denote(p, s))`, `∀ p q s`.
  **The inductive metatheorem.** Proved *first try*.
- `peephole_correct` — the ∀-context optimisation correctness, via the
  composition lemma + an explicit unfold of the 3-instruction head.

## The technique — induction in an SMT tool

SMT does not do induction. In Creusot you encode it as a **recursive lemma
function**:
```rust
#[logic] #[variant(p.len())]                 // <- the decreasing measure
#[ensures(denote(p.concat(q), s) == denote(q, denote(p, s)))]
fn denote_compose(p: Seq<Instr>, q: Seq<Instr>, s: Seq<Int>) {
    if p.len() == 0 { /* base case */ }
    else {
        ...hints...
        denote_compose(p.subsequence(1, p.len()), q, s2);   // <- the IH
    }
}
```
The recursive call **is** the induction hypothesis (its `#[ensures]` becomes
available); `#[variant]` proves the induction terminates. SMT discharges each
step. The only manual work is **hints**: `proof_assert!(a.ext_eq(b))` for the
`Seq` `concat`/`subsequence` facts, and explicit one-step **unfolds** of the
recursive `denote` on concrete heads (SMT won't unfold a recursive logic fn by
itself). This spike needed 14 such `proof_assert!`s.

## How the *harder* cases scale (the real question)

This generalises directly; the cost is bounded and the pattern is reusable:

1. **Unbounded recursion (EXEC/lambdas, MAP/ITER in MIR).** Same recipe: a
   recursive `#[logic]` lemma with a `#[variant]` measure. When there is no
   structural measure (the interpreter terminates by *gas*, not structure),
   thread **gas/fuel as the variant** — exactly the `-use-fuel` move on the
   Aeneas side. So both routes pay the same "non-structural termination" cost.
2. **SMT can't close a goal.** This is the key escape hatch: Creusot can emit the
   stubborn obligation to **Coq** (or Why3 interactive / other backends) instead
   of SMT. So a hard metatheorem is *not* all-or-nothing — the easy 95% goes to
   Z3, the inductive core can go to Coq. (This is the "discharge critical lemmas
   to Coq" the PDF mentioned.)
3. **Big quantified invariants / triggers.** The practical SMT pain. Mitigations,
   all used or available here: split into lemma functions, `proof_assert!`
   stepping hints, race multiple provers (alt-ergo/z3/cvc5/cvc4), raise per-goal
   time/depth. Reproducible once tuned (recorded in `why3find.json`).
4. **Aliased mutable state (`Rc<RefCell>`, the PDF's "branch 2").** The genuine
   wall for *both* SMT and extraction: prophecies cover scoped `&mut`, but truly
   shared observable mutation needs ghost/separation reasoning (Creusot ghost
   state, or fall back to Iris/RefinedRust). For MIR this does not arise on the
   value path (immutable values, `make_mut` COW), so it stays out of scope.
5. **Scale of the spec.** The denotational reference for *full* Michelson is the
   real bulk — same irreducible cost in any tool (Mi-Cho-Coq is exactly that
   artifact). What this spike shows is that *given* the reference, the
   correctness metatheorems are tractable.

## Takeaway

Generic ∀-program metatheorems are provable in Creusot — optimisation
correctness here, and the same shape covers refinement-vs-reference, type
soundness, conservation. The induction is encoded as recursive lemma functions
(bounded manual hints), and the escape hatch for the genuinely hard goals is
**discharging to Coq** — so you keep SMT automation for the bulk and pay the
interactive cost only where it is unavoidable.

## Reproduce
```bash
cd contrib/mir-creusot-opt-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (3 files) ✔
```
