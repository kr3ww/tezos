(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

type finalizable =
  (Signature.Public_key_hash.t * Cycle_repr.t * Tez_repr.t) list

let finalizable_encoding =
  let open Data_encoding in
  let elt_encoding =
    obj3
      (req "delegate" Signature.Public_key_hash.encoding)
      (req "cycle" Cycle_repr.encoding)
      (req "amount" Tez_repr.encoding)
  in
  list elt_encoding

type stored_requests = Storage.Unstake_request.t = {
  delegate : Signature.Public_key_hash.t;
  requests : (Cycle_repr.t * Tez_repr.t) list;
}

let stored_requests_encoding =
  let open Data_encoding in
  let request_encoding =
    obj2 (req "cycle" Cycle_repr.encoding) (req "amount" Tez_repr.encoding)
  in
  conv
    (fun {delegate; requests} -> (delegate, requests))
    (fun (delegate, requests) -> {delegate; requests})
    (obj2
       (req "delegate" Signature.Public_key_hash.encoding)
       (req "requests" (list request_encoding)))

type prepared_finalize_unstake = {
  finalizable : finalizable;
  unfinalizable : stored_requests;
}

let prepared_finalize_unstake_encoding :
    prepared_finalize_unstake Data_encoding.t =
  let open Data_encoding in
  conv
    (fun {finalizable; unfinalizable} -> (finalizable, unfinalizable))
    (fun (finalizable, unfinalizable) -> {finalizable; unfinalizable})
    (obj2
       (req "finalizable" finalizable_encoding)
       (req "unfinalizable" stored_requests_encoding))

let apply_slashes ~slashable_deposits_period slashing_history ~from_cycle amount
    =
  let first_cycle_to_apply_slash = from_cycle in
  let last_cycle_to_apply_slash =
    Cycle_repr.add from_cycle slashable_deposits_period
  in
  (* [slashing_history] is sorted so slashings always happen in the same order. *)
  List.fold_left
    (fun remain (slashing_cycle, slashing_percentage) ->
      if
        Cycle_repr.(
          slashing_cycle >= first_cycle_to_apply_slash
          && slashing_cycle <= last_cycle_to_apply_slash)
      then
        Tez_repr.(
          sub_opt
            remain
            (mul_percentage ~rounding:`Up amount slashing_percentage))
        |> Option.value ~default:Tez_repr.zero
      else remain)
    amount
    slashing_history

let prepare_finalize_unstake ctxt ~for_next_cycle_use_only_after_slashing
    contract =
  let open Lwt_result_syntax in
  let slashable_deposits_period =
    Constants_storage.slashable_deposits_period ctxt
  in
  let max_slashing_period = Constants_repr.max_slashing_period in
  let slashable_plus_denunciation_delay =
    slashable_deposits_period + max_slashing_period
  in
  let current_cycle = (Raw_context.current_level ctxt).cycle in
  let current_cycle =
    if for_next_cycle_use_only_after_slashing then Cycle_repr.succ current_cycle
    else current_cycle
  in
  let* requests_opt = Storage.Contract.Unstake_requests.find ctxt contract in
  match requests_opt with
  | None | Some {delegate = _; requests = []} -> return_none
  | Some {delegate; requests} -> (
      match Cycle_repr.sub current_cycle slashable_plus_denunciation_delay with
      | None (* no finalizable cycle *) ->
          return_some {finalizable = []; unfinalizable = {delegate; requests}}
      | Some greatest_finalizable_cycle ->
          let* slashing_history_opt =
            Storage.Contract.Slashed_deposits.find
              ctxt
              (Contract_repr.Implicit delegate)
          in
          let slashing_history =
            Option.value slashing_history_opt ~default:[]
          in
          let finalizable, unfinalizable_requests =
            List.partition_map
              (fun request ->
                let request_cycle, request_amount = request in
                if Cycle_repr.(request_cycle <= greatest_finalizable_cycle) then
                  let new_amount =
                    apply_slashes
                      ~slashable_deposits_period
                      slashing_history
                      ~from_cycle:request_cycle
                      request_amount
                  in
                  Left (delegate, request_cycle, new_amount)
                else Right request)
              requests
          in
          let unfinalizable =
            Storage.Unstake_request.
              {delegate; requests = unfinalizable_requests}
          in
          return_some {finalizable; unfinalizable})

let update = Storage.Contract.Unstake_requests.update

let add ctxt ~contract ~delegate cycle amount =
  let open Lwt_result_syntax in
  let* requests_opt = Storage.Contract.Unstake_requests.find ctxt contract in
  let requests =
    match requests_opt with
    | None -> []
    | Some {delegate = request_delegate; requests} ->
        assert (Signature.Public_key_hash.(delegate = request_delegate)) ;
        requests
  in
  let*? requests = Storage.Unstake_request.add cycle amount requests in
  let unstake_request = Storage.Unstake_request.{delegate; requests} in
  let*! ctxt =
    Storage.Contract.Unstake_requests.add ctxt contract unstake_request
  in
  return ctxt

module For_RPC = struct
  let get_slashing_history_for_stored_requests ctxt delegate =
    let open Lwt_result_syntax in
    let current_level = Raw_context.current_level ctxt in
    let cycle_eras = Raw_context.cycle_eras ctxt in
    let is_last_of_cycle = Level_repr.last_of_cycle ~cycle_eras current_level in
    let* slashing_history_opt =
      Storage.Contract.Slashed_deposits.find
        ctxt
        (Contract_repr.Implicit delegate)
    in
    match slashing_history_opt with
    | None -> return []
    | Some slashing_history ->
        if not (Constants_storage.adaptive_issuance_ns_enable ctxt) then
          (* Remove slashes that haven't been applied yet *)
          let slashing_history =
            if not is_last_of_cycle then
              List.filter
                (fun (cycle, _) -> Cycle_repr.(cycle < current_level.cycle))
                slashing_history
            else slashing_history
          in
          (* We get the current cycle's denunciations for events in the previous cycle,
             and remove them from the slashing events (since they haven't been applied yet).
             Another solution would be to add the slashing cycle in Storage.Contract.Slashed_deposits,
             but since it's only used for this specific RPC, let's not. *)
          let* denunciations_opt =
            Storage.Pending_denunciations.find ctxt delegate
          in
          let denunciations = Option.value denunciations_opt ~default:[] in
          let not_yet_slashed_pct =
            if is_last_of_cycle then Percentage.p0
            else
              List.fold_left
                (fun acc Denunciations_repr.{misbehaviour; _} ->
                  let misbehaviour_cycle =
                    (Level_repr.level_from_raw
                       ~cycle_eras:(Raw_context.cycle_eras ctxt)
                       misbehaviour.level)
                      .cycle
                  in
                  if Cycle_repr.(misbehaviour_cycle = current_level.cycle) then
                    acc
                  else
                    match misbehaviour.kind with
                    | Double_baking ->
                        Percentage.add_bounded
                          acc
                          (Constants_storage
                           .percentage_of_frozen_deposits_slashed_per_double_baking
                             ctxt)
                    | Double_attesting ->
                        Percentage.add_bounded
                          acc
                          (Constants_storage
                           .percentage_of_frozen_deposits_slashed_per_double_attestation
                             ctxt))
                Percentage.p0
                denunciations
          in
          return
          @@ List.map
               (fun (cycle, pct) ->
                 if Cycle_repr.(succ cycle = current_level.cycle) then
                   (cycle, Percentage.(sub_bounded pct not_yet_slashed_pct))
                 else (cycle, pct))
               slashing_history
        else if not is_last_of_cycle then
          return
          @@ List.filter
               (fun (cycle, _) -> Cycle_repr.(succ cycle < current_level.cycle))
               slashing_history
        else
          return
          @@ List.filter
               (fun (cycle, _) -> Cycle_repr.(cycle < current_level.cycle))
               slashing_history

  let apply_slash_to_unstaked_unfinalizable ctxt {requests; delegate} =
    let open Lwt_result_syntax in
    let slashable_deposits_period =
      Constants_storage.slashable_deposits_period ctxt
    in
    let* slashing_history =
      get_slashing_history_for_stored_requests ctxt delegate
    in
    List.map_es
      (fun (request_cycle, request_amount) ->
        let new_amount =
          apply_slashes
            ~slashable_deposits_period
            slashing_history
            ~from_cycle:request_cycle
            request_amount
        in
        return (request_cycle, new_amount))
      requests

  type finalizable_request_wps = {
    fr_delegate : Signature.Public_key_hash.t;
    fr_cycle : Cycle_repr.t;
    fr_amount : Tez_repr.t;
    fr_pending_slash : bool;
  }

  type finalizable_requests_wps = finalizable_request_wps list

  type unfinalizable_request_wps = {
    ur_cycle : Cycle_repr.t;
    ur_amount : Tez_repr.t;
    ur_pending_slash : bool;
  }

  type unfinalizable_requests_wps = {
    delegate : Signature.Public_key_hash.t;
    u_requests : unfinalizable_request_wps list;
  }

  let finalizable_request_wps_encoding : finalizable_request_wps Data_encoding.t
      =
    let open Data_encoding in
    conv
      (fun {fr_delegate; fr_cycle; fr_amount; fr_pending_slash} ->
        (fr_delegate, fr_cycle, fr_amount, fr_pending_slash))
      (fun (fr_delegate, fr_cycle, fr_amount, fr_pending_slash) ->
        {fr_delegate; fr_cycle; fr_amount; fr_pending_slash})
      (obj4
         (req "delegate" Signature.Public_key_hash.encoding)
         (req "cycle" Cycle_repr.encoding)
         (req "amount" Tez_repr.encoding)
         (req "pending_slash" bool))

  let unfinalizable_request_wps_encoding :
      unfinalizable_request_wps Data_encoding.t =
    let open Data_encoding in
    let encoding =
      obj3
        (req "cycle" Cycle_repr.encoding)
        (req "amount" Tez_repr.encoding)
        (req "pending_slash" bool)
    in
    conv
      (fun {ur_cycle; ur_amount; ur_pending_slash} ->
        (ur_cycle, ur_amount, ur_pending_slash))
      (fun (ur_cycle, ur_amount, ur_pending_slash) ->
        {ur_cycle; ur_amount; ur_pending_slash})
      encoding

  let finalizable_requests_wps_encoding :
      finalizable_requests_wps Data_encoding.t =
    Data_encoding.list finalizable_request_wps_encoding

  let unfinalizable_requests_wps_encoding :
      unfinalizable_requests_wps Data_encoding.t =
    let open Data_encoding in
    conv
      (fun {delegate; u_requests} -> (delegate, u_requests))
      (fun (delegate, u_requests) -> {delegate; u_requests})
      (obj2
         (req "delegate" Signature.Public_key_hash.encoding)
         (req "requests" (list unfinalizable_request_wps_encoding)))

  type unstake_requests = {
    finalizable_requests_wps : finalizable_requests_wps;
    unfinalizable_requests_wps : unfinalizable_requests_wps;
  }

  let unstake_requests_encoding : unstake_requests Data_encoding.t =
    let open Data_encoding in
    conv
      (fun {finalizable_requests_wps; unfinalizable_requests_wps} ->
        (finalizable_requests_wps, unfinalizable_requests_wps))
      (fun (finalizable_requests_wps, unfinalizable_requests_wps) ->
        {finalizable_requests_wps; unfinalizable_requests_wps})
      (obj2
         (req "finalizable_requests" finalizable_requests_wps_encoding)
         (req "unfinalizable_requests" unfinalizable_requests_wps_encoding))

  (* Prepare for RPCs. *)

  let exists_pending_slash ~preserved_cycles slashing_history ~from_cycle =
    let first_cycle_to_apply_slash = from_cycle in
    let last_cycle_to_apply_slash =
      Cycle_repr.add from_cycle preserved_cycles
    in
    List.exists
      (fun (slashing_cycle, _) ->
        Cycle_repr.(
          slashing_cycle >= first_cycle_to_apply_slash
          && slashing_cycle <= last_cycle_to_apply_slash))
      slashing_history

  let get_finalizable_requests ctxt contract =
    let open Lwt_result_syntax in
    let preserved_cycles = Constants_storage.preserved_cycles ctxt in
    let max_slashing_period = Constants_repr.max_slashing_period in
    let preserved_plus_slashing = preserved_cycles + max_slashing_period in
    let current_cycle = (Raw_context.current_level ctxt).cycle in
    let* requests_opt = Storage.Contract.Unstake_requests.find ctxt contract in
    match requests_opt with
    | None | Some {delegate = _; requests = []} -> return_none
    | Some {delegate; requests} -> (
        match Cycle_repr.sub current_cycle preserved_plus_slashing with
        | None (* no finalizable cycle *) ->
            return_some ([], {delegate; requests})
        | Some greatest_finalizable_cycle ->
            let* slashing_history_opt =
              Storage.Contract.Slashed_deposits.find
                ctxt
                (Contract_repr.Implicit delegate)
            in
            let is_finalizable_pending_slash request_cycle =
              Option.fold
                ~none:false
                ~some:(fun slashing_history ->
                  exists_pending_slash
                    ~preserved_cycles
                    slashing_history
                    ~from_cycle:request_cycle)
                slashing_history_opt
            in
            let prepared_finalizable_requests, unfinalizable_requests =
              List.partition_map
                (fun ((cycle, amount) as request) ->
                  if Cycle_repr.(cycle <= greatest_finalizable_cycle) then
                    let fr_pending_slash = is_finalizable_pending_slash cycle in
                    Left
                      {
                        fr_delegate = delegate;
                        fr_amount = amount;
                        fr_cycle = cycle;
                        fr_pending_slash;
                      }
                  else Right request)
                requests
            in
            let unfinalizable_requests =
              Storage.Unstake_request.
                {delegate; requests = unfinalizable_requests}
            in
            return_some (prepared_finalizable_requests, unfinalizable_requests))

  let is_stored_request_pending_slash ~preserved_cycles slashing_history
      ~from_cycle =
    let first_cycle_to_apply_slash = from_cycle in
    let last_cycle_to_apply_slash =
      Cycle_repr.add from_cycle preserved_cycles
    in
    List.exists
      (fun (slashing_cycle, slashing_percentage) ->
        Cycle_repr.(
          slashing_cycle >= first_cycle_to_apply_slash
          && slashing_cycle <= last_cycle_to_apply_slash)
        && Percentage.Compare.(slashing_percentage >= Percentage.p0))
      slashing_history

  let extend_stored_requests_with_pending_slash ctxt ~delegate ~requests =
    let open Lwt_result_syntax in
    let preserved_cycles = Constants_storage.preserved_cycles ctxt in
    let* slashing_history =
      get_slashing_history_for_stored_requests ctxt delegate
    in
    match slashing_history with
    | [] ->
        let u_requests =
          List.map
            (fun (ur_cycle, ur_amount) ->
              {ur_cycle; ur_amount; ur_pending_slash = false})
            requests
        in
        return {delegate; u_requests}
    | slashing_history ->
        let* u_requests =
          List.map_es
            (fun (ur_cycle, ur_amount) ->
              let ur_pending_slash =
                is_stored_request_pending_slash
                  ~preserved_cycles
                  slashing_history
                  ~from_cycle:ur_cycle
              in
              return {ur_cycle; ur_amount; ur_pending_slash})
            requests
        in
        return {delegate; u_requests}

  let get_unstake_requests_opt ctxt contract =
    let open Lwt_result_syntax in
    let* result = get_finalizable_requests ctxt contract in
    match result with
    | None -> return_none
    | Some (finalizable_requests_wps, unfinalizable_requests) ->
        let* unfinalizable_requests_wps =
          extend_stored_requests_with_pending_slash
            ctxt
            ~delegate:unfinalizable_requests.delegate
            ~requests:unfinalizable_requests.requests
        in
        return_some {finalizable_requests_wps; unfinalizable_requests_wps}

  type unstake_requests_sum = {
    unfinalizable_pending_slash : bool;
    unfinalizable_requests_sum : Tez_repr.t;
    finalizable_pending_slash : bool;
    finalizable_requests_sum : Tez_repr.t;
  }

  let sum_of_unstake_requests unstake_requests =
    let open Lwt_result_syntax in
    let sum a p xs =
      List.fold_left_e
        (fun (pending_slash, total) req ->
          let open Result_syntax in
          let+ total = Tez_repr.(total +? a req) in
          (pending_slash || p req, total))
        (false, Tez_repr.zero)
        xs
    in
    let*? unfinalizable_pending_slash, unfinalizable_requests_sum =
      sum
        (fun r -> r.ur_amount)
        (fun r -> r.ur_pending_slash)
        unstake_requests.unfinalizable_requests_wps.u_requests
    in
    let*? finalizable_pending_slash, finalizable_requests_sum =
      sum
        (fun r -> r.fr_amount)
        (fun r -> r.fr_pending_slash)
        unstake_requests.finalizable_requests_wps
    in
    return
      {
        unfinalizable_pending_slash;
        unfinalizable_requests_sum;
        finalizable_pending_slash;
        finalizable_requests_sum;
      }
end
