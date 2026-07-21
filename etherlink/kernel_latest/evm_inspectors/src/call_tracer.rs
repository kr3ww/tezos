// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use super::{
    rlp_helpers::{
        append_address, append_option_address, append_option_canonical,
        append_option_u64_le, append_u16_le, append_u256_le, append_u64_le,
    },
    storage::flush_call_traces,
    HasHost,
};

use revm::{
    context::{ContextTr, CreateScheme, JournalTr, Transaction},
    interpreter::{
        gas::calculate_initial_tx_gas_for_tx, interpreter::ReturnDataImpl, CallInputs,
        CallOutcome, CallScheme, CreateInputs, CreateOutcome, InitialAndFloorGas,
        InstructionResult, Interpreter, InterpreterTypes,
    },
    primitives::{hardfork::SpecId, Address, Bytes, Log, B256, U256},
    Inspector,
};
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};
use std::collections::BTreeSet;
use tezos_ethereum::{
    rlp_helpers::{check_list, decode_field, decode_option, next},
    Log as RlpLog,
};
use tezos_evm_logging::{log, Level::Debug};
use tezos_smart_rollup_host::storage::StorageV1;

const CALL_TRACER_CONFIG_SIZE: usize = 3;

#[derive(Debug, Clone, Copy)]
pub struct CallTracerConfig {
    pub only_top_call: bool,
    pub with_logs: bool,
}

