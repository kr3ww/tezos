// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use super::storage::flush_call_traces;
use crate::{
    database::EtherlinkVMDB,
    helpers::rlp::{
        append_address, append_option_address, append_option_canonical,
        append_option_u64_le, append_u16_le, append_u256_le, append_u32_le,
        append_u64_le,
    },
    inspectors::EtherlinkInspector,
    journal::Journal,
    precompiles::{
        constants::RUNTIME_GATEWAY_PRECOMPILE_ADDRESS, provider::EtherlinkPrecompiles,
    },
};

use revm::{
    context::{ContextTr, CreateScheme, JournalTr, Transaction},
    interpreter::{
        gas::calculate_initial_tx_gas_for_tx, interpreter::ReturnDataImpl,
        interpreter_types::StackTr, CallInputs, CallOutcome, CallScheme, CreateInputs,
        CreateOutcome, Gas, InitialAndFloorGas, InstructionResult, InterpreterResult,
        InterpreterTypes,
    },
    primitives::{hardfork::SpecId, hash_map::HashMap, Address, Bytes, Log, B256, U256},
    Inspector,
};
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};
use std::ops::Range;
use tezos_ethereum::{
    rlp_helpers::{check_list, decode_field, decode_option, next},
    Log as RlpLog,
};
use tezos_evm_logging::{log, Level::Debug};
use tezos_smart_rollup_host::storage::StorageV1;
use tezosx_interfaces::Registry;
use tezosx_journal::CallFrameRecord;

const CALL_TRACER_CONFIG_SIZE: usize = 3;

#[derive(Debug, Clone, Copy)]
pub struct CallTracerConfig {
    pub only_top_call: bool,
    pub with_logs: bool,
}

/// Where a [`CallTracer`] delivers the frames it records.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CallTracerSink {
    /// Default (user `debug_traceTransaction`): at REVM depth 0 the
    /// buffered frames are flushed to durable storage under
    /// `/base/trace[/<hash>]/call_trace`.
    Storage,
    /// Cross-runtime recording: the buffered frames are NOT flushed to
    /// storage. Instead `run_transaction` drains them (normalizing depth to
    /// `rel_depth`) and hands them to the journal's current pending frame
    /// group. Used for re-entrant EVM leaves serviced below a gateway
    /// crossing (see [`CallTracer::take_journal_call_frames`]).
    Journal,
}

#[derive(Debug, Clone, Copy)]
pub struct CallTracerInput {
    pub config: CallTracerConfig,
    pub transaction_hash: Option<B256>,
    /// Where recorded frames go. Wire-decoded inputs are always
    /// [`CallTracerSink::Storage`]; the [`CallTracerSink::Journal`] sink is
    /// only constructed in-kernel when attaching a recording tracer to a
    /// cross-runtime EVM leaf.
    pub sink: CallTracerSink,
}

impl Decodable for CallTracerInput {
    fn decode(decoder: &Rlp) -> Result<Self, DecoderError> {
        let mut it = decoder.iter();
        check_list(decoder, CALL_TRACER_CONFIG_SIZE)?;

        let transaction_hash: Option<primitive_types::H256> =
            decode_option(&next(&mut it)?, "transaction_hash")?;
        let only_top_call = decode_field(&next(&mut it)?, "only_top_call")?;
        let with_logs = decode_field(&next(&mut it)?, "with_logs")?;

        Ok(CallTracerInput {
            transaction_hash: transaction_hash.map(|h| B256::from_slice(&h.0)),
            config: CallTracerConfig {
                only_top_call,
                with_logs,
            },
            // A user-decoded tracer always flushes to storage; the Journal
            // sink is only ever built in-kernel.
            sink: CallTracerSink::Storage,
        })
    }
}

#[derive(Debug)]
pub struct CallTrace {
    type_: Vec<u8>,
    from: Address,
    /// `to` will be the created contract address if type is CREATE / CREATE2.
    to: Option<Address>,
    value: U256,
    /// `gas` will be [None] if no gas limit was provided.
    gas: Option<u64>,
    gas_used: u64,
    input: Vec<u8>,
    /// `output` will also be used in revert reason, if there's any.
    output: Option<Vec<u8>>,
    error: Option<Vec<u8>>,
    /// Logs emitted directly by this frame, each paired with its geth-style
    /// `position`: the number of this frame's direct sub-calls that had
    /// already returned when the log was emitted (`len(frame.calls)`). `u32`
    /// because `position` is a width bounded only by gas, not by the 1024
    /// call-depth cap, so a `u16` could overflow on a large enough call.
    logs: Option<Vec<(Log, u32)>>,
    /// `depth` is helpful to reconstruct the tree of call on the EVM node's side.
    depth: u16,
    /// Number of direct sub-calls of this frame that have already returned.
    /// Used to compute the `position` of logs emitted by this frame. This is
    /// inspector bookkeeping and is not part of the encoded trace.
    closed_children: u32,
    /// Length of `pending_traces` when this frame opened. On revert/halt, the
    /// logs of every trace pushed at or after this watermark (this frame's
    /// already-closed descendants) are dropped. Inspector bookkeeping, not
    /// encoded.
    log_watermark: usize,
    /// Number of completed cross-runtime frame groups visible at the current
    /// scope (`TezosXJournal::completed_groups_in_scope`) when this frame
    /// opened. A gateway frame's re-entrant children are the groups that
    /// appear beyond this watermark by `call_end` (the group-count delta —
    /// exactly one crossing per gateway POST/GET, none for
    /// `resolveAddress`/`originOf`). Inspector bookkeeping, not encoded.
    group_watermark: usize,
    /// Length of the shared `JournalInner.logs` when this frame opened. For a
    /// gateway frame, the logs in `[log_journal_watermark, len)` at `call_end`
    /// are everything emitted during the crossing; the sentinel logs
    /// (`CrossRuntimeCallReceived` / `CrossRuntimeCallSent`) are the ones not
    /// claimed by any recorded child frame. Inspector bookkeeping, not
    /// encoded.
    log_journal_watermark: usize,
}

