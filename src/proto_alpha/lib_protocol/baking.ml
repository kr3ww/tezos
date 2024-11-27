(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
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

open Alpha_context

type error +=
  | (* `Permanent *)
      Insufficient_attestation_power of {
      attestation_power : int;
      consensus_threshold : int;
    }
  | (* `Permanent *)
      Insufficient_attestation_weight of {
      attestation_weight : int64;
      consensus_threshold : int64;
    }

let () =
  register_error_kind
    `Permanent
    ~id:"baking.insufficient_attestation_power"
    ~title:"Insufficient attestation power"
    ~description:
      "The attestation power is insufficient to satisfy the consensus \
       threshold."
    ~pp:(fun ppf (attestation_power, consensus_threshold) ->
      Format.fprintf
        ppf
        "The attestation power (%d) is insufficient to satisfy the consensus \
         threshold (%d)."
        attestation_power
        consensus_threshold)
    Data_encoding.(
      obj2 (req "attestation_power" int31) (req "consensus_threshold" int31))
    (function
      | Insufficient_attestation_power {attestation_power; consensus_threshold}
        ->
          Some (attestation_power, consensus_threshold)
      | _ -> None)
    (fun (attestation_power, consensus_threshold) ->
      Insufficient_attestation_power {attestation_power; consensus_threshold}) ;
  register_error_kind
    `Permanent
    ~id:"baking.insufficient_attestation_weight"
    ~title:"Insufficient attestation weight"
    ~description:
      "The attestation weight is insufficient to satisfy the consensus \
       threshold."
    ~pp:(fun ppf (attestation_weight, consensus_threshold) ->
      Format.fprintf
        ppf
        "The attestation weight (%Ld) is insufficient to satisfy the consensus \
         threshold (%Ld)."
        attestation_weight
        consensus_threshold)
    Data_encoding.(
      obj2 (req "attestation_weight" int64) (req "consensus_threshold" int64))
    (function
      | Insufficient_attestation_weight
          {attestation_weight; consensus_threshold} ->
          Some (attestation_weight, consensus_threshold)
      | _ -> None)
    (fun (attestation_weight, consensus_threshold) ->
      Insufficient_attestation_weight {attestation_weight; consensus_threshold})

let bonus_baking_reward ctxt ~attestation_power =
  let open Result_syntax in
  (* TODO ABAAB *)
  let attestation_power = attestation_power.Attestation_power_repr.slots in
  let consensus_threshold_size = Constants.consensus_threshold_size ctxt in
  let* baking_reward_bonus_per_slot =
    Delegate.Rewards.baking_reward_bonus_per_slot ctxt
  in
  let extra_attestation_power = attestation_power - consensus_threshold_size in
  let* () =
    error_when
      Compare.Int.(extra_attestation_power < 0)
      (Insufficient_attestation_power
         {attestation_power; consensus_threshold = consensus_threshold_size})
  in
  Tez.(baking_reward_bonus_per_slot *? Int64.of_int extra_attestation_power)

let bonus_baking_reward_precise ctxt ~attestation_weight =
  let open Lwt_result_syntax in
  let*? baking_reward_bonus_max_per_block =
    Delegate.Rewards.baking_reward_bonus_max_per_block ctxt
  in
  let* total_active_stake =
    Stake_distribution.get_total_active_stake ctxt (Level.current ctxt).cycle
  in
  let total_active_stake_weight =
    Stake_repr.staking_weight total_active_stake
  in
  (* The consensus threshold ratio is 2/3 *)
  let consensus_threshold = Int64.(mul (div total_active_stake_weight 3L) 2L) in
  let extra_attestation_weight =
    Int64.sub attestation_weight consensus_threshold
  in
  let max_attestation_weight =
    Int64.sub total_active_stake_weight consensus_threshold
  in
  let*? () =
    error_when
      Compare.Int64.(extra_attestation_weight < 0L)
      (Insufficient_attestation_weight {attestation_weight; consensus_threshold})
  in
  Lwt.return
  @@ Tez.mul_ratio
       ~rounding:`Up
       baking_reward_bonus_max_per_block
       ~num:extra_attestation_weight
       ~den:max_attestation_weight

type ordered_slots = {
  delegate : Signature.public_key_hash;
  consensus_key : Signature.public_key_hash;
  companion_key : Bls.Public_key_hash.t option;
  slots_legacy : Slot.t list;
  attestation_slot : Slot.t option;
  use_legacy_for_attestation : bool;
  staking_weight : int64;
}

(* Slots returned by this function are assumed by consumers to be in increasing
   order, hence the use of [Slot.Range.rev_fold_es]. *)
let attesting_rights (ctxt : t) level =
  let open Lwt_result_syntax in
  let consensus_committee_size = Constants.consensus_committee_size ctxt in
  let use_legacy_for_attestation =
    not (Stake_distribution.check_all_bakers_attest_at_level ctxt level)
  in
  let* ctxt, _, attesters_list = Stake_distribution.stake_info ctxt level in
  let* attestation_slot_map, _ =
    List.fold_left_es
      (fun (acc_map, i) ((consensus_pk : Consensus_key.pk), power) ->
        let acc_map =
          Signature.Public_key_hash.Map.add
            consensus_pk.delegate
            (i, power)
            acc_map
        in
        let*? succ_i = Slot.succ i in
        return (acc_map, succ_i))
      (Signature.Public_key_hash.Map.empty, Slot.zero)
      attesters_list
  in
  let*? slots = Slot.Range.create ~min:0 ~count:consensus_committee_size in
  Slot.Range.rev_fold_es
    (fun (ctxt, map) slot ->
      let* ctxt, consensus_pk =
        Stake_distribution.slot_owner_legacy ctxt level slot
      in
      let map =
        Signature.Public_key_hash.Map.update
          consensus_pk.delegate
          (function
            | None ->
                (* This should never return None *)
                let attestation_slot, staking_weight =
                  match
                    Signature.Public_key_hash.Map.find
                      consensus_pk.delegate
                      attestation_slot_map
                  with
                  | None -> (None, 0L)
                  | Some (a, b) -> (Some a, b)
                in
                Some
                  {
                    delegate = consensus_pk.delegate;
                    consensus_key = consensus_pk.consensus_pkh;
                    companion_key = consensus_pk.companion_pkh;
                    slots_legacy = [slot];
                    attestation_slot;
                    use_legacy_for_attestation;
                    staking_weight;
                  }
            | Some slots ->
                Some {slots with slots_legacy = slot :: slots.slots_legacy})
          map
      in
      return (ctxt, map))
    (ctxt, Signature.Public_key_hash.Map.empty)
    slots

let attesting_rights_by_first_slot ctxt level :
    (t * Consensus_key.power Slot.Map.t) tzresult Lwt.t =
  let open Lwt_result_syntax in
  let*? slots =
    Slot.Range.create ~min:0 ~count:(Constants.consensus_committee_size ctxt)
  in
  let number_of_shards = Constants.dal_number_of_shards ctxt in
  let* ctxt, (delegates_map, slots_map) =
    Slot.Range.fold_es
      (fun (ctxt, (delegates_map, slots_map)) slot ->
        let+ ctxt, consensus_key =
          Stake_distribution.slot_owner_legacy ctxt level slot
        in
        let initial_slot, delegates_map =
          match
            Signature.Public_key_hash.Map.find
              consensus_key.delegate
              delegates_map
          with
          | None ->
              ( slot,
                Signature.Public_key_hash.Map.add
                  consensus_key.delegate
                  slot
                  delegates_map )
          | Some initial_slot -> (initial_slot, delegates_map)
        in
        (* [slots_map]'keys are the minimal slots of delegates because
           we fold on slots in increasing order *)
        let in_dal_committee =
          if Compare.Int.(Slot.to_int slot < number_of_shards) then 1 else 0
        in
        let slots_map =
          Slot.Map.update
            initial_slot
            (function
              | None ->
                  Some
                    {
                      consensus_key;
                      attestation_power =
                        {
                          Attestation_power_repr.slots = 1;
                          (* built at a later step *) stake = 0L;
                        };
                      dal_power = in_dal_committee;
                    }
              | Some
                  ({consensus_key; attestation_power; dal_power} :
                    Consensus_key.power) ->
                  Some
                    {
                      consensus_key;
                      attestation_power =
                        {
                          attestation_power with
                          slots = attestation_power.slots + 1;
                        };
                      dal_power = dal_power + in_dal_committee;
                    })
            slots_map
        in
        (ctxt, (delegates_map, slots_map)))
      (ctxt, (Signature.Public_key_hash.Map.empty, Slot.Map.empty))
      slots
  in
  let all_bakers_attest_enabled =
    Stake_distribution.check_all_bakers_attest_at_level ctxt level
  in
  let* ctxt, _, stake_info_list = Stake_distribution.stake_info ctxt level in
  let*? slots_map, _ =
    let open Result_syntax in
    List.fold_left_e
      (fun (acc, i) ((consensus_key, weight) : Consensus_key.pk * Int64.t) ->
        match
          Signature.Public_key_hash.Map.find
            consensus_key.delegate
            delegates_map
        with
        | None ->
            if all_bakers_attest_enabled then
              let* succ_i = Slot.succ i in
              return
                ( Slot.Map.add
                    i
                    {
                      Consensus_key.consensus_key;
                      attestation_power = {slots = 0; stake = weight};
                      dal_power = 0;
                    }
                    acc,
                  succ_i )
            else return (acc, i)
        | Some slot -> (
            match Slot.Map.find slot slots_map with
            | None -> (acc, i) (* Impossible by construction *)
            | Some v ->
                let v =
                  {
                    v with
                    attestation_power =
                      {v.attestation_power with stake = weight};
                  }
                in
                if all_bakers_attest_enabled then
                  let* succ_i = Slot.succ i in
                  return (Slot.Map.add i v acc, succ_i)
                else return (Slot.Map.add slot v acc, i)))
      (Slot.Map.empty, Slot.zero)
      stake_info_list
  in
  return (ctxt, slots_map)
