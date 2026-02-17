(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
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

let get_delegate_proposal_count ctxt proposer =
  let open Lwt_result_syntax in
  let+ value = Storage.Vote.Proposals_count.find ctxt proposer in
  Option.value ~default:0 value

let set_delegate_proposal_count ctxt proposer count =
  Storage.Vote.Proposals_count.add ctxt proposer count

let has_proposed ctxt proposer proposal =
  Storage.Vote.Proposals.mem ctxt (proposal, proposer)

let add_proposal ctxt proposer proposal =
  Storage.Vote.Proposals.add ctxt (proposal, proposer)

let get_proposals ctxt =
  let open Lwt_result_syntax in
  Storage.Vote.Proposals.fold
    ctxt
    ~order:`Sorted
    ~init:(Ok Protocol_hash.Map.empty)
    ~f:(fun (proposal, delegate) acc ->
      (* Assuming the same listings is used at votings *)
      let* weight = Storage.Vote.Listings.get ctxt delegate in
      let*? acc in
      let previous =
        match Protocol_hash.Map.find proposal acc with
        | None -> 0L
        | Some x -> x
      in
      return (Protocol_hash.Map.add proposal (Int64.add weight previous) acc))

let clear_proposals ctxt =
  let open Lwt_syntax in
  let* ctxt = Storage.Vote.Proposals_count.clear ctxt in
  Storage.Vote.Proposals.clear ctxt

type ballots = {yay : int64; nay : int64; pass : int64}

let ballots_zero = {yay = 0L; nay = 0L; pass = 0L}

let ballots_encoding =
  let open Data_encoding in
  conv
    (fun {yay; nay; pass} -> (yay, nay, pass))
    (fun (yay, nay, pass) -> {yay; nay; pass})
  @@ obj3 (req "yay" int64) (req "nay" int64) (req "pass" int64)

let equal_ballots b1 b2 =
  Int64.(equal b1.yay b2.yay && equal b1.nay b2.nay && equal b1.pass b2.pass)

let pp_ballots ppf b =
  Format.fprintf ppf "{ yay = %Ld; nay = %Ld; pass = %Ld }" b.yay b.nay b.pass

let has_recorded_ballot = Storage.Vote.Ballots.mem

let record_ballot = Storage.Vote.Ballots.init

let get_ballots ctxt =
  let open Lwt_result_syntax in
  Storage.Vote.Ballots.fold
    ctxt
    ~order:`Sorted
    ~f:(fun delegate ballot (ballots : ballots tzresult) ->
      (* Assuming the same listings is used at votings *)
      let* weight = Storage.Vote.Listings.get ctxt delegate in
      let count = Int64.add weight in
      let*? ballots in
      return
        (match ballot with
        | Yay -> {ballots with yay = count ballots.yay}
        | Nay -> {ballots with nay = count ballots.nay}
        | Pass -> {ballots with pass = count ballots.pass}))
    ~init:(Ok ballots_zero)

let get_ballot_list = Storage.Vote.Ballots.bindings

let clear_ballots = Storage.Vote.Ballots.clear

let listings_encoding =
  Data_encoding.(
    list
      (obj2
         (req "pkh" Signature.Public_key_hash.encoding)
         (req "voting_power" int64)))

let get_current_voting_power_free ctxt delegate =
  let open Lwt_result_syntax in
  let* stake = Storage.Stake.Staking_balance.get ctxt delegate in
  Lwt.return @@ Full_staking_balance_repr.voting_weight stake

let update_listings ctxt =
  let open Lwt_result_syntax in
  let*! ctxt = Storage.Vote.Listings.clear ctxt in
  let* ctxt, total =
    Stake_storage.fold_on_active_delegates_with_minimal_stake_es
      ctxt
      ~init:(ctxt, 0L)
      ~order:`Sorted
      ~f:(fun delegate (ctxt, total) ->
        (* Check if delegate has opted out of governance participation.
           Delegates with [Opted_out] or [Pending_opt_in] status are excluded
           from vote listings. Delegates with [Pending_opt_out] are still
           included since the opt-out takes effect at the end of the period. *)
        let* status =
          Storage.Vote.Governance_participation_status.find ctxt delegate
        in
        match status with
        | Some (Vote_repr.Opted_out | Vote_repr.Pending_opt_in) ->
            (* Delegate is opted out, exclude from listings *)
            return (ctxt, total)
        | None | Some Vote_repr.Pending_opt_out ->
            (* Delegate is participating (or has pending opt-out) *)
            let* weight = get_current_voting_power_free ctxt delegate in
            let+ ctxt = Storage.Vote.Listings.init ctxt delegate weight in
            (ctxt, Int64.add total weight))
  in
  let*! ctxt = Storage.Vote.Voting_power_in_listings.add ctxt total in
  return ctxt

type delegate_info = {
  voting_power : Int64.t option;
  current_ballot : Vote_repr.ballot option;
  current_proposals : Protocol_hash.t list;
  remaining_proposals : int;
  governance_participation_status :
    Vote_repr.governance_participation_status option;
}

let pp_delegate_info ppf info =
  match info.voting_power with
  | None -> Format.fprintf ppf "Voting power: none"
  | Some p -> (
      Format.fprintf
        ppf
        "Voting power: %a"
        Tez_repr.pp
        (Tez_repr.of_mutez_exn p) ;
      (match info.current_ballot with
      | None -> ()
      | Some ballot ->
          Format.fprintf ppf "@,Current ballot: %a" Vote_repr.pp_ballot ballot) ;
      (match info.current_proposals with
      | [] ->
          if Compare.Int.(info.remaining_proposals <> 0) then
            Format.fprintf
              ppf
              "@,Remaining proposals: %d"
              info.remaining_proposals
      | proposals ->
          Format.fprintf ppf "@,@[<v 2>Current proposals:" ;
          List.iter
            (fun p -> Format.fprintf ppf "@,- %a" Protocol_hash.pp p)
            proposals ;
          Format.fprintf ppf "@]" ;
          Format.fprintf
            ppf
            "@,Remaining proposals: %d"
            info.remaining_proposals) ;
      match info.governance_participation_status with
      | None -> ()
      | Some Vote_repr.Opted_out ->
          Format.fprintf ppf "@,Governance participation: opted out"
      | Some Vote_repr.Pending_opt_out ->
          Format.fprintf ppf "@,Governance participation: pending opt-out"
      | Some Vote_repr.Pending_opt_in ->
          Format.fprintf ppf "@,Governance participation: pending opt-in")

let delegate_info_encoding =
  let open Data_encoding in
  conv
    (fun {
           voting_power;
           current_ballot;
           current_proposals;
           remaining_proposals;
           governance_participation_status;
         }
       ->
      ( voting_power,
        current_ballot,
        current_proposals,
        remaining_proposals,
        governance_participation_status ))
    (fun ( voting_power,
           current_ballot,
           current_proposals,
           remaining_proposals,
           governance_participation_status )
       ->
      {
        voting_power;
        current_ballot;
        current_proposals;
        remaining_proposals;
        governance_participation_status;
      })
    (obj5
       (opt "voting_power" int64)
       (opt "current_ballot" Vote_repr.ballot_encoding)
       (dft "current_proposals" (list Protocol_hash.encoding) [])
       (dft "remaining_proposals" int31 0)
       (opt
          "governance_participation_status"
          Vote_repr.governance_participation_status_encoding))

let in_listings = Storage.Vote.Listings.mem

let get_listings = Storage.Vote.Listings.bindings

let get_delegate_info ctxt delegate =
  let open Lwt_result_syntax in
  let* voting_power = Storage.Vote.Listings.find ctxt delegate in
  let* governance_participation_status =
    Storage.Vote.Governance_participation_status.find ctxt delegate
  in
  match voting_power with
  | None ->
      return
        {
          voting_power;
          current_proposals = [];
          current_ballot = None;
          remaining_proposals = 0;
          governance_participation_status;
        }
  | Some _ ->
      let* period = Voting_period_storage.get_current_kind ctxt in
      let* current_ballot =
        match period with
        | Exploration | Promotion -> Storage.Vote.Ballots.find ctxt delegate
        | Proposal | Cooldown | Adoption -> return_none
      in
      let*! current_proposals =
        match period with
        | Exploration | Promotion | Cooldown | Adoption -> Lwt.return_nil
        | Proposal ->
            Storage.Vote.Proposals.fold
              ctxt
              ~order:`Undefined
              ~init:[]
              ~f:(fun (h, d) acc ->
                if Signature.Public_key_hash.equal d delegate then
                  Lwt.return (h :: acc)
                else Lwt.return acc)
      in
      let remaining_proposals =
        match period with
        | Proposal ->
            Constants_repr.max_proposals_per_delegate
            - List.length current_proposals
        | _ -> 0
      in
      return
        {
          voting_power;
          current_ballot;
          current_proposals;
          remaining_proposals;
          governance_participation_status;
        }

let get_voting_power_free ctxt owner =
  let open Lwt_result_syntax in
  let+ value = Storage.Vote.Listings.find ctxt owner in
  Option.value ~default:0L value

(* This function bypasses the carbonated functors to account for gas consumption.
   This is a temporary situation intended to be fixed by adding the right
   carbonated functors in a future amendment *)
let get_voting_power ctxt owner =
  let open Lwt_result_syntax in
  let open Raw_context in
  (* Always consume read access to memory *)
  (* Accessing an int64 at /votes/listings/<KeyKind>/<hash> *)
  let*? ctxt =
    consume_gas ctxt (Storage_costs.read_access ~path_length:4 ~read_bytes:8)
  in
  let+ power_opt = Storage.Vote.Listings.find ctxt owner in
  match power_opt with None -> (ctxt, 0L) | Some power -> (ctxt, power)

let get_total_voting_power_free = Storage.Vote.Voting_power_in_listings.get

(* This function bypasses the carbonated functors to account for gas consumption.
   This is a temporary situation intended to be fixed by adding the right
   carbonated functors in a future amendment *)
let get_total_voting_power ctxt =
  let open Lwt_result_syntax in
  let open Raw_context in
  (* Accessing an int64 at /votes/total_voting_power *)
  let*? ctxt =
    consume_gas ctxt (Storage_costs.read_access ~path_length:2 ~read_bytes:8)
  in
  let+ total_voting_power = get_total_voting_power_free ctxt in
  (ctxt, total_voting_power)

let get_current_quorum ctxt =
  let open Lwt_result_syntax in
  let+ participation_ema = Storage.Vote.Participation_ema.get ctxt in
  let quorum_min = Constants_storage.quorum_min ctxt in
  let quorum_max = Constants_storage.quorum_max ctxt in
  let quorum_diff = Int32.sub quorum_max quorum_min in
  Int32.(add quorum_min (div (mul participation_ema quorum_diff) 100_00l))

let get_participation_ema = Storage.Vote.Participation_ema.get

let set_participation_ema = Storage.Vote.Participation_ema.update

let current_proposal_exists = Storage.Vote.Current_proposal.mem

let get_current_proposal = Storage.Vote.Current_proposal.get

let find_current_proposal = Storage.Vote.Current_proposal.find

let init_current_proposal = Storage.Vote.Current_proposal.init

let clear_current_proposal = Storage.Vote.Current_proposal.remove

let init ctxt ~start_position =
  let open Lwt_result_syntax in
  (* participation EMA is in centile of a percentage *)
  let participation_ema = Constants_storage.quorum_max ctxt in
  let* ctxt = Storage.Vote.Participation_ema.init ctxt participation_ema in
  Voting_period_storage.init_first_period ctxt ~start_position

(* Governance participation opt-out *)

let get_governance_participation_status ctxt delegate =
  Storage.Vote.Governance_participation_status.find ctxt delegate

let has_submitted_governance_participation_this_period ctxt delegate =
  let open Lwt_result_syntax in
  let+ status_opt = get_governance_participation_status ctxt delegate in
  match status_opt with
  | Some (Vote_repr.Pending_opt_out | Vote_repr.Pending_opt_in) -> true
  | Some Vote_repr.Opted_out | None -> false

let record_governance_participation ctxt delegate participation =
  let open Lwt_syntax in
  let new_status =
    match participation with
    | Vote_repr.Opt_out -> Vote_repr.Pending_opt_out
    | Vote_repr.Opt_in -> Vote_repr.Pending_opt_in
  in
  let+ ctxt =
    Storage.Vote.Governance_participation_status.add ctxt delegate new_status
  in
  Ok ctxt

let apply_pending_governance_changes ctxt =
  let open Lwt_syntax in
  Storage.Vote.Governance_participation_status.fold
    ctxt
    ~order:`Undefined
    ~init:ctxt
    ~f:(fun delegate status ctxt ->
      match status with
      | Vote_repr.Pending_opt_out ->
          (* Transition to opted out *)
          Storage.Vote.Governance_participation_status.add
            ctxt
            delegate
            Vote_repr.Opted_out
      | Vote_repr.Pending_opt_in ->
          (* Remove entry - delegate returns to participating (default) *)
          Storage.Vote.Governance_participation_status.remove ctxt delegate
      | Vote_repr.Opted_out ->
          (* No change needed *)
          return ctxt)
