// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::fmt;

use crate::{EvmJournal, MichelsonJournal};
use revm::primitives::{Address, Log, U256};
use rlp::{Decodable, DecoderError, Encodable, Rlp, RlpStream};
use tezos_ethereum::block::BlockConstants;
use tezos_smart_rollup_host::runtime::RuntimeError;
use tezos_smart_rollup_host::storage::StorageV1;
use tezosx_types::{OriginalSource, RuntimeId};

/// A single EVM call frame recorded during a cross-runtime (re-entrant)
/// EVM execution.
///
/// Mirror of `revm-etherlink`'s `CallTrace`, but carrying a **relative**
/// depth (`rel_depth`): the top frame of each recorded run is `0` and its
/// sub-frames follow contiguously. The absolute `JournalInner.depth` does
/// not restart at 0 for inner runs, so the recording side normalizes it
/// (see the inspector's `Journal` sink).
///
/// Unlike `CallTrace`, this is a plain primitive record — it is consumed
/// within the same kernel run (spliced into an outgoing trace by a later
/// MR) and is **never persisted**, so it deliberately has no RLP wire
/// format. It uses only `revm::primitives` types, so `tezosx-journal`
/// needs no dependency on `revm-etherlink` (which would cycle).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CallFrameRecord {
    pub type_: Vec<u8>,
    pub from: Address,
    /// `to` is the created contract address for CREATE / CREATE2.
    pub to: Option<Address>,
    pub value: U256,
    /// `None` when no gas limit was provided for the frame.
    pub gas: Option<u64>,
    pub gas_used: u64,
    pub input: Vec<u8>,
    /// Also holds the revert reason, if any.
    pub output: Option<Vec<u8>>,
    pub error: Option<Vec<u8>>,
    /// Logs emitted directly by this frame, each paired with its geth-style
    /// `position` (identical semantics to `CallTrace.logs`, MR L2-1822).
    pub logs: Option<Vec<(Log, u32)>>,
    /// Depth relative to the top frame of the recorded run (top frame = 0).
    pub rel_depth: u16,
}

/// One crossing's worth of recorded EVM frames, plus the groups of any
/// crossings nested inside it.
///
/// Structurally parallels [`HttpTrace`] / [`HttpTrace::inner_traces`]: the
/// group stack is pushed and popped in lockstep with `pending_http_traces`,
/// so a finalized group is 1:1 (same index) with a finalized `HttpTrace`
/// root. A crossing served by the Tezos runtime records no EVM frames and
/// simply yields an empty group.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CallFrameGroup {
    /// EVM frames recorded during this crossing's leaf EVM run(s).
    pub frames: Vec<CallFrameRecord>,
    /// Groups from crossings nested inside this one (mirrors
    /// [`HttpTrace::inner_traces`]).
    pub inner: Vec<CallFrameGroup>,
    /// Half-open range `[start, end)` of shared `JournalInner.logs`
    /// indices spanning this crossing, captured at
    /// [`TezosXJournal::record_request`] (start) and
    /// [`TezosXJournal::record_response`] (end). Lets the outgoing-NAC
    /// splice separate the gateway frame's own sentinel logs
    /// (`CrossRuntimeCallReceived`, emitted at the start of an inbound
    /// crossing) from the re-entrant child frames' own logs: the leading
    /// `end - start - <child recorded log count>` logs of a crossing's
    /// span are the gateway's, the rest are the child's. (Groups — and thus
    /// spans — only exist while HTTP tracing is on: `record_request` returns
    /// early otherwise.)
    pub log_span: (usize, usize),
}

/// Primitive-only description of an active `callTracer`, carried on the
/// journal so a re-entrant cross-runtime EVM leaf can rebuild a matching
/// `revm-etherlink` recording `TracerInput` without `tezosx-journal`
/// depending on `revm-etherlink` (which would form a dependency cycle).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CallTraceRecording {
    pub with_logs: bool,
    /// Always `false` in practice: a recording handle is only installed
    /// for a whole-tree trace (see the routing in `kernel::apply`). Kept
    /// as a field so the recording side can assert the invariant.
    pub only_top_call: bool,
}

/// Unique identifier for a cross-runtime call chain within a block.
///
/// Composed of the origin runtime and the transaction index within
/// the block. Known at journal creation time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CracId {
    /// Runtime that originated the transaction (0 = Tezos, 1 = Ethereum).
    pub origin_runtime: u8,
    /// Transaction index within the block.
    pub tx_index: u32,
}

impl CracId {
    /// Create a CracId for a given runtime and transaction index.
    pub fn new(origin_runtime: u8, tx_index: u32) -> Self {
        Self {
            origin_runtime,
            tx_index,
        }
    }

    /// Build a CracId for `runtime` with a placeholder (zero) transaction
    /// index.
    ///
    /// There is deliberately **no** `Default` impl. A CracId is only
    /// meaningful relative to an origin runtime, and a universal default
    /// silently stamped one runtime onto contexts belonging to the other:
    /// e.g. a simulated Tezos operation built from `Default` acquired an
    /// Ethereum origin, so a gateway crossing kept the EVM-form source
    /// address instead of resolving it back to the Tezos PKH and emitted the
    /// wrong `X-Tezos-CRAC-ID`. Call sites that lack a real per-block tx index
    /// — kernel-synthesized deposits, `eth_call`/`estimateGas` simulation, and
    /// tests — must still name the runtime they enter from.
    pub fn mock(runtime: RuntimeId) -> Self {
        Self::new(u8::from(runtime), 0)
    }
}

impl fmt::Display for CracId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}-{}", self.origin_runtime, self.tx_index)
    }
}

