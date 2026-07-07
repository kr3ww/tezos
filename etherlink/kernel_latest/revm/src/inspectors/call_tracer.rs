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
use tezosx_journal::{CallFrameGroup, CallFrameRecord};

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

        // Flatten the crossings recorded within this frame into its direct
        // children, and compute the gateway's own (sentinel) logs. Shared with
        // the incoming-NAC render (`build_incoming_nac_trace`).
        let (children, gateway_logs) = flatten_frame_groups(
            new_groups,
            child_base,
            journal_logs,
            attach_logs,
            gateway_frame.log_journal_watermark,
        );
        if !gateway_logs.is_empty() {
            gateway_frame.logs = Some(gateway_logs);
        }

        // Children first (post-order), gateway frame pushed by the caller
        // right after — children before parent, as the node's reverse-read
        // tree rebuild requires.
        self.pending_traces.extend(children);
    }
}

/// Flatten completed cross-runtime frame groups into a parent frame's direct
/// children (post-order, each frame's `rel_depth` rebased to `child_base`),
/// returning those children together with the parent frame's own non-child
/// ("sentinel") logs, each positioned by how many direct children had already
/// returned when it was emitted.
///
/// `journal_logs` is the shared EVM `JournalInner.logs` slice covering the
/// parent frame's scope; `start_pos` is the log index at which the parent
/// frame opened (its `log_journal_watermark`; `0` for the whole-op synthetic
/// root of an incoming NAC). `attach_logs` gates the log accounting: when
/// `false`, an empty sentinel vec is returned.
///
/// Shared by the outgoing-NAC gateway splice
/// ([`CallTracer::splice_gateway_children`], where the parent is a recorded
/// gateway frame) and the incoming-NAC synthetic-root render
/// ([`build_incoming_nac_trace`], where the parent is a synthetic depth-0
/// envelope).
///
/// A parent dispatches one crossing per group; where it lands decides the
/// layout, and the two shapes are unified into one child list so log
/// accounting runs once over every direct child:
///
///   - target-runtime records the whole re-entrant subtree directly into
///     `group.frames` with span `group.log_span`. Any crossing nested inside
///     was already embedded into those frames by the journal-sink tracer that
///     recorded it (uniform recursion), so `group.inner` is redundant here and
///     must NOT be walked — doing so would double-count. The whole `group` is a
///     single direct child. This is the EVM→EVM outgoing case and every
///     Michelson→EVM incoming crossing.
///   - the intermediate runtime records no EVM frames at its own level
///     (`group.frames` empty); each callback is one direct child, living in
///     `group.inner[i]` with its own `log_span`. This is the EVM→Michelson
///     outgoing case (Examples B/C of the cross-runtime tracing RFC:
///     <https://linear.app/tezos/document/rfc-debug-tracetransaction-and-debug-traceblockbynumber-with-17e28d426ee1>).
///
/// See [`CallFrameGroup`] for the group layout.
fn flatten_frame_groups(
    new_groups: &[CallFrameGroup],
    child_base: u16,
    journal_logs: &[Log],
    attach_logs: bool,
    start_pos: usize,
) -> (Vec<CallTrace>, Vec<(Log, u32)>) {
    let l1 = journal_logs.len();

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
    let mut parent_logs: Vec<(Log, u32)> = Vec::new();
    let mut children_returned: u32 = 0;
    // Walk position in the shared log vector; only meaningful when attaching
    // logs.
    let mut pos = start_pos.min(l1);

    for (span, frames) in &direct_children {
        if attach_logs {
            let (s, e) = **span;
            let s = s.clamp(pos, l1);
            let e = e.clamp(s, l1);
            // The child's own logs (LOG-opcode logs + already-embedded nested
            // sentinels) are exactly its recorded `logs`; the leading remainder
            // of the span is the parent's own sentinel(s)
            // (`CrossRuntimeCallReceived`). Any logs the parent emitted between
            // crossings (e.g. a first-materialization `Initialized`/`Forwarded`
            // pair outside every child span) fall in `journal_logs[pos..s]` and
            // are attributed to the parent here too, so the flat union of the
            // tree stays equal to the receipt's logs. INVARIANT: this
            // count-based split assumes every `JournalInner.logs` push inside
            // a re-entrant child went through the recording inspector's `log`
            // hook. Code that pushes a journal log directly (bypassing the
            // interpreter's LOG dispatch) inside a re-entrant run would
            // inflate `leading` and misattribute the first span logs to the
            // parent frame.
            let child_log_count: usize = frames
                .iter()
                .map(|f| f.logs.as_ref().map_or(0, |l| l.len()))
                .sum();
            let span_len = e - s;
            let leading = span_len.saturating_sub(child_log_count);
            for jlog in &journal_logs[pos..s + leading] {
                parent_logs.push((jlog.clone(), children_returned));
            }
            pos = e;
        }
        for rec in frames.iter() {
            children.push(CallTrace::from_record(rec, child_base));
        }
        // A direct child advances the returned-children count, so a later
        // parent sentinel (`CrossRuntimeCallSent`) is positioned at N. Only
        // children that actually rendered a frame count: a crossing whose EVM
        // run failed before any frame opened (e.g. below intrinsic gas)
        // contributes nothing to `calls`, and advancing past it would
        // position every later log outside the parent's `calls` array (its
        // surviving span logs are folded into the parent's at the current
        // count by the span walk above).
        if !frames.is_empty() {
            children_returned = children_returned.saturating_add(1);
        }
    }

    if attach_logs {
        // Trailing parent logs after the last child returned.
        for jlog in &journal_logs[pos..l1] {
            parent_logs.push((jlog.clone(), children_returned));
        }
    }

    (children, parent_logs)
}

