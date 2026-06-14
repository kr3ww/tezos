//! Creusot spike — **Path C: `serve ≡ denote` for the value fragment, including
//! journaled crossings** (2026-06-15).
//!
//! The deep end of the success-path unification: a recursive **denotation**
//! `denote(ledger, burned, prog, fuel) -> (ledger', burned', applied?)` that
//! captures the *full* value semantics of `serve` — including the `CracValToMich`
//! journaled crossing's conditional **commit / revert** — proved **equivalent** to
//! a `serve` replica that runs the real journaling (`checkpoint`/`commit`/`revert`).
//! So `serve`'s value behaviour is pinned to a closed-form denotation: functional
//! effect *and* atomicity in one statement, for any program over the
//! `{Done, Fail, Transfer, Crossing}` value fragment with shared accounts.
//!
//! `serve` is the *literal* recurse-and-apply / journaled structure of
//! `nac-creusot-atom-spike`'s `serve` (validate → `transfer`/value-legs → recurse
//! → commit-or-revert); `denote` is its closed-form value denotation. The
//! `Seq<u64>` computed-value wall is crossed with the `Seq<Int>` ghost model
//! (`int_view` + `int_view_set`). (Tier B: `Vec<u64>` ledger + `u64` burned;
//! no `#[trusted]`. The receipt/write/EVM constructors of the full `Prog` are
//! omitted — they are no-ops on `(ledger, burned)`, addable as identity arms.)

use creusot_std::prelude::*;

pub struct W {
    pub ledger: Vec<u64>,
    pub burned: u64,
}

pub enum Outcome {
    Applied,
    Reverted,
}

/// `serve`'s `Prog` — now the **full** constructor set (the non-value ones write
/// to evm/mich/receipt state, projected out here, so they are identity on
/// `(ledger, burned)`).
pub enum Prog {
    Done,
    Fail,
    Transfer(usize, usize, u64, Box<Prog>),
    /// `CracValToMich(from, to, amt, dust, body, catch, k)` — value crossing.
    Crossing(usize, usize, u64, u64, Box<Prog>, bool, Box<Prog>),
    // --- constructors that don't touch (ledger, burned): identity arms ---
    /// `WriteEvm(x, k)` — writes EVM state (projected out): ledger-identity.
    WriteEvm(u64, Box<Prog>),
    /// `WriteMich(x, k)` — writes Michelson state (projected out): ledger-identity.
    WriteMich(u64, Box<Prog>),
    /// `EmitMich(x, k)` — emits a receipt (projected out): ledger-identity.
    EmitMich(u64, Box<Prog>),
    /// `FailMich(t)` — records a FAILED receipt and reverts: ledger-identity + Reverted.
    FailMich(u64),
    /// `CracToMich(body, catch, k)` — a journaled body-frame with **no value legs**
    /// (commit keeps the body's ledger effect; revert restores).
    CracToMich(Box<Prog>, bool, Box<Prog>),
}

#[logic(open)]
pub fn int_view(s: Seq<u64>) -> Seq<Int> {
    pearlite! { Seq::create(s.len(), |i: Int| s[i]@) }
}

#[logic(open)]
pub fn step_ok(s: Seq<Int>, from: Int, to: Int, amt: Int) -> bool {
    pearlite! {
        0 <= from && from < s.len() && 0 <= to && to < s.len()
            && from != to && s[from] >= amt && s[to] <= u64::MAX@ - amt
    }
}

#[logic(open)]
pub fn step(s: Seq<Int>, from: Int, to: Int, amt: Int) -> Seq<Int> {
    pearlite! { s.set(from, s[from] - amt).set(to, s[to] + amt) }
}

/// Crossing pre-validation (matches `serve`'s direct-`Reverted` check): bounds +
/// `from != to` + `dust <= amt`. (Invalid ⟹ `Reverted`, *no* catch.)
#[logic(open)]
pub fn xvalid(s: Seq<Int>, from: Int, to: Int, amt: Int, dust: Int) -> bool {
    pearlite! {
        0 <= from && from < s.len() && 0 <= to && to < s.len()
            && from != to && dust <= amt && amt >= 0
    }
}

/// Crossing funding (the `transfer` leg's guard). Underfunded ⟹ revert + catch.
/// (The dust-burn from `to` is always funded post-credit: `to+amt >= amt >= dust`.)
#[logic(open)]
pub fn xfunded(s: Seq<Int>, from: Int, to: Int, amt: Int) -> bool {
    pearlite! { s[from] >= amt && s[to] <= u64::MAX@ - amt }
}

/// The crossing's value-leg effect: `from −amt`, `to +(amt − dust)`.
#[logic(open)]
pub fn legs(s: Seq<Int>, from: Int, to: Int, amt: Int, dust: Int) -> Seq<Int> {
    pearlite! { s.set(from, s[from] - amt).set(to, s[to] + amt - dust) }
}

