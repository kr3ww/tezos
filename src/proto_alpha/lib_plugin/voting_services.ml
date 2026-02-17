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

open Protocol
open Environment
open Error_monad
open Alpha_context

module S = struct
  let path = RPC_path.(open_root / "votes")

  let ballots =
    RPC_service.get_service
      ~description:"Sum of ballots casted so far during a voting period."
      ~query:RPC_query.empty
      ~output:Vote.ballots_encoding
      RPC_path.(path / "ballots")

  let ballot_list =
    RPC_service.get_service
      ~description:"Ballots casted so far during a voting period."
      ~query:RPC_query.empty
      ~output:
        Data_encoding.(
          list
            (obj2
               (req "pkh" Signature.Public_key_hash.encoding)
               (req "ballot" Vote.ballot_encoding)))
      RPC_path.(path / "ballot_list")

  let current_period =
    RPC_service.get_service
      ~description:
        "Returns the voting period (index, kind, starting position) and \
         related information (position, remaining) of the interrogated block."
      ~query:RPC_query.empty
      ~output:Voting_period.info_encoding
      RPC_path.(path / "current_period")

  let successor_period =
    RPC_service.get_service
      ~description:
        "Returns the voting period (index, kind, starting position) and \
         related information (position, remaining) of the next block.Useful to \
         craft operations that will be valid in the next block."
      ~query:RPC_query.empty
      ~output:Voting_period.info_encoding
      RPC_path.(path / "successor_period")

  let current_quorum =
    RPC_service.get_service
      ~description:"Current expected quorum."
      ~query:RPC_query.empty
      ~output:Data_encoding.int32
      RPC_path.(path / "current_quorum")

  let listings =
    RPC_service.get_service
      ~description:"List of delegates with their voting power."
      ~query:RPC_query.empty
      ~output:Vote.listings_encoding
      RPC_path.(path / "listings")

  let proposals =
    RPC_service.get_service
      ~description:"List of proposals with number of supporters."
      ~query:RPC_query.empty
      ~output:(Protocol_hash.Map.encoding Data_encoding.int64)
      RPC_path.(path / "proposals")

  let current_proposal =
    RPC_service.get_service
      ~description:"Current proposal under evaluation."
      ~query:RPC_query.empty
      ~output:(Data_encoding.option Protocol_hash.encoding)
      RPC_path.(path / "current_proposal")

  let total_voting_power =
    RPC_service.get_service
      ~description:"Total voting power in the voting listings."
      ~query:RPC_query.empty
      ~output:Data_encoding.int64
      RPC_path.(path / "total_voting_power")

  let delegate_proposal_count =
    RPC_service.get_service
      ~description:"Number of votes casted during the current period."
      ~query:RPC_query.empty
      ~output:Data_encoding.int31
      RPC_path.(path / "proposal_count" /: Signature.Public_key_hash.rpc_arg)

  (** Encoding for the governance participation status RPC response. *)
  let governance_participation_status_response_encoding =
    let open Data_encoding in
    conv
      (fun (is_opted_out, has_pending_opt_in, has_pending_opt_out) ->
        (is_opted_out, has_pending_opt_in, has_pending_opt_out))
      (fun (is_opted_out, has_pending_opt_in, has_pending_opt_out) ->
        (is_opted_out, has_pending_opt_in, has_pending_opt_out))
      (obj3
         (req "is_opted_out" bool)
         (req "has_pending_opt_in" bool)
         (req "has_pending_opt_out" bool))

  let governance_participation_status =
    RPC_service.get_service
      ~description:
        "Returns the governance participation status for a delegate. \
         `is_opted_out` indicates whether the delegate is currently excluded \
         from governance. `has_pending_opt_in` indicates a pending request to \
         rejoin governance (takes effect at end of voting period). \
         `has_pending_opt_out` indicates a pending request to leave governance \
         (takes effect at end of voting period)."
      ~query:RPC_query.empty
      ~output:governance_participation_status_response_encoding
      RPC_path.(
        path / "governance_participation_status"
        /: Signature.Public_key_hash.rpc_arg)
end

let register () =
  let open Lwt_result_syntax in
  let open Services_registration in
  register0 ~chunked:false S.ballots (fun ctxt () () -> Vote.get_ballots ctxt) ;
  register0 ~chunked:true S.ballot_list (fun ctxt () () ->
      let*! result = Vote.get_ballot_list ctxt in
      return result) ;
  register0 ~chunked:false S.current_period (fun ctxt () () ->
      Voting_period.get_rpc_current_info ctxt) ;
  register0 ~chunked:false S.successor_period (fun ctxt () () ->
      Voting_period.get_rpc_succ_info ctxt) ;
  register0 ~chunked:false S.current_quorum (fun ctxt () () ->
      Vote.get_current_quorum ctxt) ;
  register0 ~chunked:true S.proposals (fun ctxt () () ->
      Vote.get_proposals ctxt) ;
  register0 ~chunked:true S.listings (fun ctxt () () ->
      let*! result = Vote.get_listings ctxt in
      return result) ;
  register0 ~chunked:false S.current_proposal (fun ctxt () () ->
      Vote.find_current_proposal ctxt) ;
  register0 ~chunked:false S.total_voting_power (fun ctxt () () ->
      Vote.get_total_voting_power_free ctxt) ;
  register1 ~chunked:false S.delegate_proposal_count (fun ctxt pkh () () ->
      Vote.get_delegate_proposal_count ctxt pkh) ;
  register1
    ~chunked:false
    S.governance_participation_status
    (fun ctxt pkh () () ->
      let* status_opt = Vote.get_governance_participation_status ctxt pkh in
      match status_opt with
      | None ->
          (* No entry means participating (default state) *)
          return (false, false, false)
      | Some Vote.Opted_out ->
          (* Currently opted out, no pending changes *)
          return (true, false, false)
      | Some Vote.Pending_opt_out ->
          (* Currently participating, has pending opt-out *)
          return (false, false, true)
      | Some Vote.Pending_opt_in ->
          (* Currently opted out, has pending opt-in *)
          return (true, true, false))

let ballots ctxt block = RPC_context.make_call0 S.ballots ctxt block () ()

let ballot_list ctxt block =
  RPC_context.make_call0 S.ballot_list ctxt block () ()

let current_period ctxt block =
  RPC_context.make_call0 S.current_period ctxt block () ()

let successor_period ctxt block =
  RPC_context.make_call0 S.successor_period ctxt block () ()

let current_quorum ctxt block =
  RPC_context.make_call0 S.current_quorum ctxt block () ()

let listings ctxt block = RPC_context.make_call0 S.listings ctxt block () ()

let proposals ctxt block = RPC_context.make_call0 S.proposals ctxt block () ()

let current_proposal ctxt block =
  RPC_context.make_call0 S.current_proposal ctxt block () ()

let total_voting_power ctxt block =
  RPC_context.make_call0 S.total_voting_power ctxt block () ()

let delegate_proposal_count ctxt block pkh =
  RPC_context.make_call1 S.delegate_proposal_count ctxt block pkh () ()

let governance_participation_status ctxt block pkh =
  RPC_context.make_call1 S.governance_participation_status ctxt block pkh () ()