/// Build the full `callTracer` trace tree for the synthetic ("fake") tx that
/// mirrors one Michelson-originated operation's incoming NAC crossings
/// (`register_crac_evm_transaction`).
///
/// Per the cross-runtime tracing RFC (Example F and settled decision #1:
/// <https://linear.app/tezos/document/rfc-debug-tracetransaction-and-debug-traceblockbynumber-with-17e28d426ee1>)
/// the trace ROOT is *exactly* the
/// block's tx envelope: a depth-0 `CALL` with `from == to == envelope_from`,
/// no value, empty input/output, and `gas == gas_used == envelope_gas_used`.
/// That gas is the whole-op gas (it includes pure-Michelson work), so the
/// EVM-side children's `gasUsed` do NOT sum to the root's — only sanity bounds
/// hold. Every mutating M→EVM crossing's recorded EVM execution is spliced in
/// as a direct child at depth `1 + rel_depth` (nested NACs already embedded via
/// the journal-sink recursion), and the synthetic `CrossRuntimeCallIdEvent`
/// (`crac_id_log`) is the root's FIRST log at position 0, followed by each
/// crossing's leading sentinel (`CrossRuntimeCallReceived`) positioned by the
/// crossing's index. Child frames carry their own logs, so the flat union of
/// the whole tree equals the fake receipt's logs (`eth_getLogs`).
///
/// Returns the traces in post-order (all children first, root LAST), ready for
/// a single [`flush_call_traces`] batch: the EVM node reads the flat list
/// backwards and rebuilds nesting from `depth`, and there is exactly one
/// depth-0 entry (the root) so the block-mode trace-zip invariant holds.
///
/// `evm_logs` is the op's shared `JournalInner.logs` (WITHOUT the prepended
/// synthetic id event); the per-crossing `log_span`s index into it.
///
/// `onlyTopCall` divergence: under `only_top_call` no recording handle is ever
/// installed, so no frame groups and no per-crossing `log_span`s exist — the
/// root then carries ONLY the synthetic NAC-ID event (`withLog`), not the
/// per-crossing `CrossRuntimeCallReceived` sentinels or out-of-span receipt
/// logs the full render attributes to it. geth's `onlyTopCall` keeps the top
/// frame's own logs entirely; here the split between "the root's own logs"
/// and "children's logs" is only computable from the spans, so the trimmed
/// root log set is the faithful subset we can produce without recording.
pub fn build_incoming_nac_trace(
    frame_groups: &[CallFrameGroup],
    envelope_from: Address,
    envelope_to: Option<Address>,
    envelope_gas_used: u64,
    crac_id_log: Option<Log>,
    evm_logs: &[Log],
    config: &CallTracerConfig,
) -> Vec<CallTrace> {
    let mut root = CallTrace::new_minimal_trace(
        b"CALL".to_vec(),
        envelope_from,
        // Neutral envelope: no value (see the receipt/tx-object in
        // `register_crac_evm_transaction`).
        U256::ZERO,
        // CRAC fake txs have empty input.
        Vec::new(),
        // depth 0 = the block's top-level tx envelope.
        0,
    );
    root.add_to(envelope_to);
    root.add_gas(Some(envelope_gas_used));
    root.add_gas_used(envelope_gas_used);
    root.add_output(Some(Vec::new()));

    // A whole-tree recording handle is never installed under `only_top_call`
    // (see `route_crac_tracer_to_journal`), so `frame_groups` is empty in that
    // mode anyway; short-circuit explicitly to expose only the top call
    // regardless of what the journal happened to carry.
    let (children, sentinels) = if config.only_top_call {
        (Vec::new(), Vec::new())
    } else {
        flatten_frame_groups(frame_groups, 1, evm_logs, config.with_logs, 0)
    };

    if config.with_logs {
        // The NAC-ID event is synthetic (never emitted by any EVM execution)
        // and must be the root's first log at position 0, ahead of the
        // per-crossing sentinels; this is what makes flatten(tree) equal the
        // fake receipt's logs (`eth_getLogs`).
        let mut logs = Vec::with_capacity(1 + sentinels.len());
        if let Some(crac_id_log) = crac_id_log {
            logs.push((crac_id_log, 0));
        }
        logs.extend(sentinels);
        if !logs.is_empty() {
            root.logs = Some(logs);
        }
    }

    let mut traces = children;
    traces.push(root);
    traces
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
        // Set the (log, position) pair directly so we exercise a distinctive
        // non-zero position on the wire.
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

    // ── incoming-NAC synthetic-root render (`build_incoming_nac_trace`) ──────

    fn log_at(addr: u8, tag: u8) -> Log {
        Log {
            address: Address::from([addr; 20]),
            data: LogData::new_unchecked(vec![B256::from([tag; 32])], Bytes::new()),
        }
    }

    fn frame(
        rel_depth: u16,
        from: u8,
        to: u8,
        logs: Option<Vec<(Log, u32)>>,
    ) -> CallFrameRecord {
        CallFrameRecord {
            type_: b"CALL".to_vec(),
            from: Address::from([from; 20]),
            to: Some(Address::from([to; 20])),
            value: U256::ZERO,
            gas: Some(10),
            gas_used: 5,
            input: vec![],
            output: Some(vec![]),
            error: None,
            logs,
            rel_depth,
        }
    }

    /// Like [`frame`] but with an explicit call `type_` (e.g. `STATICCALL` for
    /// a read-only GET crossing vs. `CALL` for a POST crossing).
    fn frame_typed(
        type_: &[u8],
        rel_depth: u16,
        from: u8,
        to: u8,
        logs: Option<Vec<(Log, u32)>>,
    ) -> CallFrameRecord {
        CallFrameRecord {
            type_: type_.to_vec(),
            ..frame(rel_depth, from, to, logs)
        }
    }

    /// The synthetic root must mirror the envelope exactly, sit alone at
    /// depth 0 as the LAST (post-order) entry, and the whole flat list must
    /// have contiguous depths in steps of 1. Frames within a group are
    /// recorded in flat post-order (deepest first, top frame `rel_depth` 0
    /// last), rebased to `1 + rel_depth` under the depth-0 root.
    #[test]
    fn build_incoming_nac_trace_post_order_and_root_mirror() {
        let source = Address::from([0xAB; 20]);
        // Crossing 0: a single leaf (top frame `rel_depth` 0).
        let g0 = CallFrameGroup {
            frames: vec![frame(0, 0x11, 0x22, None)],
            inner: vec![],
            log_span: (0, 0),
        };
        // Crossing 1: a top frame with one nested child — post-order means the
        // child (`rel_depth` 1) is recorded before its parent (`rel_depth` 0).
        let g1 = CallFrameGroup {
            frames: vec![frame(1, 0x33, 0x44, None), frame(0, 0x55, 0x33, None)],
            inner: vec![],
            log_span: (0, 0),
        };

        let traces = build_incoming_nac_trace(
            &[g0, g1],
            source,
            Some(source),
            999,
            None,
            &[],
            &CallTracerConfig {
                with_logs: false,
                only_top_call: false,
            },
        );

        // 1 (g0) + 2 (g1) frames + 1 root.
        assert_eq!(traces.len(), 4);

        // Exactly one depth-0 entry, and it is the LAST (root last, post-order).
        let depth0: Vec<usize> = traces
            .iter()
            .enumerate()
            .filter(|(_, t)| t.depth == 0)
            .map(|(i, _)| i)
            .collect();
        assert_eq!(depth0, vec![traces.len() - 1]);

        // Depth sequence: g0 leaf @1, g1 child @2, g1 parent @1, root @0.
        let depths: Vec<u16> = traces.iter().map(|t| t.depth).collect();
        assert_eq!(depths, vec![1, 2, 1, 0]);

        // Every present depth is reachable from a parent one shallower (the
        // node rebuilds nesting from `depth` in unit steps).
        let max_depth = depths.iter().copied().max().unwrap();
        for d in 0..=max_depth {
            assert!(depths.contains(&d), "depth {d} missing — not contiguous");
        }

        // Root mirrors the envelope exactly.
        let root = traces.last().unwrap();
        assert_eq!(root.type_, b"CALL".to_vec());
        assert_eq!(root.from, source);
        assert_eq!(root.to, Some(source));
        assert_eq!(root.value, U256::ZERO);
        assert_eq!(root.input, Vec::<u8>::new());
        assert_eq!(root.output, Some(vec![]));
        assert_eq!(root.gas, Some(999));
        assert_eq!(root.gas_used, 999);
        assert!(root.logs.is_none(), "withLog:false attaches no logs");

        // Children keep the recorded `from`/`to`; the top frame of crossing 1
        // (`from = 0x55`) differs from the root's `to` (`source`) — the
        // parent-to ≠ child-from border break documented in §6 of the
        // cross-runtime tracing RFC:
        // <https://linear.app/tezos/document/rfc-debug-tracetransaction-and-debug-traceblockbynumber-with-17e28d426ee1>.
        assert_eq!(traces[0].from, Address::from([0x11; 20]));
        assert_eq!(traces[2].from, Address::from([0x55; 20]));
        assert_ne!(traces[2].from, root.to.unwrap());
    }

    /// With `withLog`, the root's FIRST log is the synthetic NAC-ID event at
    /// position 0, followed by each POST crossing's `CrossRuntimeCallReceived`
    /// sentinel positioned by its crossing index; a GET crossing contributes
    /// none. Child frames carry their own logs, and the flat multiset of the
    /// whole tree equals the fake receipt's logs (`[id] ++ evm_logs`).
    #[test]
    fn build_incoming_nac_trace_root_logs_and_parity() {
        let source = Address::from([0xAB; 20]);
        let crac_id = log_at(0xEE, 0x01); // synthetic NAC-ID event
        let received0 = log_at(0xEE, 0x02); // CrossRuntimeCallReceived (crossing 0)
        let child_log0 = log_at(0x22, 0x03); // LOG emitted by crossing 0's frame
        let received1 = log_at(0xEE, 0x04); // CrossRuntimeCallReceived (crossing 1)
        let child_log1 = log_at(0x44, 0x05); // LOG emitted by crossing 1's frame

        // Shared EVM log vector (WITHOUT the prepended synthetic id event):
        // [received0, child_log0, received1, child_log1].
        let evm_logs = vec![
            received0.clone(),
            child_log0.clone(),
            received1.clone(),
            child_log1.clone(),
        ];

        // Crossing 0 (POST): span [0,2), its frame owns child_log0 (1 log) → the
        // leading log of the span (received0) is the root's sentinel.
        let g0 = CallFrameGroup {
            frames: vec![frame(0, 0x11, 0x22, Some(vec![(child_log0.clone(), 0)]))],
            inner: vec![],
            log_span: (0, 2),
        };
        // Crossing 1 (POST): span [2,4), frame owns child_log1.
        let g1 = CallFrameGroup {
            frames: vec![frame(0, 0x33, 0x44, Some(vec![(child_log1.clone(), 0)]))],
            inner: vec![],
            log_span: (2, 4),
        };

        let traces = build_incoming_nac_trace(
            &[g0, g1],
            source,
            Some(source),
            999,
            Some(crac_id.clone()),
            &evm_logs,
            &CallTracerConfig {
                with_logs: true,
                only_top_call: false,
            },
        );

        let root = traces.last().unwrap();
        let root_logs = root.logs.as_ref().expect("root must carry logs");
        // NAC-ID event first at position 0, then the two Received sentinels
        // positioned by crossing index.
        assert_eq!(
            root_logs,
            &vec![
                (crac_id.clone(), 0),
                (received0.clone(), 0),
                (received1.clone(), 1),
            ]
        );

        // Flat union of every trace node's logs == the fake receipt's logs
        // ([id] ++ evm_logs), in count and as a multiset.
        let mut flat: Vec<Log> = Vec::new();
        for t in &traces {
            if let Some(logs) = &t.logs {
                flat.extend(logs.iter().map(|(l, _)| l.clone()));
            }
        }
        let mut expected = vec![crac_id];
        expected.extend(evm_logs);
        assert_eq!(flat.len(), expected.len());
        for l in &expected {
            let n_flat = flat.iter().filter(|x| *x == l).count();
            let n_exp = expected.iter().filter(|x| *x == l).count();
            assert_eq!(n_flat, n_exp, "log parity mismatch for {l:?}");
        }
    }

    /// A mixed incoming NAC that does BOTH a GET crossing (STATICCALL-rooted,
    /// read-only, so it emits NO `CrossRuntimeCallReceived` sentinel and no
    /// logs, with an empty `log_span`) and a POST crossing (one
    /// `CrossRuntimeCallReceived` sentinel followed by a LOG). The GET is
    /// crossing 0, the POST crossing 1, so: the two children keep their
    /// recorded call `type`s (STATICCALL vs CALL); the GET contributes no root
    /// sentinel; the POST's `Received` lands on the root at position 1 (the GET
    /// child had already returned when it was emitted). An incoming NAC has no
    /// trailing `CrossRuntimeCallSent`, so there is no position-N sentinel. The
    /// flat union of the whole tree still equals `[NAC-ID] ++ evm_logs`.
    #[test]
    fn build_incoming_nac_trace_mixed_get_and_post() {
        let source = Address::from([0xAB; 20]);
        let crac_id = log_at(0xEE, 0x01); // synthetic NAC-ID event
        let received = log_at(0xEE, 0x02); // POST crossing's Received sentinel
        let post_child_log = log_at(0x44, 0x03); // LOG emitted by the POST frame

        // Shared EVM log vector (WITHOUT the prepended synthetic id event). The
        // GET crossing emits nothing; the POST crossing emits
        // [received, post_child_log].
        let evm_logs = vec![received.clone(), post_child_log.clone()];

        // Crossing 0 (GET): a STATICCALL-rooted frame with no logs and an empty
        // log span — a static call cannot emit LOG opcodes and produces no
        // Received sentinel.
        let g_get = CallFrameGroup {
            frames: vec![frame_typed(b"STATICCALL", 0, 0x11, 0x22, None)],
            inner: vec![],
            log_span: (0, 0),
        };
        // Crossing 1 (POST): a CALL-rooted frame owning post_child_log; the
        // leading log of its span (received) is the root's sentinel.
        let g_post = CallFrameGroup {
            frames: vec![frame_typed(
                b"CALL",
                0,
                0x33,
                0x44,
                Some(vec![(post_child_log.clone(), 0)]),
            )],
            inner: vec![],
            log_span: (0, 2),
        };

        let traces = build_incoming_nac_trace(
            &[g_get, g_post],
            source,
            Some(source),
            999,
            Some(crac_id.clone()),
            &evm_logs,
            &CallTracerConfig {
                with_logs: true,
                only_top_call: false,
            },
        );

        // Two direct children (GET frame, then POST frame) + the synthetic root.
        assert_eq!(traces.len(), 3);

        // Children keep their recorded call types and sit at depth 1: crossing
        // 0 is the STATICCALL child, crossing 1 the CALL child.
        assert_eq!(traces[0].type_, b"STATICCALL".to_vec());
        assert_eq!(traces[0].depth, 1);
        assert_eq!(traces[1].type_, b"CALL".to_vec());
        assert_eq!(traces[1].depth, 1);

        // Root sentinels: NAC-ID event first at position 0; the GET contributes
        // none; the POST's Received sits at position 1 (one child returned).
        let root = traces.last().unwrap();
        let root_logs = root.logs.as_ref().expect("root must carry logs");
        assert_eq!(
            root_logs,
            &vec![(crac_id.clone(), 0), (received.clone(), 1)]
        );

        // Flat union of every node's logs == [NAC-ID] ++ evm_logs, as a
        // multiset (count-exact).
        let mut flat: Vec<Log> = Vec::new();
        for t in &traces {
            if let Some(logs) = &t.logs {
                flat.extend(logs.iter().map(|(l, _)| l.clone()));
            }
        }
        let mut expected = vec![crac_id];
        expected.extend(evm_logs);
        assert_eq!(flat.len(), expected.len());
        for l in &expected {
            let n_flat = flat.iter().filter(|x| *x == l).count();
            let n_exp = expected.iter().filter(|x| *x == l).count();
            assert_eq!(n_flat, n_exp, "log parity mismatch for {l:?}");
        }
    }

    /// `onlyTopCall` returns the root alone (no children); with `withLog` the
    /// root still carries the NAC-ID event as its first log.
    #[test]
    fn build_incoming_nac_trace_only_top_call() {
        let source = Address::from([0xAB; 20]);
        let crac_id = log_at(0xEE, 0x01);
        let g0 = CallFrameGroup {
            frames: vec![frame(0, 0x11, 0x22, Some(vec![(log_at(0x22, 0x03), 0)]))],
            inner: vec![],
            log_span: (0, 1),
        };

        let traces = build_incoming_nac_trace(
            &[g0],
            source,
            Some(source),
            999,
            Some(crac_id.clone()),
            &[log_at(0x22, 0x03)],
            &CallTracerConfig {
                with_logs: true,
                only_top_call: true,
            },
        );

        assert_eq!(traces.len(), 1, "onlyTopCall must return the root alone");
        let root = &traces[0];
        assert_eq!(root.depth, 0);
        assert_eq!(root.logs.as_ref().unwrap(), &vec![(crac_id, 0)]);
    }

    /// A crossing whose EVM run failed before any frame opened (e.g. below
    /// intrinsic gas, a catchable 400) finalizes an inner group with ZERO
    /// recorded frames. It renders nothing into the parent's `calls`, so it
    /// must NOT advance the returned-children count: its surviving span log
    /// (the pre-run `CrossRuntimeCallReceived`) and every later sentinel are
    /// positioned by the number of frames actually rendered. Regression test
    /// for the phantom-child position skew.
    #[test]
    fn flatten_skips_empty_frame_children_in_positions() {
        // Shared journal logs: [Received(empty crossing), Received(real
        // crossing), real child's own log, trailing Sent].
        let received_0 = log_at(0x07, 0x01);
        let received_1 = log_at(0x07, 0x02);
        let child_log = log_at(0x22, 0x03);
        let sent = log_at(0x07, 0x04);
        let journal_logs = vec![
            received_0.clone(),
            received_1.clone(),
            child_log.clone(),
            sent.clone(),
        ];

        // EVM→Michelson gateway shape: the group's own `frames` is empty and
        // each Michelson→EVM callback is one `inner` entry. Callback 0 failed
        // pre-frame (no frames, span covers only its Received); callback 1
        // succeeded with one frame carrying its own log.
        let group = CallFrameGroup {
            frames: vec![],
            inner: vec![
                CallFrameGroup {
                    frames: vec![],
                    inner: vec![],
                    log_span: (0, 1),
                },
                CallFrameGroup {
                    frames: vec![frame(0, 0x33, 0x22, Some(vec![(child_log, 0)]))],
                    inner: vec![],
                    log_span: (1, 3),
                },
            ],
            log_span: (0, 4),
        };

        let (children, parent_logs) =
            flatten_frame_groups(&[group], 1, &journal_logs, true, 0);

        // Only the successful callback renders a frame.
        assert_eq!(children.len(), 1);
        assert_eq!(children[0].depth, 1);

        // All parent sentinels are positioned by RENDERED children: both
        // Received logs precede the single rendered child (position 0) and
        // the trailing Sent follows it (position 1) — never 2, which would
        // point outside the one-element `calls` array.
        let positions: Vec<(Address, u32)> = parent_logs
            .iter()
            .map(|(log, pos)| (log.address, *pos))
            .collect();
        assert_eq!(
            positions,
            vec![
                (received_0.address, 0),
                (received_1.address, 0),
                (sent.address, 1)
            ]
        );
    }
}