impl Encodable for CallTrace {
    fn rlp_append(&self, stream: &mut RlpStream) {
        stream.begin_list(11);
        stream.append(&self.type_);
        append_address(stream, &self.from);
        append_option_address(stream, &self.to);
        append_u256_le(stream, &self.value);
        append_option_u64_le(stream, &self.gas);
        append_u64_le(stream, &self.gas_used);
        stream.append(&self.input);
        stream.append(&self.output);
        stream.append(&self.error);
        let logs = self.logs.as_ref().map(|logs| {
            logs.iter()
                .map(|(Log { address, data }, position)| {
                    let topics = data
                        .topics()
                        .iter()
                        .map(|topic| primitive_types::H256(topic.0))
                        .collect();
                    (
                        RlpLog {
                            address: primitive_types::H160(*address.0),
                            topics,
                            data: data.data.to_vec(),
                        },
                        *position,
                    )
                })
                .collect::<Vec<(RlpLog, u32)>>()
        });
        // Each log is encoded as a 4-item list `[address, topics, data,
        // position]`. `position` is a `u32` little-endian, appended after the
        // 3 fields that `RlpLog`'s derived encoding would produce. The EVM node
        // decoder accepts both the legacy 3-item and this 4-item shape.
        append_option_canonical(stream, &logs, |s, logs| {
            s.begin_list(logs.len());
            for (log, position) in logs {
                s.begin_list(4);
                s.append(&log.address);
                s.append_list(&log.topics);
                s.append(&log.data);
                append_u32_le(s, position);
            }
            s
        });
        append_u16_le(stream, &self.depth);
    }
}

impl<'a, Host, R> EtherlinkInspector<'a, Host, R> for CallTracer
where
    Host: StorageV1 + 'a,
    R: Registry + 'a,
{
    fn is_struct_logger(&self) -> bool {
        false
    }

    fn get_transaction_hash(&self) -> Option<B256> {
        self.transaction_hash
    }

    fn take_journal_call_frames(&mut self) -> Option<Vec<CallFrameRecord>> {
        CallTracer::take_journal_call_frames(self)
    }
}

impl CallTrace {
    pub fn new_minimal_trace(
        type_: Vec<u8>,
        from: Address,
        value: U256,
        input: Vec<u8>,
        depth: u16,
    ) -> Self {
        Self {
            type_,
            from,
            value,
            gas_used: 0,
            input,
            to: None,
            gas: None,
            output: None,
            error: None,
            logs: None,
            depth,
            closed_children: 0,
            log_watermark: 0,
            group_watermark: 0,
            log_journal_watermark: 0,
        }
    }

    /// Rebuild a `CallTrace` from a primitive [`CallFrameRecord`] recorded by
    /// a re-entrant cross-runtime EVM leaf, placing it at
    /// `base_depth + rel_depth` (the child slot below a gateway frame). Only
    /// the wire-encoded fields are carried over; the inspector bookkeeping
    /// (`closed_children`, watermarks) is irrelevant for an already-closed
    /// spliced frame and left at zero.
    fn from_record(rec: &CallFrameRecord, base_depth: u16) -> Self {
        Self {
            type_: rec.type_.clone(),
            from: rec.from,
            to: rec.to,
            value: rec.value,
            gas: rec.gas,
            gas_used: rec.gas_used,
            input: rec.input.clone(),
            output: rec.output.clone(),
            error: rec.error.clone(),
            logs: rec.logs.clone(),
            // Saturation is a structural safety net only: a chain deep enough
            // to hit u16::MAX would collapse two frames to the same depth and
            // the node's depth-contiguous tree rebuild would reject the trace.
            // Cross-runtime nesting is bounded far below this (MAX_CRAC_DEPTH)
            // and EVM depth is capped at 1024.
            depth: base_depth.saturating_add(rec.rel_depth),
            closed_children: 0,
            log_watermark: 0,
            group_watermark: 0,
            log_journal_watermark: 0,
        }
    }

