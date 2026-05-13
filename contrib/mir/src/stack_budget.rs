// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Byte-budget stack protection for MIR.
//!
//! Each public entry point in MIR anchors the current stack pointer.
//! Recursive functions check that the stack consumed since the anchor
//! stays within the configured limit, returning [StackTooDeep] when exceeded.

use std::cell::Cell;
#[cfg(target_arch = "wasm32")]
use std::sync::OnceLock;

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

/// WASM linear-memory stack size, sourced from the same value the linker
/// uses for -zstack-size. Forwarded from the build environment by
/// build.rs via the WASM_STACK_SIZE_BYTES variable.
#[cfg(target_arch = "wasm32")]
pub const WASM_STACK_SIZE: usize = match usize::from_str_radix(env!("WASM_STACK_SIZE_BYTES"), 10) {
    Ok(n) => n,
    Err(_) => panic!("invalid WASM_STACK_SIZE_BYTES"),
};

/// Minimum bytes of WASM stack to keep free. The absolute backstop in
/// check_budget refuses to let the stack pointer descend below this margin
/// from the bottom of the stack region. Catches cases where pre-anchor
/// consumption is unexpectedly large.
#[cfg(target_arch = "wasm32")]
pub const ABSOLUTE_SAFETY_MARGIN: usize = 16 * 1024;

// The thread-local is not strictly required on WASM since the kernel
// runtime is single-threaded. We keep it because cargo test runs unit
// tests in parallel, and a shared static would race.
thread_local! {
    static ENTRY_SP: Cell<usize> = const { Cell::new(0) };
}

// Records the stack pointer at a known shallow site, used to derive the
// bottom of the stack region for the absolute backstop. Set once per
// kernel run.
#[cfg(target_arch = "wasm32")]
static TOP_AT_FIRST_ENTRY: OnceLock<usize> = OnceLock::new();

/// External WASM callers (kernel) should call this at their upper boundary
/// so the recorded value is close to the linker top and the derived
/// bottom matches the linker layout.
pub fn init_top() {
    #[cfg(target_arch = "wasm32")]
    {
        TOP_AT_FIRST_ENTRY.get_or_init(current_sp);
    }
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
    let sp = current_sp();

    // Absolute backstop. Derive the bottom of the stack region from the
    // recorded top and the linker-configured stack size, and refuse to
    // descend within the safety margin of that bottom even if the
    // relative budget would still allow it. Skipped when no top has
    // been recorded so non-kernel callers are unaffected.
    #[cfg(target_arch = "wasm32")]
    if let Some(&top) = TOP_AT_FIRST_ENTRY.get() {
        let bottom = top.saturating_sub(WASM_STACK_SIZE);
        if sp.saturating_sub(bottom) < ABSOLUTE_SAFETY_MARGIN {
            return Err(StackTooDeep);
        }
    }

    let entry = ENTRY_SP.with(Cell::get);
    if entry == 0 {
        return Ok(());
    }
    if entry.abs_diff(sp) > MAX_STACK_BYTES {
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
