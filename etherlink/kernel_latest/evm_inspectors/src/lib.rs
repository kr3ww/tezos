// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use call_tracer::{CallTrace, CallTracer, CallTracerInput};
use revm::{
    context::ContextTr,
    interpreter::{
        interpreter::ReturnDataImpl, CallInputs, CallOutcome, CreateInputs,
        CreateOutcome, Interpreter, InterpreterTypes, Stack,
    },
    primitives::{hardfork::SpecId, Log, B256},
    Inspector,
};
use struct_logger::{StructLogger, StructLoggerInput};
use tezos_smart_rollup_host::storage::StorageV1;

pub trait HasHost {
    type H;

    fn as_host_mut(&mut self) -> &mut Self::H;
}

pub mod call_tracer;
pub mod error;
pub mod rlp_helpers;
pub mod storage;
pub mod struct_logger;

pub const CALL_TRACER_CONFIG_PREFIX: u8 = 0x01;

#[derive(Debug, Clone, Copy)]
pub enum TracerInput {
    CallTracer(CallTracerInput),
    StructLogger(StructLoggerInput),
}

impl TracerInput {
    pub fn tracer(&self, spec_id: SpecId) -> Tracer {
        match self {
            TracerInput::CallTracer(CallTracerInput {
                config,
                transaction_hash,
            }) => {
                Tracer::CallTracer(CallTracer::new(*config, spec_id, *transaction_hash))
            }
            TracerInput::StructLogger(StructLoggerInput {
                config,
                transaction_hash,
            }) => Tracer::StructLogger(StructLogger::new(*config, *transaction_hash)),
        }
    }
}

impl TracerInput {
    pub fn tx_hash(&self) -> Option<B256> {
        match self {
            TracerInput::StructLogger(input) => input.transaction_hash,
            TracerInput::CallTracer(input) => input.transaction_hash,
        }
    }
}

pub enum Tracer {
    CallTracer(CallTracer),
    StructLogger(StructLogger),
}

impl Tracer {
    pub fn is_struct_logger(&self) -> bool {
        matches!(self, Tracer::StructLogger(_))
    }

    pub fn transaction_hash(&self) -> Option<B256> {
        match self {
            Tracer::CallTracer(CallTracer {
                transaction_hash, ..
            }) => *transaction_hash,
            Tracer::StructLogger(StructLogger {
                transaction_hash, ..
            }) => *transaction_hash,
        }
    }

    /// Number of currently-open call-tracer frames (0 for the struct logger).
    pub fn open_frame_count(&self) -> usize {
        match self {
            Tracer::CallTracer(t) => t.open_frame_count(),
            Tracer::StructLogger(_) => 0,
        }
    }

    /// Drop open call-tracer frames above `count`. A fatal execution error
    /// skips the `*_end` inspector hooks, so a tracer surviving the failed
    /// run (e.g. across a cross-runtime leg) must discard the
    /// partially-recorded subtree to keep its frame stack balanced.
    pub fn truncate_open_frames(&mut self, count: usize) {
        if let Tracer::CallTracer(t) = self {
            t.truncate_open_frames(count)
        }
    }

    /// See [`CallTracer::open_incoming_nac_root`]. No-op for the struct
    /// logger.
    pub fn open_incoming_nac_root(&mut self) {
        if let Tracer::CallTracer(t) = self {
            t.open_incoming_nac_root()
        }
    }

    /// See [`CallTracer::finish_incoming_nac_root`]. No-op for the struct
    /// logger.
    pub fn finish_incoming_nac_root(
        &mut self,
        host: &mut impl StorageV1,
        root: CallTrace,
        trace_hash: &Option<B256>,
    ) {
        if let Tracer::CallTracer(t) = self {
            t.finish_incoming_nac_root(host, root, trace_hash)
        }
    }
}