    pub fn add_to(&mut self, to: Option<Address>) {
        self.to = to;
    }

    pub fn add_gas(&mut self, gas: Option<u64>) {
        self.gas = gas;
    }

    pub fn add_gas_used(&mut self, gas_used: u64) {
        self.gas_used = gas_used;
    }

    pub fn add_output(&mut self, output: Option<Vec<u8>>) {
        self.output = output;
    }

    pub fn add_error(&mut self, error: Option<Vec<u8>>) {
        self.error = error;
    }

    /// Whether the frame terminated successfully (not revert / halt / error).
    fn is_success_instruction_result(instruction_result: &InstructionResult) -> bool {
        matches!(
            instruction_result,
            InstructionResult::Stop
                | InstructionResult::Return
                | InstructionResult::SelfDestruct
        )
    }

    fn add_error_from_instruction_result(
        &mut self,
        instruction_result: &InstructionResult,
    ) {
        // Defer the success/failure classification to
        // [is_success_instruction_result] so the two stay in sync: this match
        // only has to enumerate the *error* cases.
        if Self::is_success_instruction_result(instruction_result) {
            return;
        }
        match instruction_result {
            InstructionResult::Revert => {
                // NB:
                // Strong dependency towards:
                // `etherlink/bin_node/lib_dev/encodings/tracer_types.ml`
                // We need to return "Reverted" so the `revertReason`
                // can be replaced by whatever the revert function outputs.
                self.add_error(Some("Reverted".into()))
            }
            instruction_result_error => {
                self.add_error(Some(format!("{instruction_result_error:?}").into()))
            }
        }
    }

    /// Attach a batch of logs to this frame, all at `position` 0. Used for
    /// synthetic cross-runtime traces whose single top-level frame has no
    /// sub-calls, so every log's geth `position` is 0.
    pub fn add_logs(&mut self, logs: Option<Vec<Log>>) {
        self.logs = logs.map(|logs| logs.into_iter().map(|log| (log, 0)).collect());
    }

    /// Drop every log collected by this frame (used on revert/halt).
    fn drop_logs(&mut self) {
        self.logs = None;
    }

    /// On revert/halt, geth drops the logs of the reverting frame and its whole
    /// subtree. Descendants have already closed and been pushed to
    /// `pending_traces` at or after this frame's [log_watermark]; traces before
    /// the watermark closed before this frame opened and keep their logs.
    ///
    /// Driven entirely by our own bookkeeping, so it does not depend on when
    /// revm truncates the journal's log vector on `checkpoint_revert`.
    fn drop_reverted_subtree_logs(&mut self, pending_traces: &mut [CallTrace]) {
        self.drop_logs();
        for descendant in pending_traces.iter_mut().skip(self.log_watermark) {
            descendant.drop_logs();
        }
    }
}

pub struct CallTracer {
    config: CallTracerConfig,
    precompiles: EtherlinkPrecompiles,
    call_trace: HashMap<u16, CallTrace>,
    /// Traces buffered in memory, flushed to storage once at the end of
    /// each transaction (depth == 0).  RLP encoding is deferred to flush
    /// time so the buffer remains readable.
    pending_traces: Vec<CallTrace>,
    pub transaction_hash: Option<B256>,
    initial_gas: u64,
    spec_id: SpecId,
    /// Where recorded frames are delivered (see [`CallTracerSink`]).
    sink: CallTracerSink,
}

impl CallTracer {
    pub fn new(
        config: CallTracerConfig,
        precompiles: EtherlinkPrecompiles,
        spec_id: SpecId,
        transaction_hash: Option<B256>,
        sink: CallTracerSink,
    ) -> Self {
        Self {
            config,
            precompiles,
            call_trace: HashMap::with_capacity(1),
            pending_traces: Vec::new(),
            transaction_hash,
            initial_gas: 0,
            spec_id,
            sink,
        }
    }

