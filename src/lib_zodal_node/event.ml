(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Internal events of the post-quantum (ZODA) DAL node daemon. *)

include Internal_event.Simple

let section = ["zodal-node"]

let starting_node =
  declare_0
    ~section
    ~name:"zodal_starting_node"
    ~msg:"starting the post-quantum (ZODA) DAL node"
    ~level:Notice
    ()

let node_is_ready =
  declare_1
    ~section
    ~name:"zodal_node_is_ready"
    ~msg:"the ZODA DAL node is ready, following Layer 1 at {endpoint}"
    ~level:Notice
    ("endpoint", Data_encoding.string)

let p2p_server_ready =
  declare_1
    ~section
    ~name:"zodal_p2p_server_ready"
    ~msg:"the P2P server is listening on {point}"
    ~level:Notice
    ("point", Data_encoding.string)

let rpc_server_ready =
  declare_1
    ~section
    ~name:"zodal_rpc_server_ready"
    ~msg:"the RPC server is listening on {addr}"
    ~level:Notice
    ("addr", Data_encoding.string)

let joined_topic =
  (* [~pp1:Format.pp_print_string] prints the description in full: without it the
     default parameter printer clips any inline string past 64 chars with an
     [[...]] ellipsis (see {!Internal_event}), cutting the message mid-word. *)
  declare_1
    ~section
    ~name:"zodal_joined_topic"
    ~msg:"joined gossip topics: {topic}"
    ~level:Notice
    ~pp1:Format.pp_print_string
    ("topic", Data_encoding.string)

let published_commitment =
  declare_3
    ~section
    ~name:"zodal_published_commitment"
    ~msg:
      "injected publish-commitment for slot {slot_index}; operation {op_hash}; \
       seeded at level {level}"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("op_hash", Operation_hash.encoding)

let publication_failed =
  declare_2
    ~section
    ~name:"zodal_publication_failed"
    ~msg:
      "failed to publish a dummy slot (content seeded at level {level}): \
       {error}"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

(* ── Trap denunciations (HLP step 12) ────────────────────────────────────── *)

(* The network-visible verdict of the accuser, logged at Notice (a step
   deliverable — ZODA agent rules §4). *)
let trap_denunciation_injected =
  declare_4
    ~section
    ~name:"zodal_trap_denunciation_injected"
    ~msg:
      "injected trap denunciation against {delegate} for slot {slot_index} \
       published at {published_level} (op {op_hash})"
    ~level:Notice
    ("delegate", Signature.Public_key_hash.encoding)
    ("slot_index", Data_encoding.int31)
    ("published_level", Data_encoding.int32)
    ("op_hash", Operation_hash.encoding)

let trap_denunciation_failed =
  declare_3
    ~section
    ~name:"zodal_trap_denunciation_failed"
    ~msg:
      "failed to inject trap denunciation against {delegate} for slot \
       {slot_index}: {error}"
    ~level:Warning
    ~pp3:Error_monad.pp_print_trace
    ("delegate", Signature.Public_key_hash.encoding)
    ("slot_index", Data_encoding.int31)
    ("error", Error_monad.trace_encoding)

(* Self-accusation: one of our own registered attesters attested a slot for
   which the node holds a trap line it was assigned. Either the node surfaced a
   trapped slot as attestable, or the baker attested without consulting it — a
   bug worth surfacing. We do not denounce our own delegate (other nodes'
   accusers will); logged at Notice. *)
let own_attester_attested_trap =
  declare_2
    ~section
    ~name:"zodal_own_attester_attested_trap"
    ~msg:
      "our registered attester {delegate} attested slot {slot_index} while \
       holding a trap line for it; not self-denouncing (other nodes will)"
    ~level:Notice
    ("delegate", Signature.Public_key_hash.encoding)
    ("slot_index", Data_encoding.int31)

(* The accuser pass for a finalized block could not read its inputs from L1
   (attestations / rights). Best-effort: the pass is retried next block. *)
let accuser_failed =
  declare_2
    ~section
    ~name:"zodal_accuser_failed"
    ~msg:"the trap accuser could not run for finalized level {level}: {error}"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

