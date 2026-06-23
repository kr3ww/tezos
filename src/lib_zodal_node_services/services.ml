(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** RPC services served by the post-quantum (ZODA) DAL node. *)

(** [monitor_attestable_slots] is the streaming
    [GET /profiles/<pkh>/monitor/attestable_slots] of Seam 1
    ([dal-pq-notes/attestation-interface.md]): the node streams a
    {!Types.Attestable_event.t} per published slot, reporting which ZODA
    dimensions it can vouch for, for the delegate [pkh].

    The ZODA counterpart of the KZG node's same-named service (see
    [src/lib_dal_node_services/services.ml]). The deprecated per-level pull form
    [GET /profiles/<pkh>/attested_levels/<l>/attestable_slots] is not provided —
    only the streaming monitor, which is what the baker consumes
    ([proto_alpha/lib_delegate/node_rpc.ml]). *)
let monitor_attestable_slots :
    ( [`GET],
      unit,
      unit * Signature.public_key_hash,
      unit,
      unit,
      Types.Attestable_event.t )
    Tezos_rpc.Service.service =
  Tezos_rpc.Service.get_service
    ~description:
      "Stream, per published slot, the ZODA dimensions ({row; col}) this node \
       can vouch for, for the given public key hash."
    ~query:Tezos_rpc.Query.empty
    ~output:Types.Attestable_event.encoding
    Tezos_rpc.Path.(
      open_root / "profiles" /: Signature.Public_key_hash.rpc_arg / "monitor"
      / "attestable_slots")