    /// Drain the buffered frames of a [`CallTracerSink::Journal`] tracer,
    /// converting each [`CallTrace`] into a primitive [`CallFrameRecord`]
    /// and normalizing depth to `rel_depth`.
    ///
    /// Returns `None` for a [`CallTracerSink::Storage`] tracer (its frames
    /// are flushed to storage at depth 0 instead — see
    /// [`Self::end_transaction_layer`]).
    ///
    /// Depth normalization: the frames carry the absolute
    /// `JournalInner.depth`, which does not restart at 0 for a re-entrant
    /// cross-runtime run — the run's top frame sits at whatever depth the
    /// enclosing execution reached (plus one if the
    /// `TransactionOrigin::CrossRuntime` credit checkpoint bumped it).
    /// The run has exactly one top-level frame, so the shallowest recorded
    /// depth *is* that top frame's journal depth; subtracting it yields a
    /// contiguous `rel_depth` starting at 0. Frame-building (types, gas,
    /// `"Reverted"` error sentinel, per-frame log attribution) is shared
    /// with the storage path — only the delivery differs.
    pub fn take_journal_call_frames(&mut self) -> Option<Vec<CallFrameRecord>> {
        if !matches!(self.sink, CallTracerSink::Journal) {
            return None;
        }
        let traces = std::mem::take(&mut self.pending_traces);
        let base_depth = traces.iter().map(|t| t.depth).min().unwrap_or(0);
        Some(
            traces
                .into_iter()
                .map(|t| CallFrameRecord {
                    rel_depth: t.depth.saturating_sub(base_depth),
                    type_: t.type_,
                    from: t.from,
                    to: t.to,
                    value: t.value,
                    gas: t.gas,
                    gas_used: t.gas_used,
                    input: t.input,
                    output: t.output,
                    error: t.error,
                    logs: t.logs,
                })
                .collect(),
        )
    }

    #[inline]
    pub fn tx_hash(&self) -> Option<B256> {
        self.transaction_hash
    }

    #[inline]
    fn set_call_trace(&mut self, depth: u16, call_trace: CallTrace) {
        self.call_trace.insert(depth, call_trace);
    }

    #[inline]
    fn set_initial_gas(&mut self, tx: impl Transaction) {
        let InitialAndFloorGas { initial_gas, .. } =
            calculate_initial_tx_gas_for_tx(tx, self.spec_id);
        self.initial_gas = initial_gas;
    }

