//! NAC A8* glue — the three-half frame composition in PROD'S EXACT
//! ORDER restores all three state spaces jointly.
//!
//! prod (`revm-etherlink/src/journal.rs:319-349`) composes every frame
//! operation over three independent halves:
//!  - open  (`:320-324`): michelson `push_external_checkpoint`, layered
//!    `checkpoint`, inner `checkpoint` — michelson FIRST;
//!  - commit (`:327-333`): layered, inner, then michelson `commit_frame`
//!    — michelson LAST;
//!  - revert (`:336-349`): layered, inner, then michelson `revert_frame`
//!    — michelson LAST (its error path is A15, out of scope here).
//! Each half's own discipline is proven elsewhere (michelson = the atom
//! spike twin; layered = the withdrawal spike; inner = the evmj spike).
//! This spike abstracts each half to its PROVEN CONTRACT SHAPE
//! (capture/restore/discard over a private state space) and
//! machine-checks the joint restoration under prod's asymmetric
//! open/close order — closing the "glue composition order" residue of
//! A8\* up to the halves' state-space disjointness (review-grounded:
//! michelson durable subtree vs revm EvmState vs layered side queues).
#![cfg_attr(not(creusot), allow(unused))]
#![recursion_limit = "256"]
use creusot_std::logic::{Int, Seq};
use creusot_std::prelude::*;

/// Contractual copy of a u64 vector (derive-free, like `clone_bytes`).
#[check(terminates)]
#[ensures(result@ == v@)]
pub fn copy_u64s(v: &Vec<u64>) -> Vec<u64> {
    let mut out: Vec<u64> = Vec::new();
    let mut i: usize = 0;
    #[variant(v@.len() - i@)]
    #[invariant(i@ <= v@.len())]
    #[invariant(out@.len() == i@)]
    #[invariant(forall<j: Int> 0 <= j && j < i@ ==> out@[j] == v@[j])]
    while i < v.len() {
        out.push(v[i]);
        i += 1;
    }
    proof_assert!(out@.ext_eq(v@));
    out
}

/// One HALF, abstracted to its proven contract shape: a private state
/// space and a LIFO capture stack. (The michelson twin, the layered
/// state and the evmj journal each SATISFY these contracts — proven in
/// their own spikes; here the shape is the interface.)
pub struct Half {
    pub state: Vec<u64>,
    pub snaps: Vec<Vec<u64>>,
}

impl Half {
    /// Capture: push a copy of the state — mutates nothing else.
    #[check(terminates)]
    #[ensures((^self).state@ == self.state@)]
    #[ensures((^self).snaps@.len() == self.snaps@.len() + 1)]
    #[ensures(forall<i: Int> 0 <= i && i < self.snaps@.len()
              ==> (^self).snaps@[i]@ == self.snaps@[i]@)]
    #[ensures((^self).snaps@[self.snaps@.len()]@ == self.state@)]
    pub fn open(&mut self) {
        let c = copy_u64s(&self.state);
        self.snaps.push(c);
    }

    /// Commit: discard the newest capture, keep the state.
    #[check(terminates)]
    #[requires(self.snaps@.len() > 0)]
    #[ensures((^self).state@ == self.state@)]
    #[ensures((^self).snaps@.len() == self.snaps@.len() - 1)]
    #[ensures(forall<i: Int> 0 <= i && i < (^self).snaps@.len()
              ==> (^self).snaps@[i]@ == self.snaps@[i]@)]
    pub fn commit(&mut self) {
        let _ = self.snaps.pop();
    }

    /// Revert: restore the newest capture.
    #[check(terminates)]
    #[requires(self.snaps@.len() > 0)]
    #[ensures((^self).state@ == self.snaps@[self.snaps@.len() - 1]@)]
    #[ensures((^self).snaps@.len() == self.snaps@.len() - 1)]
    #[ensures(forall<i: Int> 0 <= i && i < (^self).snaps@.len()
              ==> (^self).snaps@[i]@ == self.snaps@[i]@)]
    pub fn revert(&mut self) {
        match self.snaps.pop() {
            Some(s) => self.state = s,
            None => (),
        }
    }

    /// A write into this half's private space.
    #[check(terminates)]
    #[requires(slot@ < self.state@.len())]
    #[ensures((^self).state@ == self.state@.set(slot@, v))]
    #[ensures((^self).snaps@.len() == self.snaps@.len())]
    #[ensures(forall<i: Int> 0 <= i && i < self.snaps@.len()
              ==> (^self).snaps@[i]@ == self.snaps@[i]@)]
    pub fn write(&mut self, slot: usize, v: u64) {
        self.state[slot] = v;
    }
}