/// A single HTTP request/response pair captured during cross-runtime execution.
/// Nested calls are recorded in [inner_traces].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HttpTrace {
    pub method: String,
    pub url: String,
    pub request_headers: Vec<(String, String)>,
    pub request_body: Vec<u8>,
    pub response_status: u16,
    pub response_headers: Vec<(String, String)>,
    pub response_body: Vec<u8>,
    pub inner_traces: Vec<HttpTrace>,
}

impl Encodable for HttpTrace {
    fn rlp_append(&self, s: &mut RlpStream) {
        s.begin_list(8);
        s.append(&self.method);
        s.append(&self.url);
        // Request headers as list of 2-element lists
        s.begin_list(self.request_headers.len());
        for (k, v) in &self.request_headers {
            s.begin_list(2);
            s.append(k);
            s.append(v);
        }
        s.append(&self.request_body);
        s.append(&(self.response_status as u64).to_le_bytes().to_vec());
        // Response headers
        s.begin_list(self.response_headers.len());
        for (k, v) in &self.response_headers {
            s.begin_list(2);
            s.append(k);
            s.append(v);
        }
        s.append(&self.response_body);
        // Inner traces
        s.begin_list(self.inner_traces.len());
        for t in &self.inner_traces {
            s.append(t);
        }
    }
}

impl Decodable for HttpTrace {
    fn decode(rlp: &Rlp<'_>) -> Result<Self, DecoderError> {
        if !rlp.is_list() || rlp.item_count()? != 8 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let method: String = rlp.val_at(0)?;
        let url: String = rlp.val_at(1)?;
        let req_headers_rlp = rlp.at(2)?;
        let mut request_headers = Vec::new();
        for i in 0..req_headers_rlp.item_count()? {
            let pair = req_headers_rlp.at(i)?;
            let k: String = pair.val_at(0)?;
            let v: String = pair.val_at(1)?;
            request_headers.push((k, v));
        }
        let request_body: Vec<u8> = rlp.val_at(3)?;
        let status_bytes: Vec<u8> = rlp.val_at(4)?;
        let mut buf = [0u8; 8];
        let len = status_bytes.len().min(8);
        buf[..len].copy_from_slice(&status_bytes[..len]);
        let status = u64::from_le_bytes(buf);
        let resp_headers_rlp = rlp.at(5)?;
        let mut response_headers = Vec::new();
        for i in 0..resp_headers_rlp.item_count()? {
            let pair = resp_headers_rlp.at(i)?;
            let k: String = pair.val_at(0)?;
            let v: String = pair.val_at(1)?;
            response_headers.push((k, v));
        }
        let response_body: Vec<u8> = rlp.val_at(6)?;
        let inner_rlp = rlp.at(7)?;
        let mut inner_traces = Vec::new();
        for i in 0..inner_rlp.item_count()? {
            inner_traces.push(HttpTrace::decode(&inner_rlp.at(i)?)?);
        }
        Ok(HttpTrace {
            method,
            url,
            request_headers,
            request_body,
            response_status: status as u16,
            response_headers,
            response_body,
            inner_traces,
        })
    }
}

impl HttpTrace {
    /// Capture the request part of a trace from an `http::Request`.
    pub fn from_request(request: &http::Request<Vec<u8>>) -> Self {
        let method = request.method().to_string();
        let url = request.uri().to_string();
        let request_headers = request
            .headers()
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_str().unwrap_or("").to_string()))
            .collect();
        let request_body = request.body().clone();
        Self {
            method,
            url,
            request_headers,
            request_body,
            response_status: 0,
            response_headers: Vec::new(),
            response_body: Vec::new(),
            inner_traces: Vec::new(),
        }
    }

    /// Fill in the response part of a trace from an `http::Response`. Takes
    /// the response by reference and clones only the body it keeps, so a
    /// caller that still needs the response does not clone it up front.
    pub fn set_response(&mut self, response: &http::Response<Vec<u8>>) {
        self.response_status = response.status().as_u16();
        self.response_headers = response
            .headers()
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_str().unwrap_or("").to_string()))
            .collect();
        self.response_body = response.body().clone();
    }
}

/// The journal tracks both EVM/Michelson state changes and HTTP traces.
///
/// HTTP traces are recorded with proper nesting: when a cross-runtime call
/// triggers further cross-runtime calls, the inner calls appear in the
/// parent trace's [inner_traces] field.
#[derive(Debug, PartialEq, Eq)]
pub struct TezosXJournal {
    pub evm: EvmJournal,
    pub michelson: MichelsonJournal,
    /// Completed top-level HTTP traces.
    finalized_http_traces: Vec<HttpTrace>,
    /// Stack of in-progress traces (pending response).
    pending_http_traces: Vec<HttpTrace>,
    /// CRAC-ID for the current transaction context.
    /// Known at creation time from the origin runtime and tx index.
    crac_id: CracId,
    /// Top-level transaction originator (`tx.origin`), captured on the
    /// first outgoing gateway call and shared by both runtimes. See
    /// [`OriginalSource`].
    original_source: Option<OriginalSource>,
    /// When `false` (the default), [`record_request`] / [`record_response`]
    /// skip the request/response clones so a normal block pays nothing.
    http_trace_enabled: bool,
    /// Completed cross-runtime frame groups, one per finalized
    /// [`HttpTrace`] root and in the same order — `finalized_frame_groups`
    /// stays 1:1 with `finalized_http_traces`. Follows the exact same
    /// lifetime policy as `finalized_http_traces`: it lives on the
    /// (per-operation) [`TezosXJournal`], is never touched by
    /// [`Self::global_revert`] or [`EvmJournal::clear`], and so keeps the
    /// frames of reverted crossings — matching geth, which keeps reverted
    /// frames in the call tree.
    finalized_frame_groups: Vec<CallFrameGroup>,
    /// Stack of in-progress frame groups, one per pending crossing,
    /// maintained in lockstep with `pending_http_traces` (pushed by
    /// [`Self::record_request`], popped by [`Self::record_response`]).
    pending_frame_groups: Vec<CallFrameGroup>,
    /// Active `callTracer`, set when the current top-level transaction is
    /// being whole-tree traced. Set once per top-level tx (via
    /// [`Self::set_active_call_tracer`]) and cleared with it; re-entrant
    /// cross-runtime EVM leaves read it (to record their frames) but never
    /// overwrite it.
    active_call_tracer: Option<CallTraceRecording>,
}

