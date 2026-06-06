//! Grind batch **G4** — stack completion: `DIG n`, `DUG n`, `DROP n`.
//!
//! Pure stack *rearrangements* — values are never inspected or changed — so the
//! stack models as `Seq<TypedValue>` directly (no value model), and the proof is
//! a `Seq` index identity. `DIG`/`DUG` use `Vec::remove`/`insert` (both specced in
//! creusot-std, so **no `#[trusted]`**); `DROP n` is a verified pop loop.

use creusot_std::prelude::*;

pub enum TypedValue {
    Int(i64),
    Bool(bool),
    Unit,
    Pair(Box<TypedValue>, Box<TypedValue>),
}

pub enum Instr {
    Dig(usize),
    Dug(usize),
    Drop(usize),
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
    /// `DIG n`: bring the element at depth `n` (index `len-1-n`) to the top.
    #[requires(n@ < self@.len())]
    #[ensures((^self)@ == self@.subsequence(0, self@.len() - 1 - n@)
        .concat(self@.subsequence(self@.len() - n@, self@.len()))
        .push_back(self@[self@.len() - 1 - n@]))]
    fn dig(&mut self, n: usize) {
        let i = self.0.len() - 1 - n;
        let v = self.0.remove(i);
        self.0.push(v);
    }

    /// `DUG n`: send the top element down to depth `n` (index `len-1-n`).
    #[requires(n@ < self@.len())]
    #[ensures((^self)@ == self@.subsequence(0, self@.len() - 1 - n@)
        .push_back(self@[self@.len() - 1])
        .concat(self@.subsequence(self@.len() - 1 - n@, self@.len() - 1)))]
    fn dug(&mut self, n: usize) {
        let top = self.0.pop().unwrap();
        let i = self.0.len() - n;
        self.0.insert(i, top);
    }

    /// `DROP n`: remove the top `n` elements.
    #[requires(n@ <= self@.len())]
    #[ensures((^self)@ == self@.subsequence(0, self@.len() - n@))]
    fn drop_n(&mut self, n: usize) {
        let old = snapshot!(self@);
        let mut i: usize = 0;
        #[invariant(i@ <= n@)]
        #[invariant(self@ == old.subsequence(0, old.len() - i@))]
        while i < n {
            let _ = self.0.pop();
            i += 1;
        }
    }
}

// --- reference semantics over `Seq<TypedValue>` ----------------------------

#[logic]
pub fn step(i: Instr, s: Seq<TypedValue>) -> Seq<TypedValue> {
    pearlite! {
        match i {
            Instr::Dig(n) => s.subsequence(0, s.len() - 1 - n@)
                .concat(s.subsequence(s.len() - n@, s.len()))
                .push_back(s[s.len() - 1 - n@]),
            Instr::Dug(n) => s.subsequence(0, s.len() - 1 - n@)
                .push_back(s[s.len() - 1])
                .concat(s.subsequence(s.len() - 1 - n@, s.len() - 1)),
            Instr::Drop(n) => s.subsequence(0, s.len() - n@),
        }
    }
}

#[logic]
pub fn wf(i: Instr, s: Seq<TypedValue>) -> bool {
    pearlite! {
        match i {
            Instr::Dig(n) => n@ < s.len(),
            Instr::Dug(n) => n@ < s.len(),
            Instr::Drop(n) => n@ <= s.len(),
        }
    }
}

/// **G4 per-instruction correctness.**
#[requires(wf(*instr, self_@))]
#[ensures((^self_)@ == step(*instr, self_@))]
pub fn exec_one(self_: &mut Stack, instr: &Instr) {
    let old = snapshot!(self_@);
    match instr {
        Instr::Dig(n) => self_.dig(*n),
        Instr::Dug(n) => self_.dug(*n),
        Instr::Drop(n) => self_.drop_n(*n),
    }
    proof_assert!(self_@.ext_eq(step(*instr, *old)));
}