let seen_window_too_short =
  declare_2
    ~section
    ~name:"zodal_seen_window_too_short"
    ~msg:
      "gossip seen-window (~{seen_window_levels} levels) does not outlast the \
       publication-bundle retention ({retention_levels} levels): a stale line \
       re-delivered after the seen-cache lapses could be re-validated and \
       re-amplified"
    ~level:Warning
    ("seen_window_levels", Data_encoding.int31)
    ("retention_levels", Data_encoding.int31)

let published_headers_rpc_failed =
  declare_2
    ~section
    ~name:"zodal_published_headers_rpc_failed"
    ~msg:
      "reading the published slot headers at level {level} failed with a Layer \
       1 RPC error: {error}"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

(* One of the three per-slot attestability inputs failed to load. Each is fetched
   from Layer 1 (topic assignment, publication bundle) or checked locally (proof
   vectors); a silent failure of any of them was the live-shownet empty-bitset
   trap, so they are surfaced at Warning. *)

let topic_assignment_unavailable =
  declare_1
    ~section
    ~name:"zodal_topic_assignment_unavailable"
    ~msg:
      "could not read the DAL line-topic assignment around level {level}: the \
       Layer 1 RPC failed; the attester's line-topic subscription was left \
       unchanged this head"
    ~level:Warning
    ("level", Data_encoding.int32)

(* The verdict-path sibling of {!topic_assignment_unavailable}: the committee
   assignment that keys the attestability verdict is read at the slot's *committee*
   level [published_level + attestation_lag - 1] — a *future* level — whereas the
   subscription reconcile probes a band around the finalized level and survives on
   its current-level probe. So a topic-assignment RPC that resolves the current
   level but not the future committee level leaves subscription (and line receipt)
   working while the verdict is silently never computed: [committee_assignment_for]
   returns [None] and {!Daemon.notify_attestable} returns before the seam runs.
   Surface it at Warning (deduped per committee level); carries the underlying
   trace so the exact failure is visible. *)
let verdict_assignment_unavailable =
  declare_2
    ~section
    ~name:"zodal_verdict_assignment_unavailable"
    ~msg:
      "could not read the DAL committee assignment at committee level {level} \
       (published_level + attestation_lag - 1): {error}; no attestability \
       verdict can be computed for slots attested at this level"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

let published_commitments_unavailable =
  declare_2
    ~section
    ~name:"zodal_published_commitments_unavailable"
    ~msg:
      "could not recover the publication bundles at level {level}: {error}; \
       lines received for slots published here cannot be verified"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

(* DAL skip-list cells tracked at a finalized head (step 15, Gap 1a): how many
   confirmed-slots cells the node cached from L1 for serving the rollup's
   page-refutation walk. Debug — internal plumbing, one line per head with DAL
   activity; the network-visible refutation events live in the rollup node. *)
let skip_list_cells_tracked =
  declare_2
    ~section
    ~name:"zodal_skip_list_cells_tracked"
    ~msg:
      "tracked {count} DAL skip-list cell(s) from the finalized block at level \
       {level} (for refutation-proof serving)"
    ~level:Debug
    ("count", Data_encoding.int31)
    ("level", Data_encoding.int32)

(* The [skip_list_cells_of_level] read failed at a finalized head. Warning: the
   node cannot cache that level's cells, so a refutation walk crossing this level
   could be under-served; retried on the next head. A level with no cells returns
   an empty list, not an error, so an error here is a genuine L1 RPC failure. *)
let skip_list_cells_unavailable =
  declare_2
    ~section
    ~name:"zodal_skip_list_cells_unavailable"
    ~msg:
      "could not read the DAL skip-list cells at level {level}: {error}; a \
       refutation walk crossing this level may be under-served"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

let invalid_proof_vectors =
  declare_2
    ~section
    ~name:"zodal_invalid_proof_vectors"
    ~msg:
      "slot {slot_index} published at level {level}: proof vectors fail the \
       slot-global cross-check (a mis-encoded or malicious producer); the node \
       vouches for neither dimension"
    ~level:Warning
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)