impl TezosXJournal {
    /// Construct a fresh journal for one synthetic Michelson manager
    /// operation.  [`operation_hash`] is propagated to the Michelson
    /// journal where it seeds the inbound-CRAC origination nonce; it
    /// MUST be derived deterministically from `crac_id` and the
    /// originating block so two synthetic ops in the same block see
    /// distinct seeds — see
    /// [`Self::synthetic_operation_hash`] for the canonical
    /// derivation.
    /// [`outer_block`] is the originating runtime's L2 block environment.
    /// Outside a block-producing context (traces, unit tests) pass
    /// [`BlockConstants::dummy`]. The cross-runtime journal is the single
    /// place that distributes block context to each runtime's sub-journal
    /// — it forwards the block to the EVM journal at *its* creation, so an
    /// inbound CRAC serviced under this journal exposes the live block
    /// observables (`BASEFEE`, `GASLIMIT`, ...) instead of zero. New
    /// runtimes plug in by receiving the same block here, rather than the
    /// kernel reaching into a specific runtime's journal after the fact.
    pub fn new(
        crac_id: CracId,
        operation_hash: tezos_crypto_rs::hash::OperationHash,
        outer_block: BlockConstants,
    ) -> Self {
        Self {
            evm: EvmJournal::new(outer_block),
            michelson: MichelsonJournal::new(operation_hash),
            finalized_http_traces: Vec::new(),
            pending_http_traces: Vec::new(),
            crac_id,
            original_source: None,
            http_trace_enabled: false,
            finalized_frame_groups: Vec::new(),
            pending_frame_groups: Vec::new(),
            active_call_tracer: None,
        }
    }

    pub fn enable_debug_precompiles(&mut self) {
        self.evm.enable_debug_precompiles()
    }

    /// Build a journal entered from `runtime` with placeholder seeds: a zero
    /// operation hash (so origination addresses are non-deterministic — see
    /// [`Self::new`]) and [`BlockConstants::dummy`]. This reproduces what the
    /// removed `Default` impl yielded, but forces the caller to name the
    /// origin runtime so a journal can no longer be silently stamped with the
    /// wrong one (see [`CracId::mock`]). Intended for tests and the kernel
    /// contexts that genuinely lack a real tx index and block environment.
    pub fn mock(runtime: RuntimeId) -> Self {
        Self::new(
            CracId::mock(runtime),
            tezos_crypto_rs::hash::OperationHash::default(),
            BlockConstants::dummy(),
        )
    }

    /// Open a Tezos X *global* checkpoint: one cross-runtime unit of
    /// execution spanning every runtime's durable-overlay state. It
    /// bundles the per-runtime opens — the Michelson world-state frame
    /// marker and the EVM precompile layered-state checkpoint — behind a
    /// single call so a caller (e.g. the EVM `JournalTr` impl driving a
    /// call/create frame) can checkpoint the whole Tezos X state without
    /// reaching into, or naming, any individual runtime's sub-journal.
    /// New runtimes plug in here rather than at each call site.
    #[inline]
    pub fn global_checkpoint(&mut self) {
        self.michelson.push_external_checkpoint();
        self.evm.layered_state.checkpoint();
    }

    /// Commit the innermost global checkpoint opened by
    /// [`Self::global_checkpoint`]: keep this frame's durable-overlay
    /// changes across every runtime. The michelson commit is fallible
    /// (it touches durable storage); the EVM layered-state commit is an
    /// in-memory pop, so the two are independent and their order is
    /// immaterial.
    #[inline]
    pub fn global_commit<Host: StorageV1>(
        &mut self,
        host: &mut Host,
    ) -> Result<(), RuntimeError> {
        self.evm.layered_state.checkpoint_commit();
        self.michelson.commit_frame(host)
    }

    /// Revert the innermost global checkpoint opened by
    /// [`Self::global_checkpoint`]: roll back this frame's
    /// durable-overlay changes across every runtime. The michelson and
    /// EVM reverts touch disjoint state (Michelson durable storage vs the
    /// in-memory EVM overlay), so their order is immaterial.
    #[inline]
    pub fn global_revert<Host: StorageV1>(
        &mut self,
        host: &mut Host,
    ) -> Result<(), RuntimeError> {
        self.evm.layered_state.checkpoint_revert();
        self.michelson.revert_frame(host)
    }