/// The composed journal: michelson (m), layered (l), inner (e) — three
/// DISJOINT state spaces (review-grounded; each half only sees its
/// own).
pub struct Glue {
    pub m: Half,
    pub l: Half,
    pub e: Half,
}

/// All three capture stacks aligned (prod opens/closes them together).
#[logic]
pub fn aligned(g: Glue) -> bool {
    pearlite! {
        g.m.snaps@.len() == g.l.snaps@.len()
        && g.l.snaps@.len() == g.e.snaps@.len()
    }
}

impl Glue {
    /// Frame open, prod order (`journal.rs:320-324`): michelson FIRST.
    #[check(terminates)]
    #[requires(aligned(*self))]
    #[ensures(aligned(^self))]
    #[ensures((^self).m.snaps@.len() == self.m.snaps@.len() + 1)]
    #[ensures((^self).m.state@ == self.m.state@
              && (^self).l.state@ == self.l.state@
              && (^self).e.state@ == self.e.state@)]
    #[ensures((^self).m.snaps@[self.m.snaps@.len()]@ == self.m.state@
              && (^self).l.snaps@[self.l.snaps@.len()]@ == self.l.state@
              && (^self).e.snaps@[self.e.snaps@.len()]@ == self.e.state@)]
    #[ensures(forall<i: Int> 0 <= i && i < self.m.snaps@.len()
              ==> (^self).m.snaps@[i]@ == self.m.snaps@[i]@
                  && (^self).l.snaps@[i]@ == self.l.snaps@[i]@
                  && (^self).e.snaps@[i]@ == self.e.snaps@[i]@)]
    pub fn open(&mut self) {
        self.m.open();
        self.l.open();
        self.e.open();
    }

    /// Frame close, success, prod order (`journal.rs:327-333`):
    /// layered, inner, michelson LAST.
    #[check(terminates)]
    #[requires(aligned(*self))]
    #[requires(self.m.snaps@.len() > 0)]
    #[ensures(aligned(^self))]
    #[ensures((^self).m.snaps@.len() == self.m.snaps@.len() - 1)]
    #[ensures((^self).m.state@ == self.m.state@
              && (^self).l.state@ == self.l.state@
              && (^self).e.state@ == self.e.state@)]
    #[ensures(forall<i: Int> 0 <= i && i < (^self).m.snaps@.len()
              ==> (^self).m.snaps@[i]@ == self.m.snaps@[i]@
                  && (^self).l.snaps@[i]@ == self.l.snaps@[i]@
                  && (^self).e.snaps@[i]@ == self.e.snaps@[i]@)]
    pub fn commit(&mut self) {
        self.l.commit();
        self.e.commit();
        self.m.commit();
    }

    /// Frame close, failure, prod order (`journal.rs:336-349`):
    /// layered, inner, michelson LAST. (The michelson error path is
    /// deferred in prod — A15; modeled here as the success path.)
    #[check(terminates)]
    #[requires(aligned(*self))]
    #[requires(self.m.snaps@.len() > 0)]
    #[ensures(aligned(^self))]
    #[ensures((^self).m.snaps@.len() == self.m.snaps@.len() - 1)]
    #[ensures((^self).m.state@ == self.m.snaps@[self.m.snaps@.len() - 1]@
              && (^self).l.state@ == self.l.snaps@[self.l.snaps@.len() - 1]@
              && (^self).e.state@ == self.e.snaps@[self.e.snaps@.len() - 1]@)]
    #[ensures(forall<i: Int> 0 <= i && i < (^self).m.snaps@.len()
              ==> (^self).m.snaps@[i]@ == self.m.snaps@[i]@
                  && (^self).l.snaps@[i]@ == self.l.snaps@[i]@
                  && (^self).e.snaps@[i]@ == self.e.snaps@[i]@)]
    pub fn revert(&mut self) {
        self.l.revert();
        self.e.revert();
        self.m.revert();
    }
}

/// Programs over the composed journal: writes target ONE half each
/// (the disjointness made syntactic), frames compose all three.
pub enum ProgG {
    Done,
    Fail,
    WriteM(usize, u64, Box<ProgG>),
    WriteL(usize, u64, Box<ProgG>),
    WriteE(usize, u64, Box<ProgG>),
    Frame(Box<ProgG>, bool, Box<ProgG>),
}

