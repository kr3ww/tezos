// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Small data-only handle describing the active REVM tracer.
//!
//! Two crates need to talk about the active tracer: the kernel (which
//! receives the user's `TracerInput` from the EVM-node side) and the
//! cross-runtime EthereumRuntime (which calls into REVM and must
//! actually attach an inspector). The kernel can route the tracer down
//! to the runtime through [`TezosXJournal`], which is already threaded
//! through every cross-runtime hop.
//!
//! `tezosx-journal` cannot depend on `revm-etherlink` (that would form a
//! cycle, since `revm-etherlink` already depends on this crate). To
//! sidestep that, the journal stores a primitive-only handle here and
//! the runtime layer translates it into a real `TracerInput` at the
//! REVM boundary.

/// Configuration knobs for an active REVM tracer, mirroring the
/// `revm-etherlink` `CallTracerConfig` / `StructLoggerConfig` shapes
/// using only primitive types.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JournalTracerKind {
    /// `debug_traceTransaction(tracer="callTracer")` — records nested
    /// CALL/CREATE frames.
    CallTracer {
        only_top_call: bool,
        with_logs: bool,
    },
    /// `debug_traceTransaction(tracer="structLogger")` — records
    /// per-opcode entries.
    StructLogger {
        enable_memory: bool,
        enable_return_data: bool,
        disable_stack: bool,
        disable_storage: bool,
    },
}

/// Active tracer routed through the journal toward a cross-runtime EVM
/// leaf. The `transaction_hash` is the deterministic CRAC fake tx hash
/// (`keccak256("CROSS-RUNTIME-CALL-TX" || block_number_be || crac_id_bytes)`) that
/// the receipt path will use as the lookup key for `debug_traceTransaction`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct JournalTracer {
    pub transaction_hash: [u8; 32],
    pub kind: JournalTracerKind,
}
