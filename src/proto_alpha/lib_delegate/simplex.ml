open Protocol
open Alpha_context

type attesting_power = int64

type params = {
  delta : int64; (* seconds *)
  consensus_committee_size (* aka n *) : attesting_power;
  consensus_committee_max_byzantines (* aka f *) : attesting_power;
  consensus_committee_max_crashes (* aka p *) : attesting_power;
}

let default_params (constants : Constants.t) =
  let consensus_committee_size =
    Int64.of_int constants.parametric.consensus_committee_size
  in
  (* TODO: better spec of max_byzantines and max_crashes *)
  let fifth = Int64.div consensus_committee_size 5L in
  {
    delta = 3L;
    consensus_committee_size;
    consensus_committee_max_byzantines = fifth;
    consensus_committee_max_crashes = fifth;
  }

type level = Raw_level.t

type round = Round.t

type payload_hash = Block_payload_hash.t

let bottom = Block_payload_hash.zero

let is_bottom payload_hash = Block_payload_hash.equal payload_hash bottom

(* Same as Operation_repr.consensus_aggregate_content
TODO: move to Operation_repr (and rename to consensus_target? attested_content? *)
type consensus_data = Baking_state.batch_content = {
  level : level;
  round : round;
  block_payload_hash : payload_hash;
}

type fast = TFast

type slow = TSlow

type 'speed fast_or_slow = Fast : fast fast_or_slow | Slow : slow fast_or_slow

type 'speed cert = {
  consensus_data : consensus_data;
  fast_or_slow : 'speed fast_or_slow;
}

type any_cert = Cert : 'speed cert -> any_cert

let is_bottom_cert cert = is_bottom cert.consensus_data.block_payload_hash

(* n-f-p Final(k,x) or n-p Vote(k,x) *)
type commit = {operations : Operation_worker.packed_consensus_operation list}

type attesting_progress = {
  recorded_slots : Slot.Set.t;
      (* to avoid counting the power from the same slot multiple times *)
  total_attesting_power : attesting_power;
  op_count : int;
  ops : Operation_worker.packed_consensus_operation list;
}

type consensus_status = {
  vote_progresses : attesting_progress Block_payload_hash.Map.t;
  final_progresses : attesting_progress Block_payload_hash.Map.t;
}

type consensus_breakdown = {
  commit : commit option;
  fast_cert : fast cert option;
  slow_cert : slow cert option;
  total_votes : attesting_power;
      (* must not count multiple times if a delegate votes for multiple payload_hashes! *)
}

(* Starting a level l requires a commit on previous level l-1. This can be from operation_worker or from a received valid proposal at l (which necessarily contains a commit on l-1). *)

type state = {
  current_level : level;
  current_round : round;
  highest_non_bottom_cert : any_cert option;
  timeout_vote : Time.Protocol.t;
  timeout_final : Time.Protocol.t;
  sent_vote : bool;
  sent_final : bool;
}

let set_vote_sent state = {state with sent_vote = true}

let set_final_sent state = {state with sent_final = true}

(* Whenever start_round is called, baker should propose if it owns the
   proposer for this round *)
let start_round params level previous_state_and_certs_opt =
  let round, highest_non_bottom_cert =
    match previous_state_and_certs_opt with
    | None -> (Round.zero, None)
    | Some (previous_state, fast_cert, slow_cert) ->
        assert (Raw_level.equal previous_state.current_level level) ;
        assert (Raw_level.equal fast_cert.consensus_data.level level) ;
        assert (Raw_level.equal slow_cert.consensus_data.level level) ;
        let previous_round = previous_state.current_round in
        assert (Round.equal fast_cert.consensus_data.round previous_round) ;
        assert (Round.equal slow_cert.consensus_data.round previous_round) ;
        let highest_non_bottom_cert =
          if not (is_bottom_cert slow_cert) then Some (Cert slow_cert)
          else if not (is_bottom_cert fast_cert) then Some (Cert fast_cert)
          else previous_state.highest_non_bottom_cert
        in
        (Round.succ previous_round, highest_non_bottom_cert)
  in
  let now = Time.System.(now () |> to_protocol) in
  {
    current_level = level;
    current_round = round;
    highest_non_bottom_cert;
    timeout_vote = Time.Protocol.add now (Int64.mul 2L params.delta);
    timeout_final = Time.Protocol.add now (Int64.mul 3L params.delta);
    sent_vote = false;
    sent_final = false;
  }

let start_level params level = start_round params level None

type action =
  | Start_new_level of commit
  | Start_new_round of fast cert * slow cert
  | Vote of consensus_data
  | Final of consensus_data