let broadcast_proof_vecs =
  declare_2
    ~section
    ~name:"zodal_broadcast_proof_vecs"
    ~msg:
      "broadcast proof vectors for slot {slot_index} published at level {level}"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)

let broadcast_lines =
  declare_3
    ~section
    ~name:"zodal_broadcast_lines"
    ~msg:
      "broadcast {count} lines (rows + columns) for slot {slot_index} \
       published at level {level}"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("count", Data_encoding.int31)
    ("level", Data_encoding.int32)

let line_stored =
  declare_3
    ~section
    ~name:"zodal_line_stored"
    ~msg:"stored {kind} line {index} of slot {slot_index} received over gossip"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("kind", Data_encoding.string)
    ("index", Data_encoding.int31)

(* On-disk retention of the line store, logged at Notice: it is
   network-visible operational state (how much disk the node holds), pruned on
   each finalized head at the [Window.line_retention] floor — deliberately far
   older than the in-memory publication bundle GC floor (see {!Window.line_retention}). *)
let lines_pruned =
  declare_2
    ~section
    ~name:"zodal_lines_pruned"
    ~msg:
      "pruned {count} slot(s) with published level below {level} from the line \
       store"
    ~level:Notice
    ("count", Data_encoding.int31)
    ("level", Data_encoding.int32)

(* A slot directory could not be removed during pruning. Logged at Error: the
   [line_retention] floor makes pruning-vs-write races practically impossible
   (see {!Window.line_retention}), so a failure here is unexpected and warrants
   attention — the store keeps the directory and retries on the next head. *)
let lines_pruned_failed =
  declare_2
    ~section
    ~name:"zodal_lines_pruned_failed"
    ~msg:
      "could not prune the line store below level {level}: {error}; disk usage \
       may keep growing until the next successful pass"
    ~level:Error
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

(* In-memory retention of the produced/reconstructed slot cache, logged at Notice
   alongside {!lines_pruned}: it is network-visible operational state (how much
   memory the node holds in prover handles), evicted on each finalized head at the
   [Window.slot_cache_retention] floor (steps 14-15, Gap 4). *)
let slot_cache_gc =
  declare_2
    ~section
    ~name:"zodal_slot_cache_gc"
    ~msg:
      "evicted {count} slot(s) with published level below {level} from the \
       in-memory slot cache"
    ~level:Notice
    ("count", Data_encoding.int31)
    ("level", Data_encoding.int32)

(* On-disk retention of the compact slot-payload store, logged at Notice alongside
   {!lines_pruned}: how much disk the node holds in slot payloads, pruned each
   finalized head at the [Window.slot_payload_retention] floor (steps 14-15). *)
let slot_payload_pruned =
  declare_2
    ~section
    ~name:"zodal_slot_payload_pruned"
    ~msg:
      "pruned {count} slot payload(s) with published level below {level} from \
       the payload store"
    ~level:Notice
    ("count", Data_encoding.int31)
    ("level", Data_encoding.int32)

let slot_payload_pruned_failed =
  declare_2
    ~section
    ~name:"zodal_slot_payload_pruned_failed"
    ~msg:
      "could not prune the slot-payload store below level {level}: {error}; \
       disk usage may keep growing until the next successful pass"
    ~level:Error
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

(* The DAL-page refutation window learned from L1 at startup (steps 14-15): an
   operator retains a produced/reconstructed slot for ~2x this. Logged at Notice —
   network-visible operational state (how long the node will serve a slot). *)
let refutation_period_learned =
  declare_1
    ~section
    ~name:"zodal_refutation_period_learned"
    ~msg:
      "DAL-page refutation window learned from L1: {period} levels (an \
       operator retains produced slots for ~2x this)"
    ~level:Notice
    ("period", Data_encoding.int31)

(* The smart-rollup constants needed to size the refutation retention were
   unreadable; the node falls back to the flat non-operator retention floor rather
   than blocking startup. Logged at Warning: an operator so configured cannot
   defend a refutation opened beyond that floor. *)