    /// Canonical derivation for the synthetic operation hash that
    /// seeds an inbound-CRAC origination nonce.  Hashing
    /// `crac:<chain_id>:<block_number>:<crac_id>` gives every synthetic
    /// Michelson manager operation a distinct seed across operations,
    /// blocks AND chains.  This mirrors L1, where the operation hash is
    /// the hash of the signed bytes whose signature is bound to the
    /// chain id via the signing watermark — so identical operation
    /// bytes on two chains yield different op hashes (and child KT1s).
    /// Folding `chain_id` in keeps the kernel safe if the same binary
    /// runs on multiple chains (test scenarios, replays, forks).  Used
    /// by production journal-construction sites; tests that don't care
    /// about origination addresses may pass `OperationHash::default()`
    /// to [`Self::new`] directly.
    //
    // TODO: https://linear.app/tezos/issue/L2-1440
    // Tezos-originated paths also use this synthetic seed today to
    // keep the CRAC and native-Michelson origination-nonce universes
    // disjoint.  Once a single `OriginationNonce` is shared between
    // both paths inside one synthetic op, those sites can drop the
    // synthetic seed and pass the real `op.hash()` to
    // [`Self::new`], matching L1's per-operation nonce semantics.
    pub fn synthetic_operation_hash(
        crac_id: &CracId,
        chain_id: u64,
        block_number: u64,
    ) -> tezos_crypto_rs::hash::OperationHash {
        let seed = format!("cross-runtime-call:{chain_id}:{block_number}:{crac_id}");
        tezos_crypto_rs::hash::OperationHash::from(tezos_crypto_rs::blake2b::digest_256(
            seed.as_bytes(),
        ))
    }

    /// Record an HTTP request. The trace is pushed onto an internal stack;
    /// the matching [record_response] call will pop it and nest it under its
    /// parent if one exists. No-op when [`http_trace_enabled`] is unset.
    pub fn record_request(&mut self, request: &http::Request<Vec<u8>>) {
        if !self.http_trace_enabled {
            return;
        }
        self.pending_http_traces
            .push(HttpTrace::from_request(request));
        // Push the crossing's frame group in lockstep with the HttpTrace
        // stack, so a finalized frame group stays 1:1 (same index) with a
        // finalized `HttpTrace` root. Both stacks are gated by the single
        // `http_trace_enabled` flag, which a call tracer forces on (see
        // [`Self::set_active_call_tracer`]) — so whenever frames could be
        // recorded, the matching group has already been pushed here.
        // Stamp the crossing's log-span start with the current shared EVM
        // log count so the outgoing-NAC splice can later attribute the
        // leading gateway sentinel logs (see [`CallFrameGroup::log_span`]).
        let log_start = self.evm.inner.logs.len();
        self.pending_frame_groups.push(CallFrameGroup {
            log_span: (log_start, log_start),
            ..CallFrameGroup::default()
        });
    }

    /// Attach the response to the most recent pending trace and finalize it.
    /// If there is a parent trace on the stack, the completed trace becomes
    /// one of its [inner_traces]; otherwise it is added to the root list.
    /// Takes the response by reference and returns before touching it when
    /// [`http_trace_enabled`] is unset, so the caller pays no clone at all.
    pub fn record_response(&mut self, response: &http::Response<Vec<u8>>) {
        if !self.http_trace_enabled {
            return;
        }
        if let Some(mut trace) = self.pending_http_traces.pop() {
            trace.set_response(response);
            match self.pending_http_traces.last_mut() {
                Some(parent) => parent.inner_traces.push(trace),
                None => self.finalized_http_traces.push(trace),
            }
        }
        // Pop the frame group pushed by the matching `record_request`, in
        // lockstep with the HttpTrace stack above. A completed group nests
        // under its parent group (mirroring `inner_traces`) or, at the
        // root, joins `finalized_frame_groups` at the same index as its
        // finalized `HttpTrace` root.
        if let Some(mut group) = self.pending_frame_groups.pop() {
            // Close the crossing's log span at the current shared EVM log
            // count (see [`CallFrameGroup::log_span`]).
            group.log_span.1 = self.evm.inner.logs.len();
            match self.pending_frame_groups.last_mut() {
                Some(parent) => parent.inner.push(group),
                None => self.finalized_frame_groups.push(group),
            }
        }
        // The two stacks are driven by the same `http_trace_enabled` guard
        // and push/pop together, so they must always be the same depth. A
        // pop with no matching push is a lockstep bug.
        debug_assert_eq!(
            self.pending_frame_groups.len(),
            self.pending_http_traces.len(),
            "frame-group stack must stay in lockstep with the HttpTrace stack"
        );
    }

    /// Return a reference to all recorded HTTP traces.
    pub fn http_traces(&self) -> &[HttpTrace] {
        &self.finalized_http_traces
    }

    /// Append EVM frames recorded during the current crossing's leaf EVM
    /// run to that crossing's pending frame group. Called from
    /// `run_transaction` after draining a `Journal`-sink `callTracer`.
    ///
    /// A crossing is always in progress here: the enclosing gateway
    /// `serve` called [`Self::record_request`] (which pushed the group)
    /// before dispatching, and installing a call tracer forces
    /// `http_trace_enabled` on, so that push cannot have been skipped. The
    /// `debug_assert` guards the invariant; in release builds frames with
    /// no open group are dropped rather than panicking on non-static
    /// input.
    pub fn record_call_frames(&mut self, frames: Vec<CallFrameRecord>) {
        debug_assert!(
            !self.pending_frame_groups.is_empty(),
            "record_call_frames called with no crossing in progress"
        );
        if let Some(group) = self.pending_frame_groups.last_mut() {
            group.frames.extend(frames);
        }
    }

    /// All completed cross-runtime frame groups, 1:1 with [`Self::http_traces`].
    pub fn finalized_frame_groups(&self) -> &[CallFrameGroup] {
        &self.finalized_frame_groups
    }