    fn end_transaction_layer<'a, Host, R, CTX>(
        &mut self,
        context: &mut CTX,
        gas_spent: u64,
        output: &Bytes,
        instruction_result: &InstructionResult,
    ) where
        Host: StorageV1 + 'a,
        R: Registry + 'a,
        CTX: ContextTr<Db = EtherlinkVMDB<'a, Host, R>, Journal = Journal<'a, Host, R>>,
    {
        let depth = context.journal().depth() as u16;

        if self.config.only_top_call && depth > 0 {
            return;
        }

        if let Some(mut call_trace) = self.call_trace.remove(&depth) {
            // Logs were already attributed to this frame (with their
            // `position`) by the [Inspector::log] hook.
            call_trace.add_gas_used(gas_spent + self.initial_gas);
            call_trace.add_output(Some(output.to_vec()));
            call_trace.add_error_from_instruction_result(instruction_result);

            // Outgoing NAC: a gateway crossing appears as a leaf frame today;
            // splice the re-entrant EVM frames recorded during it as its
            // children (and attach the crossing's sentinel logs to it), before
            // the gateway frame's own `pending_traces` entry is pushed below.
            // Shared by both the storage-sink tracer (outer EVM-originated tx)
            // and the journal-sink tracer (a re-entrant leaf that itself
            // crosses again — nested NACs), so nested crossings embed
            // recursively. No-op for a non-gateway frame or a gateway call
            // that dispatched no crossing (`resolveAddress`/`originOf`).
            if call_trace.to == Some(RUNTIME_GATEWAY_PRECOMPILE_ADDRESS) {
                let gateway_success =
                    CallTrace::is_success_instruction_result(instruction_result);
                self.splice_gateway_children(context, &mut call_trace, gateway_success);
            }

            // On revert/halt, drop the logs of the reverting frame and of its
            // whole already-closed subtree (see [drop_reverted_subtree_logs]).
            if !CallTrace::is_success_instruction_result(instruction_result) {
                call_trace.drop_reverted_subtree_logs(&mut self.pending_traces);
            }

            // Count this frame as a closed child of its parent, so that logs
            // emitted by the parent after this point get the right `position`.
            // Reverted children still count (they remain in the parent's `calls`).
            if depth > 0 {
                if let Some(parent) = self.call_trace.get_mut(&(depth - 1)) {
                    parent.closed_children = parent.closed_children.saturating_add(1);
                }
            }

            self.pending_traces.push(call_trace);
        }

        // At depth 0 (end of top-level transaction), flush all buffered
        // traces to storage in a single batch operation. Only the `Storage`
        // sink flushes here; a `Journal`-sink tracer keeps its buffered
        // frames so `run_transaction` can drain them after the run (see
        // [`Self::take_journal_call_frames`]). A cross-runtime leaf never
        // runs at REVM depth 0 anyway, but gating on the sink keeps the two
        // deliveries mutually exclusive and explicit.
        if matches!(self.sink, CallTracerSink::Storage)
            && depth == 0
            && !self.pending_traces.is_empty()
        {
            let traces = std::mem::take(&mut self.pending_traces);
            flush_call_traces(context.db_mut().host, &traces, &self.transaction_hash)
                .inspect_err(|err| {
                    log!(Debug, "Flushing call traces failed with: {err:?}");
                })
                .ok();
        }
    }

    /// Splice the re-entrant EVM frames recorded during a gateway crossing
    /// into `pending_traces` as children of `gateway_frame`, and attach the
    /// crossing's sentinel logs to the gateway frame itself.
    ///
    /// Children come from the frame groups newly completed within this frame
    /// (the count delta over `group_watermark` — one group per gateway
    /// POST/GET, none for `resolveAddress`/`originOf`). A gateway can cross to
    /// either runtime, and the group layout differs by target:
    ///   - EVM→Michelson (the common case; Examples B/C of the cross-runtime
    ///     tracing RFC:
    ///     <https://linear.app/tezos/document/rfc-debug-tracetransaction-and-debug-traceblockbynumber-with-17e28d426ee1>):
    ///     the Michelson runtime
    ///     records no EVM frames at its own level, so a group's own `frames` are
    ///     empty and the re-entrant EVM frames live one crossing down in each
    ///     `inner` group (a Michelson→EVM callback).
    ///   - EVM→EVM (a gateway `httpCall`/`call` to `http://ethereum/…`): the EVM
    ///     runtime records the re-entrant subtree directly into the group's own
    ///     `frames`, and `inner` is already embedded there (so it is not walked
    ///     again).
    ///
    /// Either way each contributing sub-group's `frames` is a complete EVM
    /// subtree in flat post-order with `rel_depth` starting at 0 — a nested
    /// gateway inside it already had its own children embedded by the
    /// journal-sink tracer that recorded it (uniform recursion) — so we rebase
    /// each frame to `gateway_depth + 1 + rel_depth` and push in order,
    /// yielding a valid flat post-order for the node's reverse-read tree
    /// rebuild.
    ///
    /// Log attribution (only on a successful crossing with `with_logs`): the
    /// gateway frame keeps only the sentinel logs — the ones in its shared
    /// `JournalInner.logs` range not claimed by any recorded child. Using the
    /// per-crossing `log_span` recorded on each sub-group, the child's own
    /// logs are its recorded `logs` (which already include any nested
    /// sentinels), and the leading remainder of each span plus any log outside
    /// the child spans are the gateway's, geth-positioned by how many children
    /// had returned at that point (`CrossRuntimeCallReceived` before child i →
    /// position i; `CrossRuntimeCallSent` after the last child → position N).
    /// On a failed (4xx) crossing the gateway subtree's logs are dropped by the
    /// caller's revert path, so no sentinel is attached here.
    fn splice_gateway_children<'a, Host, R, CTX>(
        &mut self,
        context: &CTX,
        gateway_frame: &mut CallTrace,
        gateway_success: bool,
    ) where
        Host: StorageV1 + 'a,
        R: Registry + 'a,
        CTX: ContextTr<Db = EtherlinkVMDB<'a, Host, R>, Journal = Journal<'a, Host, R>>,
    {
        // A whole-tree recording handle is never installed under
        // `only_top_call` (see `recording_tracer_input` and the routing in
        // `kernel::apply`), so no re-entrant frames are ever recorded and a
        // gateway call is always a bare leaf in that mode. Short-circuit
        // explicitly rather than leaning on that implicit coupling — the
        // trace must expose only the top call regardless of what the journal
        // happens to carry.
        if self.config.only_top_call {
            return;
        }

        let scope = context.journal().journal.completed_groups_in_scope();
        let watermark = gateway_frame.group_watermark.min(scope.len());
        let new_groups = &scope[watermark..];
        if new_groups.is_empty() {
            // No crossing dispatched (e.g. `resolveAddress`/`originOf`); the
            // gateway frame stays a leaf.
            return;
        }

        let child_base = gateway_frame.depth.saturating_add(1);
        let attach_logs = self.config.with_logs && gateway_success;
        let journal_logs = context.journal().logs();
        let l1 = journal_logs.len();

        // Build the gateway's direct-child crossings in execution order, each
        // as a `(log_span, frames)` pair where `frames` is a complete EVM
        // subtree in flat post-order (`rel_depth` starting at 0) and `log_span`
        // the half-open shared-log range spanning that crossing. A gateway
        // dispatches exactly one crossing per POST/GET; where it lands decides
        // the layout, and the two shapes are unified into one child list so log
        // accounting runs once over every direct child (fixes the EVM→EVM path
        // where `group.frames` children were previously spliced with no
        // sentinel/position accounting):
        //
        //   - EVM→EVM: the crossing is serviced by the EVM runtime, which
        //     records the whole re-entrant subtree directly into `group.frames`
        //     with span `group.log_span`. Any crossing nested inside the leaf
        //     was already embedded into those frames by the journal-sink tracer
        //     that recorded it (uniform recursion), so `group.inner` is
        //     redundant here and must NOT be walked — doing so would
        //     double-count. The whole `group` is a single direct child.
        //   - EVM→Michelson: the Michelson runtime records no EVM frames at its
        //     own level (`group.frames` empty); each Michelson→EVM callback is
        //     one direct child, living in `group.inner[i]` with its own
        //     `log_span`. (Examples B/C of the cross-runtime tracing RFC:
        //     <https://linear.app/tezos/document/rfc-debug-tracetransaction-and-debug-traceblockbynumber-with-17e28d426ee1>)
        let mut direct_children: Vec<(&(usize, usize), &[CallFrameRecord])> = Vec::new();
        for group in new_groups {
            if group.frames.is_empty() {
                for inner in &group.inner {
                    direct_children.push((&inner.log_span, &inner.frames));
                }
            } else {
                direct_children.push((&group.log_span, &group.frames));
            }
        }

        let mut children: Vec<CallTrace> = Vec::new();
        let mut gateway_logs: Vec<(Log, u32)> = Vec::new();
        let mut children_returned: u32 = 0;
        // Walk position in the shared log vector; only meaningful when
        // attaching logs.
        let mut pos = gateway_frame.log_journal_watermark.min(l1);

        for (span, frames) in &direct_children {
            if attach_logs {
                let (s, e) = **span;
                let s = s.clamp(pos, l1);
                let e = e.clamp(s, l1);
                // The child's own logs (LOG-opcode logs + already-embedded
                // nested sentinels) are exactly its recorded `logs`; the
                // leading remainder of the span is the gateway's own
                // sentinel(s) (`CrossRuntimeCallReceived`). INVARIANT: this
                // count-based split assumes every `JournalInner.logs` push
                // inside a re-entrant child went through the recording
                // inspector's `log` hook. Code that pushes a journal log
                // directly (bypassing the interpreter's LOG dispatch) inside
                // a re-entrant run would inflate `leading` and misattribute
                // the first span logs to the gateway frame.
                let child_log_count: usize = frames
                    .iter()
                    .map(|f| f.logs.as_ref().map_or(0, |l| l.len()))
                    .sum();
                let span_len = e - s;
                let leading = span_len.saturating_sub(child_log_count);
                // Gateway logs emitted before this crossing's span, then the
                // leading sentinel(s) inside it, positioned by how many direct
                // children had already returned (`CrossRuntimeCallReceived`
                // before child i → position i).
                for jlog in &journal_logs[pos..s + leading] {
                    gateway_logs.push((jlog.clone(), children_returned));
                }
                pos = e;
            }
            for rec in frames.iter() {
                children.push(CallTrace::from_record(rec, child_base));
            }
            // A direct child — whether it came from `group.frames` (EVM→EVM)
            // or a `group.inner[i]` crossing (EVM→Michelson) — advances the
            // returned-children count, so a later gateway sentinel
            // (`CrossRuntimeCallSent`) is positioned at N. Only children that
            // actually rendered a frame count: a crossing whose EVM run failed
            // before any frame opened (e.g. below intrinsic gas) contributes
            // nothing to `calls`, and advancing past it would position every
            // later log outside the frame's `calls` array (its surviving
            // sentinel logs are folded into the gateway's at the current
            // count by the span walk above).
            if !frames.is_empty() {
                children_returned = children_returned.saturating_add(1);
            }
        }

        if attach_logs {
            // Trailing gateway logs after the last child returned
            // (`CrossRuntimeCallSent`).
            for jlog in &journal_logs[pos..l1] {
                gateway_logs.push((jlog.clone(), children_returned));
            }
            if !gateway_logs.is_empty() {
                gateway_frame.logs = Some(gateway_logs);
            }
        }

        // Children first (post-order), gateway frame pushed by the caller
        // right after — children before parent, as the node's reverse-read
        // tree rebuild requires.
        self.pending_traces.extend(children);
    }
}