pub enum OutG {
    Ok,
    Rev,
}

#[check(terminates)]
#[ensures(result@ == h.state@.len())]
pub fn half_len(h: &Half) -> usize {
    h.state.len()
}

/// The composed dispatch loop: the joint capital — each half's newest
/// captures and all three state lengths are preserved; a caught
/// failing frame restores ALL THREE states at once.
#[check(terminates)]
#[variant(fuel@)]
#[requires(aligned(*g))]
#[ensures(aligned(^g))]
#[ensures((^g).m.snaps@.len() == g.m.snaps@.len())]
#[ensures(forall<i: Int> 0 <= i && i < g.m.snaps@.len()
          ==> (^g).m.snaps@[i]@ == g.m.snaps@[i]@
              && (^g).l.snaps@[i]@ == g.l.snaps@[i]@
              && (^g).e.snaps@[i]@ == g.e.snaps@[i]@)]
#[ensures((^g).m.state@.len() == g.m.state@.len()
          && (^g).l.state@.len() == g.l.state@.len()
          && (^g).e.state@.len() == g.e.state@.len())]
pub fn serve_g(g: &mut Glue, p: &ProgG, fuel: u64) -> OutG {
    if fuel == 0 {
        return OutG::Rev;
    }
    match p {
        ProgG::Done => OutG::Ok,
        ProgG::Fail => OutG::Rev,
        ProgG::WriteM(slot, v, k) => {
            if *slot >= half_len(&g.m) {
                return OutG::Rev;
            }
            g.m.write(*slot, *v);
            serve_g(g, k, fuel - 1)
        }
        ProgG::WriteL(slot, v, k) => {
            if *slot >= half_len(&g.l) {
                return OutG::Rev;
            }
            g.l.write(*slot, *v);
            serve_g(g, k, fuel - 1)
        }
        ProgG::WriteE(slot, v, k) => {
            if *slot >= half_len(&g.e) {
                return OutG::Rev;
            }
            g.e.write(*slot, *v);
            serve_g(g, k, fuel - 1)
        }
        ProgG::Frame(body, catch, k) => {
            let sm = snapshot!(g.m.state@);
            let sl = snapshot!(g.l.state@);
            let se = snapshot!(g.e.state@);
            let n0 = snapshot!(g.m.snaps@.len());
            g.open();
            let r = serve_g(g, body, fuel - 1);
            proof_assert!(g.m.snaps@[*n0]@ == *sm
                          && g.l.snaps@[*n0]@ == *sl
                          && g.e.snaps@[*n0]@ == *se);
            match r {
                OutG::Ok => {
                    g.commit();
                    serve_g(g, k, fuel - 1)
                }
                OutG::Rev => {
                    g.revert();
                    proof_assert!(g.m.state@ == *sm
                                  && g.l.state@ == *sl
                                  && g.e.state@ == *se);
                    if *catch {
                        serve_g(g, k, fuel - 1)
                    } else {
                        OutG::Rev
                    }
                }
            }
        }
    }
}

/// **A8\*-glue** — prod's three-half frame composition, in prod's exact
/// asymmetric order (michelson opens first and closes last), restores
/// ALL THREE state spaces jointly on a caught failure — for any body
/// program, any state, any fuel. With each half's own discipline proven
/// in its spike, the glue residue of A8\* reduces to the halves'
/// state-space disjointness (review).
#[check(terminates)]
#[requires(aligned(*g))]
#[ensures(aligned(^g))]
#[ensures(match result {
    OutG::Rev =>
        (^g).m.state@ == g.m.state@
        && (^g).l.state@ == g.l.state@
        && (^g).e.state@ == g.e.state@,
    OutG::Ok => true,
})]
#[ensures((^g).m.snaps@.len() == g.m.snaps@.len())]
pub fn theorem_a8_glue_joint_restore(g: &mut Glue, body: &ProgG, fuel: u64) -> OutG {
    let sm = snapshot!(g.m.state@);
    let sl = snapshot!(g.l.state@);
    let se = snapshot!(g.e.state@);
    g.open();
    let r = serve_g(g, body, fuel);
    match r {
        OutG::Ok => {
            g.commit();
            OutG::Ok
        }
        OutG::Rev => {
            g.revert();
            proof_assert!(g.m.state@ == *sm && g.l.state@ == *sl && g.e.state@ == *se);
            OutG::Rev
        }
    }
}