    /// Completed cross-runtime frame groups visible at the *current scope*,
    /// i.e. the crossings that have already returned within the frame the
    /// caller is currently in:
    ///
    /// - when no crossing is in progress (`pending_frame_groups` empty), the
    ///   top-level [`Self::finalized_frame_groups`] — this is the scope of the
    ///   outer, storage-sink `callTracer` tracing an EVM-originated tx;
    /// - when a crossing is on the stack, the innermost pending crossing's
    ///   already-completed sub-groups (`pending_frame_groups.last().inner`) —
    ///   the scope of a re-entrant journal-sink `callTracer` recording a leaf.
    ///
    /// A `callTracer` at either scope splices a gateway frame's re-entrant
    /// children from the groups newly appended to this list across the frame
    /// (detected by a count delta, since one gateway POST/GET finalizes
    /// exactly one group and `resolveAddress`/`originOf` finalize none). See
    /// [`CallFrameGroup`].
    pub fn completed_groups_in_scope(&self) -> &[CallFrameGroup] {
        match self.pending_frame_groups.last() {
            Some(group) => &group.inner,
            None => &self.finalized_frame_groups,
        }
    }

    /// Drain the completed cross-runtime frame groups, leaving the journal
    /// with none. NOTE: the outgoing-NAC gateway splice deliberately does
    /// NOT drain — it reads [`Self::completed_groups_in_scope`] against a
    /// per-frame watermark, so sibling gateway frames each see only their
    /// own crossings. This drain is for whole-journal consumers that take
    /// the operation's groups exactly once (the incoming-NAC path).
    pub fn take_finalized_frame_groups(&mut self) -> Vec<CallFrameGroup> {
        std::mem::take(&mut self.finalized_frame_groups)
    }

    /// Consume the journal and return the HTTP traces.
    pub fn into_http_traces(self) -> Vec<HttpTrace> {
        self.finalized_http_traces
    }

    /// Get the CRAC-ID for this transaction context.
    pub fn crac_id(&self) -> &CracId {
        &self.crac_id
    }

    /// The captured top-level originator, or `None` before the first
    /// outgoing gateway call. See [`OriginalSource`].
    pub fn original_source(&self) -> Option<&OriginalSource> {
        self.original_source.as_ref()
    }

    /// Enable per-transaction HTTP trace capture: set from the once-per-block
    /// `http_trace_enabled` flag at apply sites, `true` on trace journals.
    pub fn set_http_trace_enabled(&mut self, enabled: bool) {
        self.http_trace_enabled = enabled;
    }

    /// Publish the active `callTracer` so re-entrant cross-runtime EVM
    /// leaves record their frames into the current pending frame group.
    ///
    /// This **forces `http_trace_enabled` on**. The frame-group stack is
    /// maintained strictly in lockstep with the HttpTrace stack (see
    /// [`Self::record_request`] / [`Self::record_response`]), and the
    /// recording design correlates *one gateway POST/GET ⇄ one newly
    /// finalized group ⇄ one `finalized_http_traces` root*. That
    /// correspondence only holds if HttpTrace recording is live whenever a
    /// tracer is: otherwise `record_request` would early-return and no
    /// group would be pushed for a crossing whose leaf then tries to
    /// record frames. Driving both stacks from the single
    /// `http_trace_enabled` flag — and turning it on here — keeps them
    /// symmetric with no separate gating. It is cheap: a handle is only
    /// installed under `debug_trace*` / simulation, never on the
    /// block-production hot path (where no tracer is present).
    pub fn set_active_call_tracer(&mut self, recording: CallTraceRecording) {
        self.active_call_tracer = Some(recording);
        self.http_trace_enabled = true;
    }

    /// The active `callTracer`, or `None` when the current transaction is
    /// not being whole-tree traced.
    pub fn active_call_tracer(&self) -> Option<CallTraceRecording> {
        self.active_call_tracer
    }

    /// Clear the active `callTracer` when its top-level run finishes.
    /// Leaves `http_trace_enabled` untouched: it may have been legitimately
    /// enabled for the block / trace journal independently of this handle.
    pub fn clear_active_call_tracer(&mut self) {
        self.active_call_tracer = None;
    }

    /// First call captures; subsequent calls are no-ops so re-entrant
    /// frames cannot overwrite the original identity.
    pub fn set_original_source(&mut self, source: OriginalSource) {
        if self.original_source.is_none() {
            self.original_source = Some(source);
        }
    }

    /// Drop the captured originator. Called when a backtracked operation's
    /// in-memory state is discarded (alongside [`EvmJournal::clear`]) so a
    /// failed operation's originator does not leak into the next one.
    pub fn reset_original_source(&mut self) {
        self.original_source = None;
    }