impl<CTX, INTR> Inspector<CTX, INTR> for Tracer
where
    CTX: ContextTr<Db: HasHost<H: StorageV1>>,
    INTR: InterpreterTypes<Stack = Stack, ReturnData = ReturnDataImpl>,
{
    fn initialize_interp(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        match self {
            Tracer::CallTracer(t) => t.initialize_interp(interp, context),
            Tracer::StructLogger(t) => t.initialize_interp(interp, context),
        }
    }

    fn step(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        match self {
            Tracer::CallTracer(t) => t.step(interp, context),
            Tracer::StructLogger(t) => t.step(interp, context),
        }
    }

    fn step_end(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        match self {
            Tracer::CallTracer(t) => t.step_end(interp, context),
            Tracer::StructLogger(t) => t.step_end(interp, context),
        }
    }

    fn call(
        &mut self,
        context: &mut CTX,
        inputs: &mut CallInputs,
    ) -> Option<CallOutcome> {
        match self {
            Tracer::CallTracer(t) => {
                <CallTracer as Inspector<CTX, INTR>>::call(t, context, inputs)
            }
            Tracer::StructLogger(t) => {
                <StructLogger as Inspector<CTX, INTR>>::call(t, context, inputs)
            }
        }
    }

    fn call_end(
        &mut self,
        context: &mut CTX,
        inputs: &CallInputs,
        outcome: &mut CallOutcome,
    ) {
        match self {
            Tracer::CallTracer(t) => <CallTracer as Inspector<CTX, INTR>>::call_end(
                t, context, inputs, outcome,
            ),
            Tracer::StructLogger(t) => <StructLogger as Inspector<CTX, INTR>>::call_end(
                t, context, inputs, outcome,
            ),
        }
    }

    fn create(
        &mut self,
        context: &mut CTX,
        inputs: &mut CreateInputs,
    ) -> Option<CreateOutcome> {
        match self {
            Tracer::CallTracer(t) => {
                <CallTracer as Inspector<CTX, INTR>>::create(t, context, inputs)
            }
            Tracer::StructLogger(t) => {
                <StructLogger as Inspector<CTX, INTR>>::create(t, context, inputs)
            }
        }
    }

    fn create_end(
        &mut self,
        context: &mut CTX,
        inputs: &CreateInputs,
        outcome: &mut CreateOutcome,
    ) {
        match self {
            Tracer::CallTracer(t) => <CallTracer as Inspector<CTX, INTR>>::create_end(
                t, context, inputs, outcome,
            ),
            Tracer::StructLogger(t) => {
                <StructLogger as Inspector<CTX, INTR>>::create_end(
                    t, context, inputs, outcome,
                )
            }
        }
    }

    #[inline]
    fn log(&mut self, context: &mut CTX, log: Log) {
        match self {
            Tracer::CallTracer(t) => {
                <CallTracer as Inspector<CTX, INTR>>::log(t, context, log)
            }
            Tracer::StructLogger(t) => {
                <StructLogger as Inspector<CTX, INTR>>::log(t, context, log)
            }
        }
    }

    fn log_full(
        &mut self,
        interpreter: &mut Interpreter<INTR>,
        context: &mut CTX,
        log: Log,
    ) {
        match self {
            Tracer::CallTracer(t) => <CallTracer as Inspector<CTX, INTR>>::log_full(
                t,
                interpreter,
                context,
                log,
            ),
            Tracer::StructLogger(t) => <StructLogger as Inspector<CTX, INTR>>::log_full(
                t,
                interpreter,
                context,
                log,
            ),
        }
    }
}

/// Access to the [`Tracer`] owned by a journal, for [`TracerInspector`].
///
/// [`Self::take_tracer`] and [`Self::restore_tracer`] come as a pair: a
/// caller detaching the tracer is expected to re-attach it once done.
pub trait TracerContainer {
    /// Detach the journal's tracer, if any.
    fn take_tracer(&mut self) -> Option<Box<Tracer>>;

    /// Re-attach a tracer detached with [`Self::take_tracer`].
    fn restore_tracer(&mut self, tracer: Option<Box<Tracer>>);
}