/// The closed-form value denotation of `serve`. Returns
/// `(ledger', burned', applied?)`. Structural recursion over `Prog`.
#[logic(open)]
pub fn denote(s: Seq<Int>, b: Int, p: Prog, fuel: Int) -> (Seq<Int>, Int, bool) {
    pearlite! {
        if fuel <= 0 {
            (s, b, false)
        } else {
            match p {
                Prog::Done => (s, b, true),
                Prog::Fail => (s, b, false),
                Prog::Transfer(from, to, amt, k) =>
                    if step_ok(s, from@, to@, amt@) {
                        denote(step(s, from@, to@, amt@), b, *k, fuel - 1)
                    } else {
                        (s, b, false)
                    },
                Prog::Crossing(from, to, amt, dust, body, catch, k) =>
                    if !xvalid(s, from@, to@, amt@, dust@) {
                        (s, b, false) // invalid: Reverted directly, no catch
                    } else if !xfunded(s, from@, to@, amt@) {
                        // underfunded: frame reverts (no-op), catch decides
                        if catch { denote(s, b, *k, fuel - 1) } else { (s, b, false) }
                    } else {
                        // valid + funded: value legs applied, then the body runs
                        let (s2, b2, ba) = denote(legs(s, from@, to@, amt@, dust@), b, *body, fuel - 1);
                        if ba && b2 + dust@ <= u64::MAX@ {
                            // commit: keep the post-body state, realize the dust
                            denote(s2, b2 + dust@, *k, fuel - 1)
                        } else {
                            // revert the whole frame; catch decides continuation
                            if catch { denote(s, b, *k, fuel - 1) } else { (s, b, false) }
                        }
                    },
                // ledger-identity constructors: recurse, (ledger, burned) unchanged
                Prog::WriteEvm(_, k) => denote(s, b, *k, fuel - 1),
                Prog::WriteMich(_, k) => denote(s, b, *k, fuel - 1),
                Prog::EmitMich(_, k) => denote(s, b, *k, fuel - 1),
                Prog::FailMich(_) => (s, b, false),
                Prog::CracToMich(body, catch, k) => {
                    // journaled body-frame, no value legs: commit keeps body state, revert restores
                    let (s2, b2, ba) = denote(s, b, *body, fuel - 1);
                    if ba {
                        denote(s2, b2, *k, fuel - 1)
                    } else {
                        if catch { denote(s, b, *k, fuel - 1) } else { (s, b, false) }
                    }
                },
            }
        }
    }
}

/// Bridge: `int_view` commutes with `.set`.
#[logic]
#[requires(0 <= i && i < s.len())]
#[ensures(int_view(s.set(i, v)) == int_view(s).set(i, v@))]
pub fn int_view_set(s: Seq<u64>, i: Int, v: u64) {
    proof_assert! { int_view(s.set(i, v)).ext_eq(int_view(s).set(i, v@)) };
}

impl W {
    /// One transfer: `from −amt`, `to +amt` (guarded). Post stated as a `step`.
    #[requires(from@ < self.ledger@.len() && to@ < self.ledger@.len() && from@ != to@)]
    #[ensures((^self).ledger@.len() == self.ledger@.len())]
    #[ensures((^self).burned == self.burned)]
    #[ensures(result == step_ok(int_view(self.ledger@), from@, to@, amt@))]
    #[ensures(result ==> int_view((^self).ledger@) == step(int_view(self.ledger@), from@, to@, amt@))]
    #[ensures(!result ==> int_view((^self).ledger@) == int_view(self.ledger@))]
    fn transfer(&mut self, from: usize, to: usize, amt: u64) -> bool {
        let a = self.ledger[from];
        let b = self.ledger[to];
        if a < amt || b > u64::MAX - amt {
            return false;
        }
        let s0 = snapshot! { self.ledger@ };
        self.ledger[from] = a - amt;
        let s1 = snapshot! { self.ledger@ };
        self.ledger[to] = b + amt;
        proof_assert! { int_view_set(*s0, from@, a - amt); true };
        proof_assert! { int_view_set(*s1, to@, b + amt); true };
        true
    }
}

/// Element-wise snapshot copy (the `checkpoint`/`revert` primitive — no `clone` axiom).
#[ensures(result@ == v@)]
fn copy(v: &[u64]) -> Vec<u64> {
    let mut out: Vec<u64> = Vec::new();
    let mut k = 0;
    #[invariant(out@.len() == k@)]
    #[invariant(k@ <= v@.len())]
    #[invariant(forall<j: Int> 0 <= j && j < k@ ==> out@[j] == v@[j])]
    while k < v.len() {
        out.push(v[k]);
        k += 1;
    }
    out
}