    /// Verify that a received CRAC-ID (from `X-Tezos-CRAC-ID` header)
    /// matches the expected one. Used for debug/consistency checks on
    /// incoming CRACs.
    pub fn verify_crac_id(&self, received: &str) -> Result<(), anyhow::Error> {
        let expected = self.crac_id.to_string();
        if received == expected {
            Ok(())
        } else {
            Err(anyhow::anyhow!(
                "cross-runtime call ID mismatch: expected '{}', received '{}'",
                expected,
                received
            ))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use revm::primitives::{Address, U256};
    use tezosx_types::RuntimeId;

    fn test_crac_id() -> CracId {
        CracId {
            origin_runtime: 1,
            tx_index: 42,
        }
    }

    fn fresh_journal() -> TezosXJournal {
        TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            BlockConstants::dummy(),
        )
    }

    fn eth_origin(evm: &str) -> OriginalSource {
        OriginalSource::new(RuntimeId::Ethereum, evm.to_string())
    }

    #[test]
    fn test_original_source_starts_unset() {
        let journal = fresh_journal();
        assert_eq!(journal.original_source(), None);
    }

    #[test]
    fn test_original_source_first_set_wins() {
        let mut journal = fresh_journal();
        let eoa = eth_origin("0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee");
        let intermediate = eth_origin("0xcccccccccccccccccccccccccccccccccccccccc");

        journal.set_original_source(eoa.clone());
        assert_eq!(journal.original_source(), Some(&eoa));

        journal.set_original_source(intermediate);
        assert_eq!(journal.original_source(), Some(&eoa));
    }

    #[test]
    fn test_original_source_round_trips_through_journal() {
        let mut journal = fresh_journal();
        let tz_origin = OriginalSource::new(
            RuntimeId::Tezos,
            "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx".to_string(),
        );
        journal.set_original_source(tz_origin.clone());
        assert_eq!(journal.original_source(), Some(&tz_origin));
    }

    #[test]
    fn test_reset_original_source() {
        let mut journal = fresh_journal();
        let eoa = eth_origin("0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee");
        journal.set_original_source(eoa.clone());
        assert_eq!(journal.original_source(), Some(&eoa));

        journal.reset_original_source();
        assert_eq!(journal.original_source(), None);

        // After a reset the next first-set wins again.
        let next_eoa = eth_origin("0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
        journal.set_original_source(next_eoa.clone());
        assert_eq!(journal.original_source(), Some(&next_eoa));
    }

    // Golden vector for `synthetic_operation_hash`.
    //
    // Pins the digest of the seed `crac:1:2:3-4` so any drift in the
    // format template, `CracId::Display`, or the digest function
    // surfaces here rather than only via Tezt regressions watching
    // KT1 churn.  Regenerate by running this test and copying the
    // bytes printed in the failure message.
    #[test]
    fn test_synthetic_operation_hash_golden() {
        let hash = TezosXJournal::synthetic_operation_hash(
            &CracId::new(3, 4),
            /* chain_id = */ 1,
            /* block_number = */ 2,
        );
        // blake2b-256(b"cross-runtime-call:1:2:3-4")
        let expected = tezos_crypto_rs::hash::OperationHash::from([
            0x6d, 0xfd, 0xd4, 0xf4, 0x11, 0x20, 0xf9, 0x8c, 0x2a, 0xfd, 0x88, 0x87, 0x40,
            0x4d, 0x44, 0xd4, 0xa0, 0x28, 0x65, 0x3c, 0xba, 0x0f, 0xdf, 0xde, 0xb7, 0x4e,
            0xfb, 0x3c, 0x20, 0x5e, 0x42, 0xbf,
        ]);
        assert_eq!(
            hash,
            expected,
            "synthetic_operation_hash drifted from golden vector; got {:02x?}",
            hash.as_ref()
        );
    }

    #[test]
    fn test_crac_id_available_from_creation() {
        let journal = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        assert_eq!(journal.crac_id().origin_runtime, 1);
        assert_eq!(journal.crac_id().tx_index, 42);
        assert_eq!(journal.crac_id().to_string(), "1-42");
    }

    #[test]
    fn test_verify_crac_id_matching() {
        let journal = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        assert!(journal.verify_crac_id("1-42").is_ok());
    }

    #[test]
    fn test_verify_crac_id_mismatch() {
        let journal = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        assert!(journal.verify_crac_id("0-99").is_err());
    }

    #[test]
    fn test_crac_id_display() {
        let id = CracId {
            origin_runtime: 0,
            tx_index: 7,
        };
        assert_eq!(id.to_string(), "0-7");
    }

    #[test]
    fn test_crac_id_is_stable() {
        let j1 = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        let j2 = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        assert_eq!(j1.crac_id(), j2.crac_id());
    }

    #[test]
    fn test_record_request_and_response() {
        let mut journal = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        journal.set_http_trace_enabled(true);

        let request = http::Request::builder()
            .method("POST")
            .uri("http://tezos/KT1abc/transfer")
            .header("X-Tezos-Sender", "KT1sender")
            .header("X-Tezos-Amount", "1.5")
            .body(vec![1, 2, 3])
            .unwrap();

        journal.record_request(&request);
        assert_eq!(journal.http_traces().len(), 0); // still pending

        let response = http::Response::builder()
            .status(200)
            .header("X-Tezos-Gas-Consumed", "500")
            .body(vec![4, 5, 6])
            .unwrap();

        journal.record_response(&response);
        assert_eq!(journal.http_traces().len(), 1);
        assert_eq!(journal.http_traces()[0].method, "POST");
        assert_eq!(journal.http_traces()[0].url, "http://tezos/KT1abc/transfer");
        assert_eq!(journal.http_traces()[0].response_status, 200);
        assert_eq!(journal.http_traces()[0].response_body, vec![4, 5, 6]);
        assert!(journal.http_traces()[0]
            .response_headers
            .iter()
            .any(|(k, v)| k == "x-tezos-gas-consumed" && v == "500"));
    }

    #[test]
    fn test_nested_traces() {
        let mut journal = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        journal.set_http_trace_enabled(true);

        // Outer call: EVM → Tezos
        let req1 = http::Request::builder()
            .uri("http://tezos/KT1first/default")
            .body(vec![])
            .unwrap();
        journal.record_request(&req1);

        // Inner call: Tezos → EVM (nested inside the first call)
        let req2 = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req2);

        // Inner response comes first (stack order)
        let resp2 = http::Response::builder().status(200).body(vec![]).unwrap();
        journal.record_response(&resp2);

        // Outer response
        let resp1 = http::Response::builder().status(200).body(vec![]).unwrap();
        journal.record_response(&resp1);

        // Only one root trace, with the inner call nested
        assert_eq!(journal.http_traces().len(), 1);
        assert_eq!(
            journal.http_traces()[0].url,
            "http://tezos/KT1first/default"
        );
        assert_eq!(journal.http_traces()[0].inner_traces.len(), 1);
        assert_eq!(
            journal.http_traces()[0].inner_traces[0].url,
            "http://ethereum/0xabc"
        );
    }

    /// With tracing off (the default), `record_*` must be no-ops so a normal
    /// block never pays the request/response clone — regression guard L2-1732.
    #[test]
    fn test_record_skipped_when_http_trace_disabled() {
        let mut journal = TezosXJournal::new(
            test_crac_id(),
            tezos_crypto_rs::hash::OperationHash::default(),
            tezos_ethereum::block::BlockConstants::dummy(),
        );
        // Left at the default (`false`): no `set_http_trace_enabled`.

        let request = http::Request::builder()
            .method("POST")
            .uri("http://tezos/KT1abc/transfer")
            .body(vec![1, 2, 3])
            .unwrap();
        journal.record_request(&request);
        let response = http::Response::builder()
            .status(200)
            .body(vec![4, 5, 6])
            .unwrap();
        journal.record_response(&response);

        assert_eq!(journal.http_traces().len(), 0);
    }

    // ── cross-runtime frame-group recording ──────────────────────────────

    fn frame(rel_depth: u16) -> CallFrameRecord {
        CallFrameRecord {
            type_: b"CALL".to_vec(),
            from: Address::from([0x11; 20]),
            to: Some(Address::from([0x22; 20])),
            value: U256::ZERO,
            gas: Some(100),
            gas_used: 50,
            input: vec![1, 2, 3],
            output: Some(vec![4]),
            error: None,
            logs: None,
            rel_depth,
        }
    }

    /// The frame-group stack pushes/pops in lockstep with the HttpTrace
    /// stack, so a finalized group is 1:1 with a finalized `HttpTrace`
    /// root and nested crossings nest their groups under `inner`
    /// (mirroring `inner_traces`). `rel_depth` is preserved verbatim.
    #[test]
    fn test_frame_groups_mirror_http_trace_nesting() {
        let mut journal = fresh_journal();
        journal.set_http_trace_enabled(true);

        // Outer crossing.
        let req1 = http::Request::builder()
            .uri("http://tezos/KT1/x")
            .body(vec![])
            .unwrap();
        journal.record_request(&req1);
        journal.record_call_frames(vec![frame(0)]);

        // Inner crossing, nested inside the outer one.
        let req2 = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req2);
        journal.record_call_frames(vec![frame(0), frame(1)]);

        let resp = http::Response::builder().status(200).body(vec![]).unwrap();
        // Inner response first (stack order), then outer.
        journal.record_response(&resp);
        journal.record_response(&resp);

        // One finalized root group, 1:1 with the single finalized HttpTrace.
        assert_eq!(journal.http_traces().len(), 1);
        let groups = journal.finalized_frame_groups();
        assert_eq!(groups.len(), 1);
        assert_eq!(groups[0].frames.len(), 1);
        assert_eq!(groups[0].frames[0].rel_depth, 0);
        assert_eq!(groups[0].inner.len(), 1);
        assert_eq!(groups[0].inner[0].frames.len(), 2);
        assert_eq!(groups[0].inner[0].frames[1].rel_depth, 1);
    }

