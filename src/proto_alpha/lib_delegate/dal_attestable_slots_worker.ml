(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Baking_state_types
open Tezos_dal_node_services

type dal_attestable_slots =
  (Delegate_id.t * Types.attestable_slots tzresult Lwt.t) list

(** A handle to a single delegate’s DAL monitoring subscription. *)
type stream_handle = {
  stream : Types.Attestable_event.t Lwt_stream.t;
  stopper : Tezos_rpc.Context.stopper;
}

type slots_by_delegate = Types.attestable_slots Delegate_id.Table.t

type t = {
  lock : Lwt_mutex.t;  (** Global mutex protecting [streams] and [cache]. *)
  attestation_lag : int;
  number_of_slots : int;
  streams : stream_handle Delegate_id.Table.t;
      (** Active per-delegate subscriptions. *)
  cache : (int32, slots_by_delegate) Stdlib.Hashtbl.t;
      (** Cache of attestable slots, keyed by attested levels. *)
}

let get_attestable_slots dal_node_rpc_ctxt delegate_id ~attested_level =
  let pkh = Delegate_id.to_pkh delegate_id in
  Tezos_rpc.Context.make_call
    Tezos_dal_node_services.Services.get_attestable_slots
    dal_node_rpc_ctxt
    (((), Tezos_crypto.Signature.Of_V2.public_key_hash pkh), attested_level)
    ()
    ()

let dal_attestable_slots (dal_node_rpc_ctxt : Tezos_rpc.Context.generic)
    ~attestation_level =
  let attested_level = Int32.succ attestation_level in
  List.map (fun delegate_id ->
      ( delegate_id,
        get_attestable_slots dal_node_rpc_ctxt delegate_id ~attested_level ))

let create ~attestation_lag ~number_of_slots =
  {
    lock = Lwt_mutex.create ();
    attestation_lag;
    number_of_slots;
    streams = Delegate_id.Table.create 10;
    cache = Stdlib.Hashtbl.create 16;
  }

let shutdown_worker state =
  let open Lwt_syntax in
  let* stoppers =
    Lwt_mutex.with_lock state.lock @@ fun () ->
    let stoppers =
      Delegate_id.Table.to_seq state.streams
      |> Seq.map (fun (_delegate_id, {stopper; _}) -> stopper)
      |> List.of_seq
    in
    Delegate_id.Table.clear state.streams ;
    Stdlib.Hashtbl.reset state.cache ;
    return stoppers
  in
  List.iter (fun stopper -> stopper ()) stoppers ;
  return_unit