let may_start_new_level consensus_breakdown () =
  match consensus_breakdown.commit with
  | Some commit -> Some (Start_new_level commit)
  | None -> None

let may_timeout_vote state ~tnow () =
  if
    Time.System.(tnow > of_protocol_exn state.timeout_vote)
    && not state.sent_vote
  then
    Some
      (Vote
         {
           level = state.current_level;
           round = state.current_round;
           block_payload_hash = bottom;
         })
  else None

let may_timeout_final state ~tnow () =
  if
    Time.System.(tnow > of_protocol_exn state.timeout_final)
    && not state.sent_final
  then
    Some
      (Final
         {
           level = state.current_level;
           round = state.current_round;
           block_payload_hash = bottom;
         })
  else None

(* 7. Upon receiving n-f (Vote, k, * ) but no Fast-Cert(k, x) for any x
        Send (Vote, k, ⊥) *)
let may_vote_bottom state params consensus_breakdown () =
  let n = params.consensus_committee_size
  and f = params.consensus_committee_max_byzantines in
  if
    consensus_breakdown.total_votes >= Int64.sub n f
    &&
    match consensus_breakdown.fast_cert with
    | None -> true
    | Some fast_cert -> is_bottom fast_cert.consensus_data.block_payload_hash
  then
    (*TODO: operation injector should notice if the exact same
      operation has already been injected and not do it again*)
    Some
      (Final
         {
           level = state.current_level;
           round = state.current_round;
           block_payload_hash = bottom;
         })
  else None

let may_start_new_round state consensus_breakdown () =
  match (consensus_breakdown.fast_cert, consensus_breakdown.slow_cert) with
  | None, _ | _, None -> None
  | Some fast_cert, Some slow_cert ->
      if state.sent_vote && state.sent_final then
        Some (Start_new_round (fast_cert, slow_cert))
      else None

type valid_proposal = {
  proposal : Baking_state.proposal;
  level : level;
  round : round;
  payload_hash : payload_hash;
  is_applied : bool;
}

(* type proposal = {payload_hash : payload_hash} *)
type proposal = Baking_state.proposal

(* Precondition: the proposal, if there is one, is valid. In
   particular, it is authored by the leader for the current level and
   round. *)
let may_vote state (valid_proposal_opt : valid_proposal option) () =
  match valid_proposal_opt with
  | None -> None
  | Some valid_proposal ->
      let proposal_payload_is_correct =
        match state.highest_non_bottom_cert with
        | None ->
            (* No previous proposal got a certificate at the current
               level, so the proposal may have any payload. *)
            true
        | Some (Cert cert) ->
            Block_payload_hash.equal
              valid_proposal.payload_hash
              cert.consensus_data.block_payload_hash
      in
      if proposal_payload_is_correct && not state.sent_vote then
        Some
          (Vote
             {
               level = state.current_level;
               round = state.current_round;
               block_payload_hash = valid_proposal.payload_hash;
             })
      else None

let may_final state consensus_breakdown () =
  match consensus_breakdown.slow_cert with
  | None -> None
  | Some slow_cert ->
      if
        (not (is_bottom slow_cert.consensus_data.block_payload_hash))
        && not state.sent_final
      then Some (Final slow_cert.consensus_data)
      else None

let compute_consensus_breakdown _ = assert false (*TODO*)

let next_timeout state ~tnow =
  let timeout_vote = Time.System.of_protocol_exn state.timeout_vote in
  if Time.System.(tnow < timeout_vote) && not state.sent_vote then
    Some timeout_vote
  else
    let timeout_final = Time.System.of_protocol_exn state.timeout_final in
    if Time.System.(tnow < timeout_final) && not state.sent_final then
      Some timeout_final
    else None

let next_action_or_timeout state params consensus_status current_proposal_opt =
  let consensus_breakdown = compute_consensus_breakdown consensus_status in
  (* Getting current time only once to avoid e.g. in
     [may_timeout_vote] we have not reached timeout timestamp yet but
     then in [next_timeout] we have passed it. *)
  let tnow = Time.System.now () in
  let next_action_opt =
    List.find_map
      (fun f -> f ())
      [
        may_start_new_level consensus_breakdown (*4.*);
        may_timeout_vote state ~tnow (*5.*);
        may_timeout_final state ~tnow (*6.*);
        may_vote_bottom state params consensus_breakdown (*7.*);
        may_start_new_round state consensus_breakdown (*8.*);
        may_vote state current_proposal_opt (*2.*);
        may_final state consensus_breakdown (*3.*);
      ]
  in
  match next_action_opt with
  | Some action -> Some (`Action action)
  | None -> (
      match next_timeout state ~tnow with
      | Some timeout -> Some (`Next_timeout timeout)
      | None -> None)