impl<'a, Host, R, CTX, INTR> Inspector<CTX, INTR> for CallTracer
where
    Host: StorageV1 + 'a,
    R: Registry + 'a,
    // Tightened to the concrete `Journal` (the `EVMInnerContext`'s journal
    // type) so the hooks can read the recorded cross-runtime frame groups and
    // shared logs to splice a gateway frame's re-entrant children. Every
    // `CallTracer` use runs over `EVMInnerContext`, whose `Journal` is exactly
    // this type, so no existing call site is affected.
    CTX: ContextTr<Db = EtherlinkVMDB<'a, Host, R>, Journal = Journal<'a, Host, R>>,
    INTR: InterpreterTypes<Stack: StackTr, ReturnData = ReturnDataImpl>,
{
    fn log(&mut self, context: &mut CTX, log: Log) {
        if !self.config.with_logs {
            return;
        }

        // Unlike the `call`/`call_end` hooks — which observe the journal depth
        // from *outside* the frame (the top-level frame reads 0) — this hook
        // fires mid-instruction, after the executing frame's `checkpoint()`
        // incremented the journal depth, so a log emitted directly by the
        // top-level frame arrives with `depth == 1`. Under `onlyTopCall` geth
        // keeps the top frame's own logs and drops everything deeper, so drop
        // only `depth > 1` (logs emitted inside a sub-call).
        let depth = context.journal().depth() as u16;
        if self.config.only_top_call && depth > 1 {
            return;
        }

        // Attribute the log to the deepest currently-open frame (the frame that
        // emitted it). `position` is that frame's count of already-closed direct
        // children, i.e. geth's `len(frame.calls)` at emission time.
        if let Some(max_depth) = self.call_trace.keys().copied().max() {
            if let Some(call_trace) = self.call_trace.get_mut(&max_depth) {
                let position = call_trace.closed_children;
                call_trace
                    .logs
                    .get_or_insert_with(Vec::new)
                    .push((log, position));
            }
        }
    }

    fn call(
        &mut self,
        context: &mut CTX,
        inputs: &mut CallInputs,
    ) -> Option<CallOutcome> {
        let depth = context.journal().depth() as u16;

        if self.config.only_top_call && depth > 0 {
            return None;
        }

        self.set_initial_gas(context.tx());

        let (type_, from) = match inputs.scheme {
            CallScheme::Call => ("CALL", inputs.caller),
            CallScheme::StaticCall => ("STATICCALL", inputs.caller),
            CallScheme::DelegateCall => ("DELEGATECALL", inputs.target_address),
            CallScheme::CallCode => ("CALLCODE", inputs.target_address),
        };

        let call_data = inputs.input.bytes(context);

        let mut call_trace = CallTrace::new_minimal_trace(
            type_.into(),
            from,
            inputs.value.get(),
            call_data.to_vec(),
            depth,
        );

        call_trace.add_to(Some(inputs.bytecode_address));
        call_trace.add_gas(Some(inputs.gas_limit + self.initial_gas));
        call_trace.log_watermark = self.pending_traces.len();
        // Watermarks for the outgoing-NAC splice: the cross-runtime frame
        // groups and shared logs completed before this frame opened. Only
        // consulted when this turns out to be a gateway frame (see
        // [`Self::splice_gateway_children`]); cheap enough to record for every
        // call frame.
        call_trace.group_watermark =
            context.journal().journal.completed_groups_in_scope().len();
        call_trace.log_journal_watermark = context.journal().logs().len();

        self.set_call_trace(depth, call_trace);

        if let Some(precompile) = self
            .precompiles
            .builtins
            .precompiles
            .get(&inputs.bytecode_address)
        {
            // Hack-ish behavior. In case the invoked address is a precompile we need to
            // pre-simulate its result because the `call_end` hook is never called when a
            // precompile contract is called.

            let memory_offset = Range { start: 0, end: 0 }; // Ignored.
            let mut outcome = match precompile.execute(&call_data, inputs.gas_limit) {
                Ok(result) => CallOutcome {
                    result: InterpreterResult {
                        result: InstructionResult::Return,
                        output: result.bytes,
                        gas: Gas::new_spent(result.gas_used),
                    },
                    memory_offset,
                    was_precompile_called: true,
                    precompile_call_logs: vec![],
                },
                Err(_) => CallOutcome {
                    result: InterpreterResult {
                        result: InstructionResult::PrecompileError,
                        // No return data, indicates a precompile contract error.
                        output: Bytes::new(),
                        gas: Gas::new_spent(inputs.gas_limit),
                    },
                    memory_offset,
                    was_precompile_called: true,
                    precompile_call_logs: vec![],
                },
            };

            <CallTracer as Inspector<CTX, INTR>>::call_end(
                self,
                context,
                inputs,
                &mut outcome,
            );

            return None;
        }

        // NB: Always return [None] or else the result of the call will be overriden.
        None
    }

    fn call_end(&mut self, context: &mut CTX, _: &CallInputs, outcome: &mut CallOutcome) {
        self.end_transaction_layer(
            context,
            outcome.gas().spent(),
            outcome.output(),
            outcome.instruction_result(),
        );
    }

    fn create(
        &mut self,
        context: &mut CTX,
        inputs: &mut CreateInputs,
    ) -> Option<CreateOutcome> {
        let depth = context.journal().depth() as u16;

        if self.config.only_top_call && depth > 0 {
            return None;
        }

        self.set_initial_gas(context.tx());

        let (type_, from) = match inputs.scheme() {
            CreateScheme::Create => ("CREATE", inputs.caller()),
            CreateScheme::Create2 { .. } => ("CREATE2", inputs.caller()),
            // Impossible case on Etherlink:
            CreateScheme::Custom { .. } => ("CUSTOM", inputs.caller()),
        };

        let mut call_trace = CallTrace::new_minimal_trace(
            type_.into(),
            from,
            inputs.value(),
            inputs.init_code().to_vec(),
            depth,
        );

        call_trace.add_gas(Some(inputs.gas_limit() + self.initial_gas));
        call_trace.log_watermark = self.pending_traces.len();

        self.set_call_trace(depth, call_trace);

        // NB: Always return [None] or else the result of the create will be overriden.
        None
    }

    fn create_end(
        &mut self,
        context: &mut CTX,
        _: &CreateInputs,
        outcome: &mut CreateOutcome,
    ) {
        let depth = context.journal().depth() as u16;
        if let Some(call_trace) = self.call_trace.get_mut(&depth) {
            call_trace.add_to(outcome.address);
        }
        self.end_transaction_layer(
            context,
            outcome.gas().spent(),
            outcome.output(),
            outcome.instruction_result(),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use revm::primitives::LogData;

    // PAIRED TEST: this shares the position value 258 with the OCaml decode test
    // `test_decode_logs_arities` in
    // `etherlink/bin_node/test/test_call_tracer_algo.ml`. 258 = 0x00000102
    // encodes as the little-endian bytes [0x02, 0x01, 0x00, 0x00]. Keeping the
    // same value on both sides means a future divergence in the u32 endianness
    // convention (this encoder vs. the OCaml `From_rlp.decode_z` little-endian
    // decoder) is caught on at least one side.
    #[test]
    fn call_trace_log_encodes_position_le() {
        let position: u32 = 258;

        let address = Address::from([0x19u8; 20]);
        let topic0 = B256::from([0x19u8; 32]);
        let topic1 = B256::from([0x0du8; 32]);
        let data = Bytes::from(vec![0x00u8, 0x01, 0x02]);
        let log = Log {
            address,
            data: LogData::new_unchecked(vec![topic0, topic1], data),
        };

        let mut trace = CallTrace::new_minimal_trace(
            b"CALL".to_vec(),
            address,
            U256::ZERO,
            vec![],
            0,
        );
        // Set the (log, position) pair directly: `add_logs` would force position
        // to 0, but we want to exercise a distinctive non-zero position.
        trace.logs = Some(vec![(log, position)]);

        let mut stream = RlpStream::new();
        trace.rlp_append(&mut stream);
        let encoded = stream.out();

        // The `CallTrace` is an 11-item list; `logs` is item index 9, wrapped by
        // `append_option_canonical` in a 1-item option list.
        let rlp = Rlp::new(&encoded);
        assert_eq!(rlp.item_count().unwrap(), 11);
        let logs_option = rlp.at(9).unwrap();
        assert_eq!(logs_option.item_count().unwrap(), 1);
        let logs = logs_option.at(0).unwrap();
        assert_eq!(logs.item_count().unwrap(), 1);

        // Each log is the 4-item list `[address, topics, data, position]`.
        let log_item = logs.at(0).unwrap();
        assert_eq!(log_item.item_count().unwrap(), 4);

        let address_bytes = log_item.at(0).unwrap().data().unwrap().to_vec();
        assert_eq!(address_bytes, vec![0x19u8; 20]);

        let data_bytes = log_item.at(2).unwrap().data().unwrap().to_vec();
        assert_eq!(data_bytes, vec![0x00u8, 0x01, 0x02]);

        // The trailing `position` field is the u32 258 little-endian, i.e. the
        // 4 bytes [02, 01, 00, 00].
        let position_bytes = log_item.at(3).unwrap().data().unwrap().to_vec();
        assert_eq!(position_bytes, vec![0x02u8, 0x01u8, 0x00u8, 0x00u8]);
    }

    // A frame carrying a single log and the given `log_watermark` (the length
    // of `pending_traces` when the frame opened).
    fn frame_with_log(log_watermark: usize) -> CallTrace {
        let mut trace = CallTrace::new_minimal_trace(
            b"CALL".to_vec(),
            Address::ZERO,
            U256::ZERO,
            vec![],
            1,
        );
        trace.log_watermark = log_watermark;
        let log = Log {
            address: Address::ZERO,
            data: LogData::new_unchecked(vec![], Bytes::new()),
        };
        trace.logs = Some(vec![(log, 0)]);
        trace
    }

    // A frame that reverts after one of its sub-calls already succeeded and
    // emitted a log: the sub-call's logs are dropped with the rest of the
    // reverted subtree, while a frame that closed before the reverting frame
    // opened keeps its logs.
    #[test]
    fn revert_drops_succeeded_subchild_logs() {
        // index 0: closed before the reverting frame opened (below watermark).
        let sibling = frame_with_log(0);
        // index 1: succeeded sub-call of the reverting frame (at watermark).
        let succeeded_subchild = frame_with_log(1);
        let mut pending_traces = vec![sibling, succeeded_subchild];

        // The reverting frame opened when `pending_traces` held only the
        // sibling, so its watermark is 1.
        let mut reverting = frame_with_log(1);
        reverting.drop_reverted_subtree_logs(&mut pending_traces);

        assert!(reverting.logs.is_none());
        assert!(pending_traces[0].logs.is_some());
        assert!(pending_traces[1].logs.is_none());
    }
}