let refutation_period_unavailable =
  declare_0
    ~section
    ~name:"zodal_refutation_period_unavailable"
    ~msg:
      "could not read the smart-rollup refutation constants from L1; slot \
       retention falls back to the default floor"
    ~level:Warning
    ()

let proof_vecs_stored =
  declare_2
    ~section
    ~name:"zodal_proof_vecs_stored"
    ~msg:
      "cached proof vectors of slot {slot_index} published at level {level} \
       received over gossip"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)

let subscription_updated =
  declare_2
    ~section
    ~name:"zodal_subscription_updated"
    ~msg:
      "line-topic subscription updated at level {level}: {count} topic indices \
       joined (per slot)"
    ~level:Notice
    ("level", Data_encoding.int32)
    ("count", Data_encoding.int31)

let attestable_slot =
  (* Notice, not Debug: this is the node's per-slot verdict — the one observable
     line that tells whether an attester can vouch a slot's dimensions — and it is
     emitted only when the verdict {e changes} (see {!Daemon}'s [emit], which
     de-dups against [attestable_state]), so it stays low-volume at the default
     log level. *)
  declare_4
    ~section
    ~name:"zodal_attestable_slot"
    ~msg:
      "slot {slot_index} published at level {level} attestability: row={row}, \
       col={col}"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("row", Data_encoding.bool)
    ("col", Data_encoding.bool)

let cannot_attest_because_of_trap =
  declare_5
    ~section
    ~name:"zodal_cannot_attest_because_of_trap"
    ~msg:
      "not attesting the {dimension} dimension of slot {slot_index} at level \
       {level} for {delegate}: line {line_index} is a trap"
    ~level:Info
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("dimension", Data_encoding.string)
    ("line_index", Data_encoding.int31)
    ("delegate", Data_encoding.string)

let trap_check_failure =
  declare_5
    ~section
    ~name:"zodal_trap_check_failure"
    ~msg:
      "trap check failed (assuming the worst: a trap) for the {dimension} \
       dimension of slot {slot_index} at level {level}, line {line_index}, \
       delegate {delegate}"
    ~level:Warning
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("dimension", Data_encoding.string)
    ("line_index", Data_encoding.int31)
    ("delegate", Data_encoding.string)

let trap_check =
  (* Fires once per invocation of {!Attestable.dimension_has_trap}, i.e. every
     time a vouched dimension is re-scanned for traps (all [t = |T_A|] assigned
     lines re-read + re-hashed). The verdict cannot change once the accountable
     set is complete, so a high rate here is redundant work — the signal that the
     per-arrival trap re-check should be memoized per [(slot, dimension, pkh)]
     (see {!Daemon.emit_attestable_event}). Info so it is observable without
     debug logging. *)
  declare_4
    ~section
    ~name:"zodal_trap_check"
    ~msg:
      "checking traps on the {dimension} dimension of slot {slot_index} at \
       level {level} for {delegate}"
    ~level:Info
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("dimension", Data_encoding.string)
    ("delegate", Data_encoding.string)

let attestable_progress =
  (* Per-delegate, per-slot coverage trace: how many of a delegate's assigned
     lines have been received and proximity-verified so far, out of its total
     assignment on each dimension. The verdict ({!attestable_slot}) only flips to
     [true] once a dimension reaches [t/t]; this line shows the approach (and,
     when it stalls below [t], pinpoints that some assigned lines never arrived). *)
  declare_6
    ~section
    ~name:"zodal_attestable_progress"
    ~msg:
      "attestability progress for {delegate} slot {slot_index} published at \
       level {published_level}: {rows}/{total} rows, {cols}/{total} cols \
       verified"
    ~level:Info
    ~pp1:Signature.Public_key_hash.pp_short
    ("delegate", Signature.Public_key_hash.encoding)
    ("slot_index", Data_encoding.int31)
    ("published_level", Data_encoding.int32)
    ("rows", Data_encoding.int31)
    ("cols", Data_encoding.int31)
    ("total", Data_encoding.int31)

