(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Baking_state_types
open Tezos_dal_node_services

module Events = struct
  include Internal_event.Simple

  let section = [Protocol.name; "baker"; "attestable_slots_worker"]

  let no_attestable_slot_at_level =
    declare_1
      ~section
      ~name:"no_attestable_slot_at_level"
      ~level:Warning
      ~msg:
        "No attestable slots found at level {attested_level} in cache, falling \
         back to static RPC"
      ("attested_level", Data_encoding.int32)

  let no_attestable_slot_at_level_for_delegate =
    declare_2
      ~section
      ~name:"no_attestable_slot_at_level_for_delegate"
      ~level:Warning
      ~msg:
        "No attestable slots found at level {attested_level} for \
         {delegate_id}, falling back to static RPC"
      ("attested_level", Data_encoding.int32)
      ("delegate_id", Delegate_id.encoding)
end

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

let get_dal_attestable_slots state dal_node_rpc_ctxt ~attestation_level
    delegate_ids =
  let open Lwt_syntax in
  let attested_level = Int32.succ attestation_level in
  Lwt_mutex.with_lock state.lock @@ fun () ->
  match Stdlib.Hashtbl.find_opt state.cache attested_level with
  | None ->
      let* () = Events.(emit no_attestable_slot_at_level attested_level) in
      return
      @@ dal_attestable_slots dal_node_rpc_ctxt ~attestation_level delegate_ids
  | Some slots_by_delegate ->
      List.map_s
        (fun delegate_id ->
          match Delegate_id.Table.find_opt slots_by_delegate delegate_id with
          | None ->
              let* () =
                Events.(
                  emit
                    no_attestable_slot_at_level_for_delegate
                    (attested_level, delegate_id))
              in
              return
                ( delegate_id,
                  get_attestable_slots
                    dal_node_rpc_ctxt
                    delegate_id
                    ~attested_level )
          | Some slots -> return (delegate_id, Lwt_result_syntax.return @@ slots))
        delegate_ids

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