impl W {
    /// Burn `dust` from `to` (the crossing's dust leg). Funded by precondition
    /// (post-credit `to` always holds `>= dust`). Post stated as an `int_view` set.
    #[requires(to@ < self.ledger@.len())]
    #[requires(self.ledger@[to@]@ >= dust@)]
    #[ensures((^self).ledger@.len() == self.ledger@.len())]
    #[ensures((^self).burned == self.burned)]
    #[ensures(int_view((^self).ledger@)
              == int_view(self.ledger@).set(to@, self.ledger@[to@]@ - dust@))]
    fn burn(&mut self, to: usize, dust: u64) {
        let a = self.ledger[to];
        let s0 = snapshot! { self.ledger@ };
        self.ledger[to] = a - dust; // a >= dust by precondition
        proof_assert! { int_view_set(*s0, to@, a - dust); true };
    }
}

/// **`serve ≡ denote`** — the literal journaling `serve` replica (validate →
/// `transfer`/burn legs → recurse → `commit`-or-`revert`) is proved to compute
/// exactly the closed-form value denotation `denote`, for any program over the
/// value fragment.
#[variant(fuel@)]
#[ensures((^w).ledger@.len() == w.ledger@.len())]
#[ensures(int_view((^w).ledger@) == (denote(int_view(w.ledger@), w.burned@, *p, fuel@)).0)]
#[ensures((^w).burned@ == (denote(int_view(w.ledger@), w.burned@, *p, fuel@)).1)]
#[ensures((match result { Outcome::Applied => true, _ => false })
          == (denote(int_view(w.ledger@), w.burned@, *p, fuel@)).2)]
pub fn serve(w: &mut W, p: &Prog, fuel: u64) -> Outcome {
    if fuel == 0 {
        return Outcome::Reverted;
    }
    match p {
        Prog::Done => Outcome::Applied,
        Prog::Fail => Outcome::Reverted,
        Prog::Transfer(from, to, amt, k) => {
            if *from >= w.ledger.len() || *to >= w.ledger.len() || *from == *to {
                return Outcome::Reverted;
            }
            if !w.transfer(*from, *to, *amt) {
                return Outcome::Reverted;
            }
            serve(w, k, fuel - 1)
        }
        Prog::Crossing(from, to, amt, dust, body, catch, k) => {
            let pre_iv = snapshot! { int_view(w.ledger@) }; // crossing-entry view (denote's `s`)
            if *from >= w.ledger.len() || *to >= w.ledger.len() || *from == *to || *dust > *amt {
                return Outcome::Reverted; // invalid: direct Reverted, no catch
            }
            let snap = copy(&w.ledger); // checkpoint (snap@ == entry ledger@)
            let b0 = w.burned;
            let ok1 = w.transfer(*from, *to, *amt);
            if !ok1 {
                w.ledger = copy(&snap); // underfunded: revert (no-op), catch decides
                proof_assert! { int_view(w.ledger@).ext_eq(*pre_iv) };
                return if *catch { serve(w, k, fuel - 1) } else { Outcome::Reverted };
            }
            // value legs done: int_view == step(pre).set(to, ...) collapses to legs(pre)
            w.burn(*to, *dust); // dust leg (funded post-credit)
            proof_assert! { int_view(w.ledger@).ext_eq(legs(*pre_iv, from@, to@, amt@, dust@)) };
            let r = serve(w, body, fuel - 1);
            match r {
                Outcome::Applied => {
                    if w.burned <= u64::MAX - *dust {
                        w.burned = w.burned + *dust; // commit: keep state, realize dust
                        serve(w, k, fuel - 1)
                    } else {
                        w.ledger = copy(&snap);
                        w.burned = b0;
                        proof_assert! { int_view(w.ledger@).ext_eq(*pre_iv) };
                        if *catch { serve(w, k, fuel - 1) } else { Outcome::Reverted }
                    }
                }
                Outcome::Reverted => {
                    w.ledger = copy(&snap); // body failed: whole frame reverts
                    w.burned = b0;
                    proof_assert! { int_view(w.ledger@).ext_eq(*pre_iv) };
                    if *catch { serve(w, k, fuel - 1) } else { Outcome::Reverted }
                }
            }
        }
        // ledger-identity constructors (the write payloads affect projected-out state)
        Prog::WriteEvm(_, k) => serve(w, k, fuel - 1),
        Prog::WriteMich(_, k) => serve(w, k, fuel - 1),
        Prog::EmitMich(_, k) => serve(w, k, fuel - 1),
        Prog::FailMich(_) => Outcome::Reverted,
        Prog::CracToMich(body, catch, k) => {
            let pre_iv = snapshot! { int_view(w.ledger@) };
            let snap = copy(&w.ledger); // checkpoint
            let b0 = w.burned;
            let r = serve(w, body, fuel - 1);
            match r {
                Outcome::Applied => serve(w, k, fuel - 1), // commit: keep body's ledger effect
                Outcome::Reverted => {
                    w.ledger = copy(&snap);
                    w.burned = b0;
                    proof_assert! { int_view(w.ledger@).ext_eq(*pre_iv) };
                    if *catch { serve(w, k, fuel - 1) } else { Outcome::Reverted }
                }
            }
        }
    }
}
