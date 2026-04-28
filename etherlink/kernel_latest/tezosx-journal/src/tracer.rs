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
/// leaf.
///
/// `transaction_hash` selects where the leaf inspector flushes its frames
/// and opcodes:
/// - `Some(hash)` — per-transaction tracing (`debug_traceTransaction`):
///   the leaf writes under `/base/trace/<hash>/…`, where `hash` is the
///   deterministic CRAC fake tx hash
///   (`keccak256("CROSS-RUNTIME-CALL-TX" || block_number_be || crac_id_bytes)`),
///   the same key the synthetic root is written under, so the EVM node
///   reconstructs a single nested trace for that tx.
/// - `None` — block-level tracing (`debug_traceBlockByNumber`, "trace
///   every tx"): the leaf writes to the block-level aggregate
///   `/base/trace/call_trace`, the same place the synthetic root and every
///   other transaction's trace go, so the per-tx traces accumulate in
///   block order and the inner frames nest under their synthetic root.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct JournalTracer {
    pub transaction_hash: Option<[u8; 32]>,
    pub kind: JournalTracerKind,
}
