// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Byte-budget stack protection for MIR.
//!
//! Each public entry point in MIR anchors the current stack pointer.
//! Recursive functions check that the stack consumed since the anchor
//! stays within the configured limit, returning [StackTooDeep] when exceeded.

use std::cell::Cell;

/// Maximum stack bytes a single MIR operation may consume after entry.
///
/// The value is sized by to the empirical upper bound observed for
/// legitimate Michelson scripts in tests, not to the available WASM stack.
/// The WASM stack is near one megabyte, so MIR could in principle use more.
///
/// Debug builds produce frames much larger than release builds because
/// the optimizer is off, the debug value below is wider so unit tests
/// can exercise the recursive paths.
pub const MAX_STACK_BYTES: usize = if cfg!(debug_assertions) {
    4 * 1024 * 1024
} else {
    64 * 1024
};

/// Error returned when the byte budget is exhausted.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
#[error("recursion limit exceeded")]
pub struct StackTooDeep;

// The thread-local is not strictly required on WASM since the kernel
// runtime is single-threaded. We keep it because cargo test runs unit
// tests in parallel, and a shared static would race.
thread_local! {
    static ENTRY_SP: Cell<usize> = const { Cell::new(0) };
}

/// Read an approximation of the stack pointer via the address of a local.
/// The inline barrier and optimizer hint stop the compiler from
/// eliminating the local or hoisting the address out of this function.
#[inline(never)]
fn current_sp() -> usize {
    let probe: u8 = 0;
    core::hint::black_box(&probe) as *const u8 as usize
}

/// RAII guard returned at MIR entry. Restores the previous anchor on drop.
#[must_use = "the guard restores the previous anchor on drop"]
pub struct EnterGuard {
    prev: usize,
}

impl Drop for EnterGuard {
    fn drop(&mut self) {
        ENTRY_SP.with(|sp| sp.set(self.prev));
    }
}

/// Anchor the stack pointer for the current MIR call.
/// Only the outer MIR entry sets the anchor, nested entries inherit it.
pub fn enter_mir() -> EnterGuard {
    let prev = ENTRY_SP.with(Cell::get);
    if prev == 0 {
        ENTRY_SP.with(|sp| sp.set(current_sp()));
    }
    EnterGuard { prev }
}

/// Check that the stack consumed since the most recent MIR entry sits
/// within the configured byte budget.
/// Production paths always anchor at the public API boundary.
/// When tests invoke MIR recursive helpers directly without going through
/// a public entry, the check is skipped.
pub fn check_budget() -> Result<(), StackTooDeep> {
    let entry = ENTRY_SP.with(Cell::get);
    if entry == 0 {
        return Ok(());
    }
    if entry.abs_diff(current_sp()) > MAX_STACK_BYTES {
        return Err(StackTooDeep);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn check_budget_at_anchor_ok() {
        let _g = enter_mir();
        assert!(check_budget().is_ok());
    }

    #[test]
    fn enter_guard_restores_previous_anchor() {
        let outer = enter_mir();
        let outer_anchor = ENTRY_SP.with(Cell::get);
        {
            let _inner = enter_mir();
            // Inner anchor is the SP at this point, almost certainly below
            // the outer anchor in stack address.
        }
        let restored = ENTRY_SP.with(Cell::get);
        assert_eq!(restored, outer_anchor);
        drop(outer);
    }

    #[test]
    fn deep_recursion_trips_budget() {
        fn recurse(depth: u32) -> Result<u32, StackTooDeep> {
            check_budget()?;
            if depth == 0 {
                Ok(0)
            } else {
                recurse(depth - 1).map(|x| x + 1)
            }
        }
        let _g = enter_mir();
        // We do not know how many calls fit; we know that with a tight
        // budget the recursion is cut short.
        let res = std::thread::Builder::new()
            .stack_size(8 * 1024 * 1024)
            .spawn(|| {
                let _g = enter_mir();
                recurse(1_000_000)
            })
            .unwrap()
            .join()
            .unwrap();
        assert_eq!(res, Err(StackTooDeep));
    }
}
