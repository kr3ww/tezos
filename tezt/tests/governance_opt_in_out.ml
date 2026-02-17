(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Governance participation opt-out/opt-in
   Invocation:   dune exec tezt/tests/main.exe -- --file governance_opt_in_out.ml
   Subject:      Test the governance participation opt-out/opt-in mechanism.

   This test verifies the complete lifecycle of the governance participation
   opt-out feature:

   1. Initial state: delegates participate in governance by default (opt-in)
   2. Opt-out operation: delegate submits opt-out, status becomes "pending"
   3. Period transition: pending opt-out becomes effective (opted out)
   4. Opt-in operation: opted-out delegate submits opt-in, status becomes
      "pending opt-in"
   5. Period transition: pending opt-in takes effect, delegate returns to
      participating state

   Additionally, this test creates a new delegate during the test to verify
   that newly registered delegates automatically participate in governance
   (opt-in by default) without needing to submit any operation. *)

let team = Tag.layer1

type period = {remaining : int}

let get_current_period client =
  let* json =
    Client.RPC.call client @@ RPC.get_chain_block_votes_current_period ()
  in
  let remaining = JSON.(json |-> "remaining" |> as_int) in
  return {remaining}

let test_governance_participation =
  Protocol.register_test
    ~__FILE__
    ~title:"voting: governance participation opt-out and opt-in"
    ~tags:[team; "voting"; "governance"; "opt_out"; "opt_in"]
    ~supports:Protocol.(From_protocol 025)
  @@ fun protocol ->
  let* node, client = Client.init_with_protocol ~protocol `Client () in
  (* Read protocol constants from parameter file *)
  let parameters = JSON.parse_file (Protocol.parameter_file protocol) in
  let consensus_rights_delay =
    JSON.(parameters |-> "consensus_rights_delay" |> as_int)
  in
  let blocks_per_cycle = JSON.(parameters |-> "blocks_per_cycle" |> as_int) in
  (* Create a new delegate to later verify it joins governance by default *)
  Log.info "Create a new delegate account" ;
  let* new_delegate = Client.gen_and_show_keys ~alias:"new_delegate" client in
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10_000)
      ~giver:Constant.bootstrap1.alias
      ~receiver:new_delegate.alias
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* _ = Client.register_delegate ~delegate:new_delegate.alias client in
  let* () = Client.bake_for_and_wait client in
  (* Test opt-out/opt-in lifecycle with bootstrap1 *)
  let delegate = Constant.bootstrap1.alias in
  let delegate_pkh = Constant.bootstrap1.public_key_hash in
  Log.info "Check initial status: delegate is participating (default)" ;
  let* status =
    Client.RPC.call client
    @@ RPC.get_chain_block_votes_governance_participation_status
         ~delegate:delegate_pkh
         ()
  in
  let is_opted_out = JSON.(status |-> "is_opted_out" |> as_bool) in
  let has_pending_opt_in = JSON.(status |-> "has_pending_opt_in" |> as_bool) in
  let has_pending_opt_out =
    JSON.(status |-> "has_pending_opt_out" |> as_bool)
  in
  Check.((is_opted_out = false) bool)
    ~error_msg:"Expected is_opted_out = false, got %L" ;
  Check.((has_pending_opt_in = false) bool)
    ~error_msg:"Expected has_pending_opt_in = false, got %L" ;
  Check.((has_pending_opt_out = false) bool)
    ~error_msg:"Expected has_pending_opt_out = false, got %L" ;
  Log.info "Submit opt-out operation" ;
  let* () = Client.governance_opt_out ~key:delegate client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Check status after opt-out: should be pending" ;
  let* status =
    Client.RPC.call client
    @@ RPC.get_chain_block_votes_governance_participation_status
         ~delegate:delegate_pkh
         ()
  in
  let is_opted_out = JSON.(status |-> "is_opted_out" |> as_bool) in
  let has_pending_opt_out =
    JSON.(status |-> "has_pending_opt_out" |> as_bool)
  in
  Check.((is_opted_out = false) bool)
    ~error_msg:"Expected is_opted_out = false (pending), got %L" ;
  Check.((has_pending_opt_out = true) bool)
    ~error_msg:"Expected has_pending_opt_out = true, got %L" ;
  Log.info "Bake until end of voting period" ;
  let* {remaining} = get_current_period client in
  let* () =
    repeat (remaining + 1) (fun () -> Client.bake_for_and_wait client)
  in
  Log.info "Check status after period change: should be opted out" ;
  let* status =
    Client.RPC.call client
    @@ RPC.get_chain_block_votes_governance_participation_status
         ~delegate:delegate_pkh
         ()
  in
  let is_opted_out = JSON.(status |-> "is_opted_out" |> as_bool) in
  Check.((is_opted_out = true) bool)
    ~error_msg:"Expected is_opted_out = true after period change, got %L" ;
  Log.info "Submit opt-in operation" ;
  let* () = Client.governance_opt_in ~key:delegate client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Check status after opt-in: should have pending opt-in" ;
  let* status =
    Client.RPC.call client
    @@ RPC.get_chain_block_votes_governance_participation_status
         ~delegate:delegate_pkh
         ()
  in
  let is_opted_out = JSON.(status |-> "is_opted_out" |> as_bool) in
  let has_pending_opt_in = JSON.(status |-> "has_pending_opt_in" |> as_bool) in
  Check.((is_opted_out = true) bool)
    ~error_msg:"Expected is_opted_out = true (still), got %L" ;
  Check.((has_pending_opt_in = true) bool)
    ~error_msg:"Expected has_pending_opt_in = true, got %L" ;
  Log.info "Bake until end of voting period again" ;
  let* {remaining} = get_current_period client in
  let* () =
    repeat (remaining + 1) (fun () -> Client.bake_for_and_wait client)
  in
  Log.info
    "Check status after second period change: should be back to participating" ;
  let* status =
    Client.RPC.call client
    @@ RPC.get_chain_block_votes_governance_participation_status
         ~delegate:delegate_pkh
         ()
  in
  let is_opted_out = JSON.(status |-> "is_opted_out" |> as_bool) in
  Check.((is_opted_out = false) bool)
    ~error_msg:"Expected is_opted_out = false after opt-in, got %L" ;
  (* Bake enough blocks for the new delegate to become active.
     Need consensus_rights_delay + 1 cycles for delegate to appear in
     vote listings. *)
  let blocks_to_bake = (consensus_rights_delay + 1) * blocks_per_cycle in
  Log.info "Bake %d blocks for new delegate to become active" blocks_to_bake ;
  let* () = repeat blocks_to_bake (fun () -> Client.bake_for_and_wait client) in
  (* Verify new delegate is participating in governance by default (opt-in) *)
  Log.info "Check new delegate is participating in governance by default" ;
  let* status =
    Client.RPC.call client
    @@ RPC.get_chain_block_votes_governance_participation_status
         ~delegate:new_delegate.public_key_hash
         ()
  in
  let is_opted_out = JSON.(status |-> "is_opted_out" |> as_bool) in
  let has_pending_opt_in = JSON.(status |-> "has_pending_opt_in" |> as_bool) in
  let has_pending_opt_out =
    JSON.(status |-> "has_pending_opt_out" |> as_bool)
  in
  Check.((is_opted_out = false) bool)
    ~error_msg:
      "Expected new delegate is_opted_out = false (opt-in by default), got %L" ;
  Check.((has_pending_opt_in = false) bool)
    ~error_msg:"Expected new delegate has_pending_opt_in = false, got %L" ;
  Check.((has_pending_opt_out = false) bool)
    ~error_msg:"Expected new delegate has_pending_opt_out = false, got %L" ;
  (* Also verify via voting_info in delegate info *)
  Log.info "Check new delegate voting_info shows participating status" ;
  let* delegate_info =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate new_delegate.public_key_hash
  in
  let gov_status =
    JSON.(delegate_info |-> "voting_info" |-> "governance_participation_status")
  in
  Check.((JSON.is_null gov_status = true) bool)
    ~error_msg:
      "Expected governance_participation_status = null (participating by \
       default), got %L" ;
  let* () = Node.terminate node in
  unit

let register ~protocols = test_governance_participation protocols
