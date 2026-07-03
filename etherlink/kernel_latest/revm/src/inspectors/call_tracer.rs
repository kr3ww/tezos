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
    precompiles::provider::EtherlinkPrecompiles,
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
        CTX: ContextTr<Db = EtherlinkVMDB<'a, Host, R>>,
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
}

impl<'a, Host, R, CTX, INTR> Inspector<CTX, INTR> for CallTracer
where
    Host: StorageV1 + 'a,
    R: Registry + 'a,
    CTX: ContextTr<Db = EtherlinkVMDB<'a, Host, R>>,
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
