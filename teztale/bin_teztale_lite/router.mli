(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Inbound P2P message router.

    Tier 1 good-citizen replies are served from [Header_store]:
    [Get_current_head], [Get_block_headers], [Get_predecessor_header],
    [Get_current_branch].  Tier 2 from [Op_store]: [Get_operations].
    Every other request is silently dropped, matching [octez-node]'s
    convention of "no reply = resource unavailable".

    Ingest: [Block_header] / [Current_head] / [Current_branch] feed the
    header ring; [Operations_for_block] pass-0 and unsolicited mempool
    [Operation] messages feed the consensus-op LRU and persistence.

    Outbound: we never advertise mempool, but we do issue
    [Get_operations_for_blocks] on each new header (to pull included
    consensus ops) and [Get_operations] on each new [Current_head]'s
    mempool diff (to pull preattestations). *)

type t

val create :
  headers:Header_store.t ->
  ops:Op_store.t ->
  pool:Db.t ->
  rights:Rights.t ->
  self_node_name:string ->
  t

(** Wired into {!P2p_observer.create}'s [~handle].  Called once per
    inbound message; runs both side-effects (LRU updates, outbound
    requests) and persistence (via [Lwt.async]). *)
val handle :
  t ->
  P2p_observer.net ->
  P2p_observer.connection ->
  Distributed_db_message.t ->
  unit Lwt.t
