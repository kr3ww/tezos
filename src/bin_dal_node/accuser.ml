(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

module Shard_index_map = Map.Make (Int)

let shard_index_map_from_committee committee =
  Signature.Public_key_hash.Map.fold
    (fun pkh shard_indexes map ->
      List.fold_left
        (fun map shard_index -> Shard_index_map.add shard_index pkh map)
        map
        shard_indexes)
    committee
    Shard_index_map.empty

let get_shards_for_slot_id node_ctxt ~slot_id =
  let proto_parameters = Node_context.get_proto_parameters node_ctxt in
  let number_of_shards =
    proto_parameters.cryptobox_parameters.number_of_shards
  in
  let store = Node_context.get_store node_ctxt in
  let shards_store = Store.shards store in
  let shards = Store.Shards.read_all shards_store slot_id ~number_of_shards in
  Seq_s.filter_map
    (function
      | _slot_id, index, Ok share -> Some Cryptobox.{index; share}
      | _slot_id, _, Error _error -> None)
    shards

let get_shard_proof_for_shard_index node_ctxt ~slot_id ~shard_index =
  let store = Node_context.get_store node_ctxt in
  let slot_id_cache = Store.finalized_commitments store in
  match Store.Slot_id_cache.find_opt slot_id_cache slot_id with
  | None -> None
  | Some commitment -> (
      let commitments_indexed_cache = Store.cache store in
      let shard_proof_opt =
        Store.Commitment_indexed_cache.find_opt
          commitments_indexed_cache
          commitment
      in
      match shard_proof_opt with
      | None -> None
      | Some (_slot, _shares, shard_proofs) ->
          let proof = Array.get shard_proofs shard_index in
          Some proof)

let get_entrapments_for_slot_index node_ctxt ~shard_index_map ~published_level
    ~slot_index =
  let open Lwt_result_syntax in
  let proto_parameters = Node_context.get_proto_parameters node_ctxt in
  let slot_id = Types.Slot_id.{slot_level = published_level; slot_index} in
  let shards = get_shards_for_slot_id node_ctxt ~slot_id in
  let*! () =
    let number_of_shards =
      proto_parameters.cryptobox_parameters.number_of_shards
    in
    let*! num_stored_shards = Seq_s.length shards in
    Format.printf
      "*** %d shards for published level %ld@."
      num_stored_shards
      published_level ;
    if not (Int.equal num_stored_shards number_of_shards) then Lwt.return_unit
    else Lwt.return_unit
  in
  Seq_es.ES.fold_left
    (fun acc shard ->
      let Cryptobox.{index = shard_index; share} = shard in
      match Shard_index_map.find_opt shard_index shard_index_map with
      | None -> assert false
      | Some delegate -> (
          let trap_res =
            Trap.share_is_trap
              ~traps_fraction:proto_parameters.traps_fraction
              delegate
              share
          in
          match trap_res with
          | Ok trap ->
              (* Format.printf *)
              (*   "*** shard index %d (delegate %a): is_trap = %b@." *)
              (*   shard_index *)
              (*   Signature.Public_key_hash.pp *)
              (*   delegate *)
              (*   trap ; *)
              if trap then
                let shard_proof_opt =
                  get_shard_proof_for_shard_index
                    node_ctxt
                    ~slot_id
                    ~shard_index
                in
                match shard_proof_opt with
                | None ->
                    (* TODO: emit warning *)
                    Format.printf "*** No shard proof@." ;
                    assert false (* return acc *)
                | Some shard_proof ->
                    return ((delegate, shard, shard_proof) :: acc)
              else return acc
          | Error _ ->
              Format.printf "*** share_is_trap error@." ;
              assert false (* return acc *)))
    []
    (Seq_es.of_seqs shards)

let get_monitored_slot_indices node_ctxt =
  let profile =
    Profile_manager.get_profiles (Node_context.get_profile_ctxt node_ctxt)
  in
  match profile with
  | Bootstrap | Random_observer -> []
  | Operator operator_profile ->
      Operator_profile.get_all_slot_indexes operator_profile

let run (module Plugin : Dal_plugin.T) node_ctxt rpc_ctxt ~attested_level =
  let open Lwt_result_syntax in
  let proto_parameters = Node_context.get_proto_parameters node_ctxt in
  when_ proto_parameters.incentives_enable (fun () ->
      let _ =
        Format.printf
          "*** accuser is running (traps_fraction = %s)@."
          (Q.to_string proto_parameters.traps_fraction)
      in
      let monitored_slot_indices = get_monitored_slot_indices node_ctxt in
      Format.printf
        "*** accuser is monitoring %d slots@."
        (List.length monitored_slot_indices) ;
      if List.is_empty monitored_slot_indices then return_unit
      else
        let published_level =
          (* FIXME: https://gitlab.com/tezos/tezos/-/issues/4612
             Correctly compute [published_level] in case of protocol changes, in
             particular a change of the value of [attestation_lag]. *)
          Int32.(sub attested_level (of_int proto_parameters.attestation_lag))
        in
        let* committee =
          let attestation_level = Int32.pred attested_level in
          Node_context.fetch_committee node_ctxt ~level:attestation_level
        in
        let shard_index_map = shard_index_map_from_committee committee in
        let* block_info =
          Plugin.block_info
            rpc_ctxt
            ~block:(`Level attested_level)
            ~metadata:`Always
        in
        let* attestation_operations =
          Plugin.get_attestation_operations block_info
        in
        let attestation_map =
          Signature.Public_key_hash.Map.of_seq
            (List.to_seq attestation_operations)
        in
        List.iter_es
          (fun slot_index ->
            let* entrapments =
              get_entrapments_for_slot_index
                node_ctxt
                ~shard_index_map
                ~published_level
                ~slot_index
            in
            Format.printf
              "*** found %d entrapments!@."
              (List.length entrapments) ;
            (* TMP *)
            let entrapments = List.take_n 1 entrapments in
            List.iter_es
              (fun (delegate, shard, proof) ->
                let attestation_opt =
                  Signature.Public_key_hash.Map.find delegate attestation_map
                in
                match attestation_opt with
                | None -> (* fixme: should not happen *) assert false
                | Some attestation ->
                    Format.printf "*** injecting evidence!@." ;
                    if attested_level > 12l then (
                      let*! res =
                        Plugin.inject_entrapment_evidence
                          rpc_ctxt
                          ~attested_level
                          attestation
                          ~slot_index
                          ~shard
                          ~proof
                      in
                      (match res with
                      | Ok () -> Format.printf "*** evidence injected!@."
                      | Error err ->
                          Format.printf
                            "*** error injecting: %a@."
                            Error_monad.pp_print_trace
                            err) ;
                      return_unit)
                    else return_unit)
              entrapments)
          monitored_slot_indices)
