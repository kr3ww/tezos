//! Creusot spike — **NAC-SLOT: dispatch-slot discipline**.
//!
//! First NAC proof (M0 exit criterion of `docs/nac-creusot-spec.md` § 6 in the
//! tezos-x repo). Verifies the `%collect_result` dispatch-slot machinery of
//! `MichelsonJournal`: a strict stack of write-once cells.
//!
//! **Source of recopy** (fidelity Axis 2): `etherlink/kernel_latest/
//! tezosx-journal/src/michelson_journal.rs:309-348` at commit `968266fcd8`.
//! Audited patches vs the production bodies (documented in SPIKE-FINDINGS.md):
//!   P1. `?` / `ok_or` desugaring replaced by explicit `match` (the `Try`
//!       desugaring is not handled by this Creusot version; behaviour-equal).
//!   P2. `last_mut()` replaced by a length check + `IndexMut` (no creusot-std
//!       contract for `last_mut`; behaviour-equal by `last_mut`'s definition).
//! The struct is narrowed to the one field these methods touch
//! (`dispatch_result_slots`); the other `MichelsonJournal` fields are not read
//! nor written by the slot methods (checked by review at the pinned commit).
//!
//! **Spec proven** (NAC-SLOT, tezos-x `docs/nac-creusot-spec.md` § 4.2):
//!   - `push_dispatch_slot` appends exactly one empty slot.
//!   - `set_dispatch_result`:  Err(NoSlot)     ⟺ the stack is empty;
//!                             Err(AlreadySet) ⟺ the top slot holds a payload;
//!                             Ok(())          ⟹ exactly the top slot becomes
//!                             `Some(bytes)`, everything below is untouched.
//!     On every `Err` the journal is unchanged.
//!   - `take_dispatch_result` pops exactly the top slot and returns it;
//!     `Err(NoSlot)` ⟺ empty, and then unchanged.
//!   - LIFO round-trip lemma: push; set(b); take  returns `Some(b)` and
//!     restores the journal — the once-per-dispatch story end to end.

use creusot_std::prelude::*;

/// Error returned by [`DispatchSlots::set_dispatch_result`].
/// Verbatim from `michelson_journal.rs:59-65` (minus the derives and the
/// `Display`/`Error` impls, which carry no semantics — Pearlite `==` is
/// logical equality and needs no `PartialEq`).
pub enum DispatchSlotError {
    /// No dispatch slot is open — there is nothing to write to.
    NoSlot,
    /// The current dispatch slot already holds a result
    /// (once-per-dispatch invariant).
    AlreadySet,
}

/// The dispatch-slot sub-state of `MichelsonJournal`
/// (`michelson_journal.rs:101`).
pub struct DispatchSlots {
    /// `pub` here (private in prod): Creusot requires fields mentioned in
    /// public contracts to be at least as visible as the function. Spec-level
    /// delta only — no behaviour change.
    pub dispatch_result_slots: Vec<Option<Vec<u8>>>,
}

impl DispatchSlots {
    #[check(terminates)]
    #[ensures(result.dispatch_result_slots@.len() == 0)]
    pub fn new() -> Self {
        DispatchSlots {
            dispatch_result_slots: Vec::new(),
        }
    }

    /// Open a fresh dispatch slot for the current `serve` invocation.
    /// Body verbatim from `michelson_journal.rs:309-311`.
    #[check(terminates)]
    #[ensures((^self).dispatch_result_slots@
              == self.dispatch_result_slots@.push_back(None))]
    pub fn push_dispatch_slot(&mut self) {
        self.dispatch_result_slots.push(None);
    }

    /// Deposit the `%collect_result` payload on the topmost dispatch slot.
    /// Body from `michelson_journal.rs:320-333`, patch P1 (`ok_or`/`?` →
    /// explicit `match`).
    #[check(terminates)]
    // Error cases are an iff, and leave the journal untouched.
    #[ensures((result == Err(DispatchSlotError::NoSlot))
              == (self.dispatch_result_slots@.len() == 0))]
    #[ensures((result == Err(DispatchSlotError::AlreadySet))
              == (self.dispatch_result_slots@.len() > 0
                  && self.dispatch_result_slots@[self.dispatch_result_slots@.len() - 1] != None))]
    #[ensures(result != Ok(())
              ==> (^self).dispatch_result_slots@ == self.dispatch_result_slots@)]
    // Success: exactly the top slot becomes Some(bytes); the rest is untouched.
    #[ensures(result == Ok(())
              ==> (^self).dispatch_result_slots@.len() == self.dispatch_result_slots@.len()
                  && (^self).dispatch_result_slots@[self.dispatch_result_slots@.len() - 1]
                     == Some(bytes)
                  && forall<i: Int> 0 <= i && i < self.dispatch_result_slots@.len() - 1
                     ==> (^self).dispatch_result_slots@[i] == self.dispatch_result_slots@[i])]
    pub fn set_dispatch_result(
        &mut self,
        bytes: Vec<u8>,
    ) -> Result<(), DispatchSlotError> {
        // Patch P2: `last_mut()` (no creusot-std contract) → length check +
        // index. Behaviour-equal: `last_mut` is exactly "index len-1 if any".
        let n = self.dispatch_result_slots.len();
        if n == 0 {
            return Err(DispatchSlotError::NoSlot);
        }
        let top = &mut self.dispatch_result_slots[n - 1];
        if top.is_some() {
            return Err(DispatchSlotError::AlreadySet);
        }
        *top = Some(bytes);
        Ok(())
    }

    /// Pop the topmost dispatch slot and return whatever was deposited.
    /// Body from `michelson_journal.rs:344-348`, patch P1 (`ok_or` →
    /// explicit `match`).
    #[check(terminates)]
    #[ensures((result == Err(DispatchSlotError::NoSlot))
              == (self.dispatch_result_slots@.len() == 0))]
    #[ensures(self.dispatch_result_slots@.len() == 0
              ==> (^self).dispatch_result_slots@ == self.dispatch_result_slots@)]
    #[ensures(self.dispatch_result_slots@.len() > 0
              ==> result == Ok(self.dispatch_result_slots@[self.dispatch_result_slots@.len() - 1])
                  && (^self).dispatch_result_slots@
                     == self.dispatch_result_slots@.subsequence(0, self.dispatch_result_slots@.len() - 1))]
    pub fn take_dispatch_result(
        &mut self,
    ) -> Result<Option<Vec<u8>>, DispatchSlotError> {
        match self.dispatch_result_slots.pop() {
            Some(slot) => Ok(slot),
            None => Err(DispatchSlotError::NoSlot),
        }
    }
}

/// LIFO round-trip lemma (executable, proven from the contracts above):
/// one full dispatch — open a slot, deposit once, drain — returns exactly
/// the deposited payload and restores the slot stack, whatever its prior
/// content. This is the once-per-dispatch story of `TezosRuntime::serve`.
#[check(terminates)]
#[ensures(match result {
    Some(out) => out@ == bytes@,
    None => false,
})]
#[ensures((^slots).dispatch_result_slots@ == slots.dispatch_result_slots@)]
pub fn dispatch_roundtrip(slots: &mut DispatchSlots, bytes: Vec<u8>) -> Option<Vec<u8>> {
    slots.push_dispatch_slot();
    match slots.set_dispatch_result(bytes) {
        Ok(()) => (),
        Err(_) => return None,
    }
    match slots.take_dispatch_result() {
        Ok(Some(out)) => Some(out),
        _ => None,
    }
}
