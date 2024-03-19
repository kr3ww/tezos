(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let with_amplification_lock (ready_ctxt : Node_context.ready_ctxt) slot_id f =
  let open Lwt_syntax in
  let open Types.Slot_id_set in
  if mem slot_id ready_ctxt.amplification_locks then
    Lwt_result_syntax.return_unit
  else
    let () =
      ready_ctxt.amplification_locks <-
        add slot_id ready_ctxt.amplification_locks
    in
    let* res = f () in
    let () =
      ready_ctxt.amplification_locks <-
        remove slot_id ready_ctxt.amplification_locks
    in
    return res

let amplify (shard_store : Store.Shards.t) (slot_store : Store.node_store)
    commitment ~published_level ~slot_index gs_worker node_ctxt =
  let open Lwt_result_syntax in
  match Node_context.get_status node_ctxt with
  | Starting ->
      (* The cryptobox is not yet available so we cannot reconstruct
         slots yet. *)
      return_unit
  | Ready
      ({cryptobox; shards_proofs_precomputation; proto_parameters; _} as
      ready_ctxt) -> (
      let dal_parameters = Cryptobox.parameters cryptobox in
      let number_of_shards = dal_parameters.number_of_shards in
      let redundancy_factor = dal_parameters.redundancy_factor in
      let number_of_needed_shards = number_of_shards / redundancy_factor in
      let* number_of_already_stored_shards =
        Store.Shards.count_values shard_store commitment
      in
      let slot_id : Types.slot_id =
        {slot_level = published_level; slot_index}
      in
      Format.eprintf
        "DEBUG: I have %d shards, need %d to reconstruct@."
        number_of_already_stored_shards
        number_of_needed_shards ;
      (* There are three situations where we don't want to
         reconstruct: if we don't have enough shards, if we have
         more shards than needed to reconstruct, or if a
         reconstruction has already started for the same
         commitment. *)
      if number_of_already_stored_shards <> number_of_needed_shards then
        return_unit
      else
        (* We have enough shards to reconstruct the whole slot. *)
        (* TODO: add a random time before starting the reconstruction;
           this will give some slack to receive all the shards while
           the reconstruction is not needed, and also could avoid
           having multiple reconstructions at once. *)
        with_amplification_lock ready_ctxt slot_id @@ fun () ->
        Format.eprintf "DEBUG: reconstruct starts@." ;
        let*! () = Event.(emit reconstruct_started commitment) in
        Format.eprintf "DEBUG: reconstruct start event sent@." ;
        let shards =
          Store.Shards.read_all shard_store commitment ~number_of_shards
          |> Seq_s.filter_map (function
                 | _, index, Ok share -> Some Cryptobox.{index; share}
                 | _ -> None)
        in
        Format.eprintf "DEBUG: shards fetched from store@." ;
        let*! () = Lwt_io.flush_all () in
        let ic_parent, oc_child = Lwt_io.pipe ~cloexec:true () in
        let ic_child, oc_parent = Lwt_io.pipe ~cloexec:true () in
        let shards_encoding = Data_encoding.list Cryptobox.shard_encoding in
        let shards_proofs_encoding =
          Data_encoding.array Cryptobox.shard_proof_encoding
        in
        match Lwt_unix.fork () with
        | 0 -> (
            (* child *)
            let* polynomial =
              Slot_manager_legacy.polynomial_from_shards_lwt
                cryptobox
                shards
                ~number_of_needed_shards
            in
            Format.eprintf "DEBUG: polynomial computed@." ;
            let shards =
              Cryptobox.shards_from_polynomial cryptobox polynomial
              |> List.of_seq
            in
            Format.eprintf "DEBUG: shards reconstructed@." ;
            let shards_encoded =
              Data_encoding.Binary.to_bytes_exn shards_encoding shards
            in
            Format.eprintf "DEBUG: shards encoded@." ;
            match shards_proofs_precomputation with
            | None -> assert false
            | Some precomputation ->
                let*! () =
                  Event.(emit reconstruct_shards_proofs_started commitment)
                in
                Format.eprintf "DEBUG: shards about to be proved@." ;
                let shards_proofs =
                  Cryptobox.prove_shards cryptobox ~precomputation ~polynomial
                in
                Format.eprintf "DEBUG: shards proved@." ;
                let*! () =
                  Event.(emit reconstruct_shards_proofs_finished commitment)
                in
                let shards_proofs_encoded =
                  Data_encoding.Binary.to_bytes_exn
                    shards_proofs_encoding
                    shards_proofs
                in
                Format.eprintf "DEBUG: shard proofs encoded@." ;
                let buffer_shard_size = Bytes.create 4 in
                let len_shards = Bytes.length shards_encoded in
                Bytes.set_int32_ne buffer_shard_size 0 (Int32.of_int len_shards) ;
                let buffer_shards_proofs_size = Bytes.create 4 in
                let len_shards_proofs = Bytes.length shards_proofs_encoded in
                Bytes.set_int32_ne
                  buffer_shards_proofs_size
                  0
                  (Int32.of_int len_shards_proofs) ;
                let*! _ = Lwt_io.write_from oc_child buffer_shard_size 0 4 in
                let*! _ =
                  Lwt_io.write_from oc_child shards_encoded 0 len_shards
                in
                let*! _ =
                  Lwt_io.write_from oc_child buffer_shards_proofs_size 0 4
                in
                let*! _ =
                  Lwt_io.write_from
                    oc_child
                    shards_proofs_encoded
                    0
                    len_shards_proofs
                in
                Format.eprintf "DEBUG: shards and proofs sent to parent@." ;
                let*! _ =
                  let b = Bytes.create 1 in
                  Lwt_io.read_into_exactly ic_child b 0 1
                in
                Format.eprintf "DEBUG: Child's job is done, exiting@." ;
                exit 0)
        | _n ->
            (* Parent *)
            let* shards, shard_proofs =
              let buffer_shard_size = Bytes.create 4 in
              let*! () =
                Lwt_io.read_into_exactly ic_parent buffer_shard_size 0 4
              in
              let len_shards =
                Bytes.get_int32_ne buffer_shard_size 0 |> Int32.to_int
              in
              let shards_encoded = Bytes.create len_shards in
              let*! () =
                Lwt_io.read_into_exactly ic_parent shards_encoded 0 len_shards
              in
              let shards =
                Data_encoding.Binary.of_bytes_exn shards_encoding shards_encoded
                |> List.to_seq
              in
              let buffer_shards_proofs_size = Bytes.create 4 in
              let*! () =
                Lwt_io.read_into_exactly ic_parent buffer_shards_proofs_size 0 4
              in
              let len_shards_proofs =
                Bytes.get_int32_ne buffer_shards_proofs_size 0 |> Int32.to_int
              in
              let shards_proofs_encoded = Bytes.create len_shards_proofs in
              let*! () =
                Lwt_io.read_into_exactly
                  ic_parent
                  shards_proofs_encoded
                  0
                  len_shards_proofs
              in
              let shards_proofs =
                Data_encoding.Binary.of_bytes_exn
                  shards_proofs_encoding
                  shards_proofs_encoded
              in
              return (shards, shards_proofs)
            in
            Format.eprintf
              "DEBUG: Parent received shards and proofs, sending termination \
               signal to child@." ;
            let*! _exit_child =
              let b = Bytes.create 1 in
              Lwt_io.write_from oc_parent b 0 1
            in
            let* () =
              let*! res =
                Store.(
                  Shards.save_and_notify
                    slot_store.shard_store
                    slot_store.shards_watcher
                    commitment
                    shards)
              in
              match res with Ok res -> return res | Error _ -> assert false
            in
            Store.save_shard_proofs slot_store commitment shard_proofs ;
            let* () =
              Slot_manager.publish_slot_data
                ~level_committee:(Node_context.fetch_committee node_ctxt)
                slot_store
                gs_worker
                cryptobox
                proto_parameters
                commitment
                published_level
                slot_index
            in
            let*! () = Event.(emit reconstruct_finished commitment) in
            return_unit)
