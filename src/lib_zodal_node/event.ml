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
  declare_1
    ~section
    ~name:"zodal_joined_topic"
    ~msg:"joined gossip topic {topic}"
    ~level:Notice
    ("topic", Data_encoding.string)

let published_commitment =
  declare_3
    ~section
    ~name:"zodal_published_commitment"
    ~msg:
      "published slot {slot_index} at level {level}; injected operation \
       {op_hash}"
    ~level:Notice
    ("slot_index", Data_encoding.int31)
    ("level", Data_encoding.int32)
    ("op_hash", Operation_hash.encoding)

let publication_failed =
  declare_2
    ~section
    ~name:"zodal_publication_failed"
    ~msg:"failed to publish a slot at level {level}: {error}"
    ~level:Warning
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

let published_headers_unavailable =
  declare_1
    ~section
    ~name:"zodal_published_headers_unavailable"
    ~msg:"no published slot headers readable at level {level} (skipping)"
    ~level:Debug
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

let attestable_progress =
  (* Per-delegate, per-slot coverage trace: how many of a delegate's assigned
     lines have been received and proximity-verified so far, out of its total
     assignment on each dimension. The verdict ({!attestable_slot}) only flips to
     [true] once a dimension reaches [t/t]; this Debug line shows the approach
     (and, when it stalls below [t], that some assigned lines never arrived). Per
     evaluation, so Debug, not Notice. *)
  declare_6
    ~section
    ~name:"zodal_attestable_progress"
    ~msg:
      "attestability progress for {delegate} slot {slot_index} published at \
       level {published_level}: {rows}/{total} rows, {cols}/{total} cols \
       verified"
    ~level:Debug
    ~pp1:Signature.Public_key_hash.pp_short
    ("delegate", Signature.Public_key_hash.encoding)
    ("slot_index", Data_encoding.int31)
    ("published_level", Data_encoding.int32)
    ("rows", Data_encoding.int31)
    ("cols", Data_encoding.int31)
    ("total", Data_encoding.int31)

let layer1_new_head =
  declare_1
    ~section
    ~name:"zodal_layer1_new_head"
    ~msg:"new Layer 1 head at level {level}"
    ~level:Info
    ("level", Data_encoding.int32)

let shutting_down =
  declare_0
    ~section
    ~name:"zodal_shutting_down"
    ~msg:"shutting down the ZODA DAL node"
    ~level:Notice
    ()