let no_assignment =
  declare_2
    ~section
    ~name:"zodal_no_assignment"
    ~msg:
      "delegate {delegate} is not in the DAL committee at level \
       {committee_level}: it attests no slot for that committee (distinct from \
       \"in committee, lines still pending\")"
    ~level:Info
    ~pp1:Signature.Public_key_hash.pp_short
    ("delegate", Signature.Public_key_hash.encoding)
    ("committee_level", Data_encoding.int32)

let layer1_new_head =
  declare_1
    ~section
    ~name:"zodal_layer1_new_head"
    ~msg:"new Layer 1 head at level {level}"
    ~level:Notice
    ("level", Data_encoding.int32)

(* Emitted once the finalized data for a head has been {e fully} processed --
   dissemination, self-storage and the attestation verdict all done. [level] is
   the head level (the processed finalized level + 2, Tenderbake 2-block
   finality). Unlike {!layer1_new_head} (which fires per raw head at the {e
   start} of processing), this fires once per finalized level and, after the
   node has lagged, also for a gap-filled level whose head was never observed
   live. Lets a test pace baking to the node so a slot is vouched for within its
   attestation-lag window. *)
let layer1_head_processed =
  declare_1
    ~section
    ~name:"zodal_layer1_head_processed"
    ~msg:"finished processing Layer 1 head at level {level}"
    ~level:Notice
    ("level", Data_encoding.int32)

(* Emitted by {!Crawler} when it cannot walk back to a finalized block's
   predecessor while tracking finalized heads; non-fatal (the level is retried
   from the next head). *)
let crawler_failed_to_fetch_block =
  declare_2
    ~section
    ~name:"zodal_crawler_failed_to_fetch_block"
    ~msg:
      "failed to fetch the Layer 1 block at level {level} while tracking \
       finalized heads: {error}"
    ~level:Warning
    ~pp2:Error_monad.pp_print_trace
    ("level", Data_encoding.int32)
    ("error", Error_monad.trace_encoding)

let shutting_down =
  declare_0
    ~section
    ~name:"zodal_shutting_down"
    ~msg:"shutting down the ZODA DAL node"
    ~level:Notice
    ()

(* Line amplification (step 13). *)

let amplification_started =
  declare_3
    ~section
    ~name:"zodal_amplification_started"
    ~msg:
      "amplifying slot {slot_index} at level {level}: reconstructing the \
       square from {dimension} lines"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("dimension", Data_encoding.string)

let amplification_done =
  declare_3
    ~section
    ~name:"zodal_amplification_done"
    ~msg:
      "amplified slot {slot_index} at level {level}: rebroadcast {lines} lines \
       on their topics"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("lines", Data_encoding.int31)

let amplification_failed =
  declare_3
    ~section
    ~name:"zodal_amplification_failed"
    ~msg:"amplification of slot {slot_index} at level {level} failed: {reason}"
    ~level:Warning
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("reason", Data_encoding.string)

let amplification_commitment_mismatch =
  declare_2
    ~section
    ~name:"zodal_amplification_commitment_mismatch"
    ~msg:
      "amplification of slot {slot_index} at level {level} aborted: the \
       reconstructed square does not match the on-chain commitment"
    ~level:Error
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)

(* Metrics (Prometheus) server. Mirrors the KZG node's metrics events. *)

let metrics_server_starting =
  declare_1
    ~section
    ~name:"zodal_metrics_server_starting"
    ~msg:"starting the metrics server at {endpoint}"
    ~level:Notice
    ("endpoint", P2p_point.Id.encoding)

let metrics_server_not_starting =
  declare_0
    ~section
    ~name:"zodal_metrics_server_not_starting"
    ~msg:"metrics server not enabled"
    ~level:Notice
    ()

let metrics_server_is_ready =
  declare_2
    ~section
    ~name:"zodal_metrics_server_is_ready"
    ~msg:"the metrics server is listening on {host}:{port}"
    ~level:Notice
    ("host", Data_encoding.string)
    ("port", Data_encoding.uint16)