    /// With HTTP tracing off and no tracer, neither stack records — so a
    /// normal block pays nothing and the two stacks stay symmetric.
    #[test]
    fn test_no_frame_group_when_http_trace_disabled() {
        let mut journal = fresh_journal();
        let req = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req);
        let resp = http::Response::builder().status(200).body(vec![]).unwrap();
        journal.record_response(&resp);
        assert!(journal.finalized_frame_groups().is_empty());
        assert!(journal.http_traces().is_empty());
    }

    /// Policy check: cross-runtime frame groups follow `HttpTrace` — they
    /// live on the `TezosXJournal` and are NOT cleared by
    /// [`EvmJournal::clear`] (nor by `global_revert`, which only rolls back
    /// per-runtime durable overlays). A reverted crossing (400 response)
    /// keeps its recorded frames, matching geth's treatment of reverted
    /// frames in the call tree.
    #[test]
    fn test_frame_groups_survive_evm_journal_clear() {
        let mut journal = fresh_journal();
        journal.set_http_trace_enabled(true);
        let req = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req);
        journal.record_call_frames(vec![frame(0)]);
        // A reverting crossing still finalizes its (kept) frames.
        let resp = http::Response::builder().status(400).body(vec![]).unwrap();
        journal.record_response(&resp);
        assert_eq!(journal.finalized_frame_groups().len(), 1);

        journal.evm.clear();
        assert_eq!(
            journal.finalized_frame_groups().len(),
            1,
            "frame groups must survive EvmJournal::clear"
        );
        assert_eq!(journal.finalized_frame_groups()[0].frames.len(), 1);
    }

    /// `active_call_tracer` set/clear lifecycle, and the invariant that
    /// installing a handle forces HTTP-trace recording live (so the
    /// frame-group stack is maintained).
    #[test]
    fn test_active_call_tracer_lifecycle() {
        let mut journal = fresh_journal();
        assert_eq!(journal.active_call_tracer(), None);

        journal.set_active_call_tracer(CallTraceRecording {
            with_logs: true,
            only_top_call: false,
        });
        let rec = journal.active_call_tracer().unwrap();
        assert!(rec.with_logs);
        assert!(!rec.only_top_call);

        // The handle forced `http_trace_enabled` on: a crossing now records
        // an HttpTrace (and a paired frame group) even though
        // `set_http_trace_enabled` was never called.
        let req = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req);
        let resp = http::Response::builder().status(200).body(vec![]).unwrap();
        journal.record_response(&resp);
        assert_eq!(journal.http_traces().len(), 1);
        assert_eq!(journal.finalized_frame_groups().len(), 1);

        journal.clear_active_call_tracer();
        assert_eq!(journal.active_call_tracer(), None);
    }

    /// `take_finalized_frame_groups` drains the groups and leaves none.
    #[test]
    fn test_take_finalized_frame_groups_drains() {
        let mut journal = fresh_journal();
        journal.set_http_trace_enabled(true);
        let req = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req);
        journal.record_call_frames(vec![frame(0)]);
        let resp = http::Response::builder().status(200).body(vec![]).unwrap();
        journal.record_response(&resp);

        let drained = journal.take_finalized_frame_groups();
        assert_eq!(drained.len(), 1);
        assert!(journal.finalized_frame_groups().is_empty());
    }

    /// Each crossing records a `[start, end)` log span, and
    /// `completed_groups_in_scope` returns the innermost pending crossing's
    /// completed sub-groups while a crossing is on the stack, then the
    /// top-level finalized groups once it returns. This is what the
    /// outgoing-NAC splice keys on to separate a gateway frame's sentinel
    /// logs from its re-entrant children's own logs.
    #[test]
    fn test_frame_group_log_span_and_scope() {
        use revm::primitives::{Bytes, LogData};
        let mut journal = fresh_journal();
        journal.set_http_trace_enabled(true);
        let dummy_log = || Log {
            address: Address::from([0x33; 20]),
            data: LogData::new_unchecked(vec![], Bytes::new()),
        };

        // No crossing in progress: scope is the (empty) finalized list.
        assert!(journal.completed_groups_in_scope().is_empty());

        // Outer crossing opens at log index 0.
        let req = http::Request::builder()
            .uri("http://tezos/KT1/x")
            .body(vec![])
            .unwrap();
        journal.record_request(&req);
        // Inside the outer crossing, scope is the outer group's inner list.
        assert!(journal.completed_groups_in_scope().is_empty());

        // A gateway sentinel log emitted before the inner crossing.
        journal.evm.inner.logs.push(dummy_log());
        // Inner crossing opens at log index 1.
        let req2 = http::Request::builder()
            .uri("http://ethereum/0xabc")
            .body(vec![])
            .unwrap();
        journal.record_request(&req2);
        journal.record_call_frames(vec![frame(0)]);
        // A child log emitted during the inner crossing.
        journal.evm.inner.logs.push(dummy_log());
        let resp = http::Response::builder().status(200).body(vec![]).unwrap();
        journal.record_response(&resp);

        // The inner crossing's completed group is now visible in scope with
        // span [1, 2): index 1 = the child log emitted inside it.
        let scope = journal.completed_groups_in_scope();
        assert_eq!(scope.len(), 1);
        assert_eq!(scope[0].log_span, (1, 2));

        // A trailing gateway sentinel, then the outer crossing returns.
        journal.evm.inner.logs.push(dummy_log());
        journal.record_response(&resp);

        // No crossing in progress: scope is the finalized top-level group.
        let finalized = journal.completed_groups_in_scope();
        assert_eq!(finalized.len(), 1);
        assert_eq!(finalized[0].log_span, (0, 3));
        assert_eq!(finalized[0].inner.len(), 1);
        assert_eq!(finalized[0].inner[0].log_span, (1, 2));
    }

    #[test]
    fn test_http_trace_rlp_roundtrip() {
        let trace = HttpTrace {
            method: "POST".to_string(),
            url: "http://tezos/KT1abc/transfer".to_string(),
            request_headers: vec![
                ("X-Tezos-Sender".to_string(), "KT1sender".to_string()),
                ("X-Tezos-Amount".to_string(), "1.5".to_string()),
            ],
            request_body: vec![1, 2, 3],
            response_status: 200,
            response_headers: vec![(
                "X-Tezos-Gas-Consumed".to_string(),
                "500".to_string(),
            )],
            response_body: vec![4, 5, 6],
            inner_traces: vec![],
        };

        let encoded = rlp::encode(&trace);
        let decoded: HttpTrace = rlp::decode(&encoded).unwrap();
        assert_eq!(trace, decoded);
    }

    #[test]
    fn test_http_trace_with_inner_traces_rlp_roundtrip() {
        let trace = HttpTrace {
            method: "POST".to_string(),
            url: "http://tezos/KT1a/default".to_string(),
            request_headers: vec![],
            request_body: vec![],
            response_status: 200,
            response_headers: vec![],
            response_body: vec![10, 20],
            inner_traces: vec![HttpTrace {
                method: "POST".to_string(),
                url: "http://ethereum/0xdef".to_string(),
                request_headers: vec![("X-Tezos-Sender".to_string(), "KT1x".to_string())],
                request_body: vec![0xab],
                response_status: 400,
                response_headers: vec![],
                response_body: vec![],
                inner_traces: vec![],
            }],
        };

        let encoded = rlp::encode(&trace);
        let decoded: HttpTrace = rlp::decode(&encoded).unwrap();
        assert_eq!(trace, decoded);
    }

    #[test]
    fn test_http_trace_list_rlp_roundtrip() {
        let traces = vec![
            HttpTrace {
                method: "POST".to_string(),
                url: "http://tezos/KT1a/default".to_string(),
                request_headers: vec![],
                request_body: vec![],
                response_status: 200,
                response_headers: vec![],
                response_body: vec![10, 20],
                inner_traces: vec![],
            },
            HttpTrace {
                method: "POST".to_string(),
                url: "http://ethereum/0xdef".to_string(),
                request_headers: vec![("X-Tezos-Sender".to_string(), "KT1x".to_string())],
                request_body: vec![0xab],
                response_status: 400,
                response_headers: vec![],
                response_body: vec![],
                inner_traces: vec![],
            },
        ];

        let mut stream = rlp::RlpStream::new_list(traces.len());
        for t in &traces {
            stream.append(t);
        }
        let encoded = stream.out();

        let rlp = Rlp::new(&encoded);
        let decoded: Vec<HttpTrace> = rlp.as_list().unwrap();
        assert_eq!(traces, decoded);
    }
}