/// Stateless [`Inspector`] adapter for a journal-owned [`Tracer`].
///
/// The tracer must be reachable from the journal so it can follow a
/// transaction across execution contexts: a cross-runtime call spawns a
/// fresh EVM context which only receives the journal. Rather than sharing
/// the tracer between the journal and the inspector slot of the `Evm`
/// context, the journal is the tracer's single owner and this zero-sized
/// handle fills the inspector slot. Every hook briefly takes the tracer out
/// of the journal — through the `&mut CTX` the hook already receives — runs
/// it, and puts it back. Detaching the tracer while it runs keeps unique
/// borrows sound: the tracer's own hooks receive the full `&mut CTX` and
/// must not be able to reach themselves through it.
///
/// [`Inspector::selfdestruct`] is deliberately left to its default: it is
/// the only hook without a context parameter, so the journal-owned tracer
/// cannot be reached from it — and neither tracer implements it.
#[derive(Debug, Clone, Copy, Default)]
pub struct TracerInspector;

impl<CTX, INTR> Inspector<CTX, INTR> for TracerInspector
where
    CTX: ContextTr<Db: HasHost<H: StorageV1>, Journal: TracerContainer>,
    INTR: InterpreterTypes<Stack = Stack, ReturnData = ReturnDataImpl>,
{
    fn initialize_interp(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        tracer.initialize_interp(interp, context);
        context.journal_mut().restore_tracer(Some(tracer));
    }

    fn step(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        tracer.step(interp, context);
        context.journal_mut().restore_tracer(Some(tracer));
    }

    fn step_end(&mut self, interp: &mut Interpreter<INTR>, context: &mut CTX) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        tracer.step_end(interp, context);
        context.journal_mut().restore_tracer(Some(tracer));
    }

    fn call(
        &mut self,
        context: &mut CTX,
        inputs: &mut CallInputs,
    ) -> Option<CallOutcome> {
        let mut tracer = context.journal_mut().take_tracer()?;
        let outcome =
            <Tracer as Inspector<CTX, INTR>>::call(&mut tracer, context, inputs);
        context.journal_mut().restore_tracer(Some(tracer));
        outcome
    }

    fn call_end(
        &mut self,
        context: &mut CTX,
        inputs: &CallInputs,
        outcome: &mut CallOutcome,
    ) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        <Tracer as Inspector<CTX, INTR>>::call_end(&mut tracer, context, inputs, outcome);
        context.journal_mut().restore_tracer(Some(tracer));
    }

    fn create(
        &mut self,
        context: &mut CTX,
        inputs: &mut CreateInputs,
    ) -> Option<CreateOutcome> {
        let mut tracer = context.journal_mut().take_tracer()?;
        let outcome =
            <Tracer as Inspector<CTX, INTR>>::create(&mut tracer, context, inputs);
        context.journal_mut().restore_tracer(Some(tracer));
        outcome
    }

    fn create_end(
        &mut self,
        context: &mut CTX,
        inputs: &CreateInputs,
        outcome: &mut CreateOutcome,
    ) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        <Tracer as Inspector<CTX, INTR>>::create_end(
            &mut tracer,
            context,
            inputs,
            outcome,
        );
        context.journal_mut().restore_tracer(Some(tracer));
    }

    #[inline]
    fn log(&mut self, context: &mut CTX, log: Log) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        <Tracer as Inspector<CTX, INTR>>::log(&mut tracer, context, log);
        context.journal_mut().restore_tracer(Some(tracer));
    }

    fn log_full(
        &mut self,
        interpreter: &mut Interpreter<INTR>,
        context: &mut CTX,
        log: Log,
    ) {
        let Some(mut tracer) = context.journal_mut().take_tracer() else {
            return;
        };
        <Tracer as Inspector<CTX, INTR>>::log_full(
            &mut tracer,
            interpreter,
            context,
            log,
        );
        context.journal_mut().restore_tracer(Some(tracer));
    }
}

pub fn get_tracer_configuration(
    tx_hash_target: B256,
    tracer_input: Option<TracerInput>,
) -> Option<TracerInput> {
    match tracer_input {
        Some(tracer_input) => match tracer_input.tx_hash() {
            None => {
                // If there is no transaction hash, we still provide
                // the configuration to trace all transactions
                Some(tracer_input)
            }
            Some(input_hash) => {
                // If there is a transaction hash in the input
                // we only trace if the current transaction hash
                // matches the transaction hash from the input
                if input_hash == tx_hash_target {
                    Some(tracer_input)
                } else {
                    None
                }
            }
        },
        None => None,
    }
}