#[derive(Debug, Clone, Copy)]
pub struct CallTracerInput {
    pub config: CallTracerConfig,
    pub transaction_hash: Option<B256>,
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
    logs: Option<Vec<Log>>,
    /// `depth` is helpful to reconstruct the tree of call on the EVM node's side.
    depth: u16,
    /// Intrinsic gas of the transaction this frame belongs to, captured when
    /// the frame opens (an inner cross-runtime leg has its own TxEnv, so a
    /// tracer-global value would be overwritten mid-crossing). Added to
    /// `gas_used` at close; not part of the encoded trace.
    initial_gas: u64,
    /// Journal log count when the frame opened; not part of the encoded
    /// trace. Together with [`Self::diff_logs_delivered`] it recovers the
    /// journal index of each log revm forwards when a precompile frame
    /// closes (the forwarded diff spans `[logs_snapshot..]`).
    logs_snapshot: usize,
    /// Number of diff logs already forwarded for this frame; not part of
    /// the encoded trace.
    diff_logs_delivered: usize,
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
                .map(|Log { address, data }| {
                    let topics = data
                        .topics()
                        .iter()
                        .map(|topic| primitive_types::H256(topic.0))
                        .collect();
                    RlpLog {
                        address: primitive_types::H160(*address.0),
                        topics,
                        data: data.data.to_vec(),
                    }
                })
                .collect::<Vec<RlpLog>>()
        });
        append_option_canonical(stream, &logs, |s, logs| s.append_list(logs));
        append_u16_le(stream, &self.depth);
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
            initial_gas: 0,
            logs_snapshot: 0,
            diff_logs_delivered: 0,
        }
    }

    fn add_log(&mut self, log: Log) {
        self.logs.get_or_insert_with(Vec::new).push(log);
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

    fn add_error(&mut self, error: Option<Vec<u8>>) {
        self.error = error;
    }

    fn add_error_from_instruction_result(
        &mut self,
        instruction_result: &InstructionResult,
    ) {
        match instruction_result {
            InstructionResult::Stop
            | InstructionResult::Return
            | InstructionResult::SelfDestruct => (),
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

    pub fn add_logs(&mut self, logs: Option<Vec<Log>>) {
        self.logs = logs;
    }
}

#[derive(Debug)]
pub struct CallTracer {
    config: CallTracerConfig,
    /// Stack of currently-open call frames. A frame's depth is its index in
    /// this stack at open time: the inspector hooks open and close frames in
    /// strict LIFO order, so depths are contiguous by construction —
    /// independently of the journal's checkpoint depth, which is offset by
    /// cross-runtime credit checkpoints and would leave gaps the node-side
    /// tree reconstruction rejects.
    open_frames: Vec<CallTrace>,
    /// Number of frames not opened because of `only_top_call`, whose `*_end`
    /// hooks still fire and must be matched to keep the stack balanced.
    skipped_frames: u32,
    /// Traces buffered in memory, flushed to storage once the top-level frame
    /// closes (open-frame stack empty). RLP encoding is deferred to flush
    /// time so the buffer remains readable.
    pending_traces: Vec<CallTrace>,
    /// Journal indices of logs already attached to a frame. Logs reach the
    /// tracer more than once: an interpreter LOG arrives via `log_full` at
    /// emission, and every enclosing precompile frame's closing diff replays
    /// it via `log`; a journal log pushed directly by a precompile (gateway
    /// sentinels) arrives in its own frame's diff and again in every
    /// ancestor precompile frame's diff. Each index is attached exactly once,
    /// to the innermost frame that observes it first.
    attributed_logs: BTreeSet<usize>,
    pub(crate) transaction_hash: Option<B256>,
    spec_id: SpecId,
}

impl CallTracer {
    pub fn new(
        config: CallTracerConfig,
        spec_id: SpecId,
        transaction_hash: Option<B256>,
    ) -> Self {
        Self {
            config,
            open_frames: Vec::new(),
            skipped_frames: 0,
            pending_traces: Vec::new(),
            attributed_logs: BTreeSet::new(),
            transaction_hash,
            spec_id,
        }
    }

    #[inline]
    pub fn open_frame_count(&self) -> usize {
        self.open_frames.len()
    }

    /// Drop open frames above `count`, discarding a partially-recorded
    /// subtree after a fatal execution error skipped the `*_end` hooks.
    pub fn truncate_open_frames(&mut self, count: usize) {
        self.open_frames.truncate(count);
    }

    /// Open a synthetic depth-0 placeholder frame for an incoming
    /// cross-runtime operation, so re-entrant EVM legs recorded by this
    /// shared tracer nest under it (depth >= 1) and never trigger the
    /// stack-empty flush. The kernel swaps the placeholder for the real
    /// envelope via [`Self::finish_incoming_nac_root`] once the operation
    /// registers its fake EVM transaction; the envelope fields are only
    /// known then.
    pub fn open_incoming_nac_root(&mut self) {
        let root = CallTrace::new_minimal_trace(
            b"CALL".to_vec(),
            Address::ZERO,
            U256::ZERO,
            Vec::new(),
            0,
        );
        self.open_frames.push(root);
    }

    /// Swap the placeholder incoming-NAC root frame for the `root` envelope
    /// the kernel built when the operation's fake EVM transaction registered
    /// in the block, and flush the recorded trace in one batch under
    /// `trace_hash` (`None` targets the block-level base path). The root may
    /// have zero children: a leg failing pre-frame validation, caught on the
    /// Michelson side, still registers a fake transaction.
    ///
    /// `root.logs`, when present, holds the fake transaction's receipt
    /// logs: the synthetic NAC-ID event followed by the operation's journal
    /// logs in emission order. The root keeps the NAC-ID event and every
    /// journal log no frame claimed through the inspector hooks — logs
    /// pushed outside any EVM frame, such as the top-level
    /// `CrossRuntimeCallReceived` events — so the flat union of trace logs
    /// matches the receipt.
    pub fn finish_incoming_nac_root(
        &mut self,
        host: &mut impl StorageV1,
        mut root: CallTrace,
        trace_hash: &Option<B256>,
    ) {
        let Some(placeholder) = self.open_frames.pop() else {
            return;
        };
        if let Some(receipt_logs) = root.logs.take() {
            let mut logs: Vec<Log> = receipt_logs
                .into_iter()
                .enumerate()
                .filter(|(receipt_index, _)| match receipt_index.checked_sub(1) {
                    // Receipt index 0 is the synthetic NAC-ID event.
                    None => true,
                    Some(journal_index) => !self.attributed_logs.contains(&journal_index),
                })
                .map(|(_, log)| log)
                .collect();
            logs.extend(placeholder.logs.unwrap_or_default());
            root.logs = Some(logs);
        }
        self.pending_traces.push(root);
        self.flush(host, trace_hash);
    }

    fn flush(&mut self, host: &mut impl StorageV1, trace_hash: &Option<B256>) {
        self.attributed_logs.clear();
        let traces = std::mem::take(&mut self.pending_traces);
        flush_call_traces(host, &traces, trace_hash)
            .inspect_err(|err| {
                log!(Debug, "Flushing call traces failed with: {err:?}");
            })
            .ok();
    }

    #[inline]
    fn initial_gas(&self, tx: impl Transaction) -> u64 {
        let InitialAndFloorGas { initial_gas, .. } =
            calculate_initial_tx_gas_for_tx(tx, self.spec_id);
        initial_gas
    }

    fn end_transaction_layer<CTX>(
        &mut self,
        context: &mut CTX,
        gas_spent: u64,
        output: &Bytes,
        instruction_result: &InstructionResult,
    ) where
        CTX: ContextTr<Db: HasHost<H: StorageV1>>,
    {
        if let Some(mut call_trace) = self.open_frames.pop() {
            if self.config.with_logs && call_trace.logs.is_none() {
                // Frames always carry a log list under `withLog`, even when
                // empty, so the node-visible output shape is stable.
                call_trace.add_logs(Some(Vec::new()));
            }
            let initial_gas = call_trace.initial_gas;
            call_trace.add_gas_used(gas_spent + initial_gas);
            call_trace.add_output(Some(output.to_vec()));
            call_trace.add_error_from_instruction_result(instruction_result);

            self.pending_traces.push(call_trace);
        }

        // Top-level frame closed: flush the whole buffer.
        if self.open_frames.is_empty() && !self.pending_traces.is_empty() {
            let transaction_hash = self.transaction_hash;
            self.flush(context.db_mut().as_host_mut(), &transaction_hash);
        }
    }
}

impl<CTX, INTR> Inspector<CTX, INTR> for CallTracer
where
    CTX: ContextTr<Db: HasHost<H: StorageV1>>,
    INTR: InterpreterTypes<ReturnData = ReturnDataImpl>,
{
    fn call(
        &mut self,
        context: &mut CTX,
        inputs: &mut CallInputs,
    ) -> Option<CallOutcome> {
        if self.config.only_top_call && !self.open_frames.is_empty() {
            self.skipped_frames += 1;
            return None;
        }

        let depth = self.open_frames.len() as u16;
        let initial_gas = self.initial_gas(context.tx());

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
        call_trace.add_gas(Some(inputs.gas_limit + initial_gas));
        call_trace.initial_gas = initial_gas;
        call_trace.logs_snapshot = context.journal().logs().len();
        // Indices at or beyond the snapshot are stale leftovers from a
        // truncating revert; the slots will be reused by new logs.
        let _stale = self.attributed_logs.split_off(&call_trace.logs_snapshot);

        self.open_frames.push(call_trace);

        // NB: Precompile frames (builtin and custom) do not need special
        // handling: revm's `inspect_frame_init` invokes `call_end` with the
        // real outcome when `frame_init` returns an immediate result.
        //
        // NB: Always return [None] or else the result of the call will be overridden.
        None
    }

    fn call_end(&mut self, context: &mut CTX, _: &CallInputs, outcome: &mut CallOutcome) {
        if self.skipped_frames > 0 {
            self.skipped_frames -= 1;
            return;
        }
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
        if self.config.only_top_call && !self.open_frames.is_empty() {
            self.skipped_frames += 1;
            return None;
        }

        let depth = self.open_frames.len() as u16;
        let initial_gas = self.initial_gas(context.tx());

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

        call_trace.add_gas(Some(inputs.gas_limit() + initial_gas));
        call_trace.initial_gas = initial_gas;
        call_trace.logs_snapshot = context.journal().logs().len();
        // Indices at or beyond the snapshot are stale leftovers from a
        // truncating revert; the slots will be reused by new logs.
        let _stale = self.attributed_logs.split_off(&call_trace.logs_snapshot);

        self.open_frames.push(call_trace);

        // NB: Always return [None] or else the result of the create will be overridden.
        None
    }

    fn create_end(
        &mut self,
        context: &mut CTX,
        _: &CreateInputs,
        outcome: &mut CreateOutcome,
    ) {
        if self.skipped_frames > 0 {
            self.skipped_frames -= 1;
            return;
        }
        if let Some(call_trace) = self.open_frames.last_mut() {
            call_trace.add_to(outcome.address);
        }
        self.end_transaction_layer(
            context,
            outcome.gas().spent(),
            outcome.output(),
            outcome.instruction_result(),
        );
    }

    /// Interpreter LOG opcodes. The log is already in the journal, at the
    /// last index; attach it to the deepest open frame.
    fn log_full(
        &mut self,
        _interpreter: &mut Interpreter<INTR>,
        context: &mut CTX,
        log: Log,
    ) {
        if !self.config.with_logs || self.skipped_frames > 0 {
            return;
        }
        let Some(index) = context.journal().logs().len().checked_sub(1) else {
            return;
        };
        // A fresh emission is authoritative: any recorded index at or beyond
        // it is a stale leftover from a truncating revert.
        let _stale = self.attributed_logs.split_off(&index);
        if let Some(frame) = self.open_frames.last_mut() {
            self.attributed_logs.insert(index);
            frame.add_log(log);
        }
    }

    /// Diff logs revm forwards when a precompile frame closes: the journal
    /// slice `[frame.logs_snapshot..]` (which replays logs already attached
    /// deeper in the tree), chained with the error-path
    /// `precompile_call_logs` (logs reverted out of the journal). Attach each
    /// journal index once, to the innermost frame observing it; for reverted
    /// logs, keep only the precompile's own (interpreter logs of inner legs
    /// were already attached at emission).
    fn log(&mut self, context: &mut CTX, log: Log) {
        if !self.config.with_logs || self.skipped_frames > 0 {
            return;
        }
        let journal_len = context.journal().logs().len();
        let Some(frame) = self.open_frames.last_mut() else {
            return;
        };
        let index = frame.logs_snapshot + frame.diff_logs_delivered;
        frame.diff_logs_delivered += 1;
        if index >= journal_len {
            // Beyond the journal: an error-path `precompile_call_logs` entry.
            if frame.to == Some(log.address) {
                frame.add_log(log);
            }
            return;
        }
        if self.attributed_logs.insert(index) {
            frame.add_log(log);
        }
    }
}
