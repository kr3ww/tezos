(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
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

(* Testing
   -------
   Component:    Tenderbake
   Invocation:   dune exec tezt/tests/main.exe -- --file tenderbake.ml
   Subject:      Basic test for Tenderbake and related newly added API components
*)

let team = Tag.layer1

(* ------------------------------------------------------------------------- *)
(* Typedefs *)

let transfer_data =
  (Constant.bootstrap1.alias, Tez.one, Constant.bootstrap2.alias)

let baker = Constant.bootstrap5.alias

let default_overrides protocol =
  (* ensure that blocks must be attested *)
  if Protocol.(number protocol >= 022) then
    [(["consensus_threshold_size"], `Int 6)]
  else [(["consensus_threshold"], `Int 6)]

let init ?overrides protocol =
  let overrides =
    Option.value ~default:(default_overrides protocol) overrides
  in
  let* sandbox_node = Node.init [Synchronisation_threshold 0; Private_mode] in
  let sandbox_endpoint = Client.Node sandbox_node in
  let* sandbox_client = Client.init ~endpoint:sandbox_endpoint () in
  let* parameter_file =
    let base = Either.Right (protocol, None) in
    Protocol.write_parameter_file ~base overrides
  in
  let* () =
    (* activate in the past - let timestamp_delay be the default value of 1 year *)
    Client.activate_protocol ~protocol sandbox_client ~parameter_file
  in
  Log.info "Activated protocol." ;
  return
  @@ ( Tezos_crypto.Hashed.Protocol_hash.of_b58check_exn (Protocol.hash protocol),
       sandbox_endpoint,
       sandbox_client,
       sandbox_node )

let bootstrap_accounts = List.tl Constant.all_secret_keys

let attesters =
  [
    Constant.bootstrap1.alias;
    Constant.bootstrap2.alias;
    Constant.bootstrap3.alias;
    Constant.bootstrap4.alias;
    Constant.bootstrap5.alias;
  ]

let attest endpoint protocol client attesters =
  Client.attest_for ~endpoint ~protocol ~key:attesters ~force:true client

let preattest endpoint protocol client preattesters =
  Client.preattest_for ~endpoint ~protocol ~key:preattesters ~force:true client

let test_bake_two =
  Protocol.register_test
    ~__FILE__
    ~title:"Tenderbake transfer - baking 2"
    ~tags:[team; "baking"; "tenderbake"]
  @@ fun protocol ->
  let* _proto_hash, endpoint, client, _node = init protocol in
  let end_idx = List.length bootstrap_accounts in
  let rec loop i =
    if i = end_idx then Lwt.return_unit
    else
      let baker =
        [
          (List.nth bootstrap_accounts i).alias;
          (List.nth bootstrap_accounts ((i + 3) mod end_idx)).alias;
        ]
      in
      let amount = Tez.of_int (i + 1) in
      let giver = (List.nth bootstrap_accounts ((i + 1) mod end_idx)).alias in
      let receiver =
        (List.nth bootstrap_accounts ((i + 2) mod end_idx)).alias
      in
      Log.info "Phase %d" i ;
      let* () = Client.transfer ~amount ~giver ~receiver client in
      let* () =
        Client.bake_for_and_wait ~endpoint ~protocol ~keys:baker client
      in
      loop (i + 1)
  in
  loop 0

let test_low_level_commands =
  Protocol.register_test
    ~__FILE__
    ~title:"Tenderbake low level commands"
    ~tags:[team; "propose"; "attest"; "preattest"; "tenderbake"; "low_level"]
  @@ fun protocol ->
  let* _proto_hash, endpoint, client, _node = init protocol in
  Log.info "Doing a propose -> preattest -> attest cycle" ;
  let proposer = attesters in
  let preattesters = attesters in
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 3)
      ~giver:Constant.bootstrap1.alias
      ~receiver:Constant.bootstrap2.alias
      client
  in
  let* () = Client.propose_for client ~protocol ~endpoint ~key:proposer in
  let* () = preattest endpoint protocol client preattesters in
  let* () = attest endpoint protocol client attesters in
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 2)
      ~giver:Constant.bootstrap1.alias
      ~receiver:Constant.bootstrap2.alias
      client
  in
  let* () = Client.propose_for client ~protocol ~endpoint ~key:proposer in
  let* () = preattest endpoint protocol client preattesters in
  let* () = attest endpoint protocol client attesters in
  let* () = Client.propose_for client ~protocol ~endpoint ~key:proposer in
  Lwt.return_unit

let find_account public_key_hash' =
  match
    Array.find_opt
      (fun Account.{public_key_hash; _} ->
        String.equal public_key_hash public_key_hash')
      Account.Bootstrap.keys
  with
  | Some v -> v
  | None ->
      Test.fail
        "Could not find a bootstrap account with public_key_hash %s"
        public_key_hash'

let baker_at_round0 ?level client =
  let* json =
    Client.RPC.call client @@ RPC.get_chain_block_helper_baking_rights ?level ()
  in
  match JSON.(json |=> 0 |-> "delegate" |> as_string_opt) with
  | Some delegate_id -> return (find_account delegate_id)
  | None ->
      Test.fail
        "Could not find the baker at round 0 at level %d"
        (Option.value ~default:0 level)

let recipient_initial_balance = Tez.of_int 4_000_000

let find_bootstrap_account_not_in unwanted =
  match
    Array.find_opt
      (fun acct -> not @@ List.mem acct unwanted)
      Account.Bootstrap.keys
  with
  | Some v -> v
  | None ->
      Test.fail
        "Could not find a bootstrap account not in {%s}"
        (String.concat ", "
        @@ List.map (fun Account.{alias; _} -> alias) unwanted)

(* Run one node, and bake, preattest, and attest using the
   client commands. *)
let test_manual_bake =
  let minimal_block_delay = 1 in
  Protocol.register_test
    ~__FILE__
    ~title:"Tenderbake manual bake"
    ~tags:
      [
        team;
        "propose";
        "attest";
        "preattest";
        "tenderbake";
        "low_level";
        "manual";
      ]
  @@ fun protocol ->
  let* _proto_hash, _endpoint, client, node =
    let consensus_threshold_name =
      if Protocol.(number protocol >= 022) then "consensus_threshold_size"
      else "consensus_threshold"
    in
    init
      ~overrides:
        [
          (["minimal_block_delay"], `String_of_int minimal_block_delay);
          (["delay_increment_per_round"], `String_of_int 1);
          ([consensus_threshold_name], `Int 45);
          (["consensus_committee_size"], `Int 67);
          (* because [number_of_shards] has to be at most [consensus_committee_size] *)
          (["dal_parametric"; "number_of_shards"], `Int 32);
        ]
      protocol
  in

  Log.info "Choose players" ;
  (* we will make a transfer to someone who is not baking, to simplify
     the computation of the expected balance *)
  let* level2_baker = baker_at_round0 client in
  let* level3_baker = baker_at_round0 ~level:3 client in
  (* recipient should also be different from bootstrap1 because
     bootstrap1 makes the transfer and we don't want a self-transfer *)
  let recipient =
    find_bootstrap_account_not_in
      [Account.Bootstrap.keys.(0); level2_baker; level3_baker]
  in
  Log.info
    "Chose players level2_baker = %s, level3_baker = %s, and recipient = %s "
    level2_baker.alias
    level3_baker.alias
    recipient.alias ;

  Log.info "Bake" ;
  let* () =
    Client.propose_for client ~minimal_timestamp:true ~key:[level2_baker.alias]
  in

  (* Test balance of the receipient takes into account deposits taken at level 2 *)
  Log.info "Deposit" ;
  let* balance = Client.get_balance_for client ~account:recipient.alias in
  let* deposit =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate_frozen_deposits
         recipient.public_key_hash
  in
  Check.(balance = Tez.(recipient_initial_balance - deposit))
    Tez.typ
    ~__LOC__
    ~error_msg:"Expected balance %R, got %L" ;

  Log.info "Wait for level 2" ;
  let* (_ : int) = Node.wait_for_level node 2 in

  Log.info "Preattest" ;
  let attesters =
    [
      Constant.bootstrap1.alias;
      Constant.bootstrap2.alias;
      Constant.bootstrap3.alias;
      Constant.bootstrap4.alias;
    ]
  in
  let* () = Client.preattest_for ~protocol ~key:attesters ~force:true client in

  let giver = "bootstrap1" in
  Log.info "Transfer from giver %s to recipient %s" giver recipient.alias ;
  let transfer_amount = Tez.of_int 500 in
  let fee = Tez.of_mutez_int 100_000 in
  let process =
    Client.spawn_transfer
      ~amount:transfer_amount
      ~giver:"bootstrap1"
      ~receiver:recipient.alias
      ~fee
      client
  in
  let* client_output = Process.check_and_read_stdout process in
  let* operation_hash =
    match client_output =~* rex "Operation hash is '?(o\\w{50})'" with
    | None ->
        Test.fail
          "Cannot extract operation hash from client_output: %s"
          client_output
    | Some hash -> return hash
  in
  Log.info "Transfer injected with operation hash %s" operation_hash ;

  Log.info "Attest" ;
  let* () = Client.attest_for ~protocol ~key:attesters ~force:true client in

  Log.info "Test that %s is pending" operation_hash ;
  let* pending_ops =
    Client.RPC.call client @@ RPC.get_chain_mempool_pending_operations ()
  in
  let op_hashes =
    JSON.(
      pending_ops |-> "validated" |> as_list
      |> List.map (fun op -> op |-> "hash" |> as_string))
  in
  Check.(list_mem string)
    ~__LOC__
    operation_hash
    op_hashes
    ~error_msg:"Expected to find operation_hash %L in pending operations %R" ;

  Log.info "Bake again" ;
  Log.info "Sleep a bit" ;
  let* () = Lwt_unix.sleep (2.0 *. float_of_int minimal_block_delay) in
  let* () =
    Client.propose_for client ~minimal_timestamp:true ~key:[level3_baker.alias]
  in

  Log.info "Wait for level 3" ;
  let* (_ : int) = Node.wait_for_level node 3 in

  Log.info "Test balance" ;
  let* balance = Client.get_balance_for client ~account:recipient.alias in
  let* deposit =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate_frozen_deposits
         recipient.public_key_hash
  in
  Check.(balance = Tez.(recipient_initial_balance + transfer_amount - deposit))
    Tez.typ
    ~__LOC__
    ~error_msg:"Expected balance of recipient to be %R, got %L" ;

  Log.info "Test bake fails" ;
  let bake_should_fail = Client.spawn_bake_for ~keys:["bootstrap1"] client in
  let* std_err =
    Process.check_and_read_stderr ~expect_failure:true bake_should_fail
  in
  if std_err =~! rex "Delegates do not have enough voting power." then
    Test.fail ~__LOC__ "Baking should have failed." ;

  unit

let test_manual_bake_null_threshold =
  let minimal_block_delay = 1 in
  Protocol.register_test
    ~__FILE__
    ~title:"Tenderbake manual bake null threshold"
    ~tags:
      [
        team;
        "propose";
        "attest";
        "preattest";
        "tenderbake";
        "low_level";
        "manual";
      ]
  @@ fun protocol ->
  let* _proto_hash, _endpoint, client, node =
    let consensus_threshold_name =
      if Protocol.(number protocol >= 022) then "consensus_threshold_size"
      else "consensus_threshold"
    in

    init
      ~overrides:
        [
          (["minimal_block_delay"], `String_of_int minimal_block_delay);
          (["delay_increment_per_round"], `String_of_int 1);
          ([consensus_threshold_name], `Int 0);
          (["consensus_committee_size"], `Int 67);
          (* because [number_of_shards] has to be at most [consensus_committee_size] *)
          (["dal_parametric"; "number_of_shards"], `Int 32);
        ]
      protocol
  in

  Log.info "Choose players" ;
  (* we will make a transfer to someone who is not baking, to simplify
     the computation of the expected balance *)
  let* level2_baker = baker_at_round0 client in
  let* level3_baker = baker_at_round0 ~level:3 client in
  (* recepient should also be different from bootstrap1 because
     bootstrap1 makes the transfer and we don't want a self-transfer *)
  let recipient =
    find_bootstrap_account_not_in
      [Account.Bootstrap.keys.(0); level2_baker; level3_baker]
  in
  Log.info
    "Chose players level2_baker = %s, level3_baker = %s, and recipient = %s "
    level2_baker.alias
    level3_baker.alias
    recipient.alias ;

  Log.info "Bake" ;
  let* () =
    Client.propose_for client ~minimal_timestamp:true ~key:[level2_baker.alias]
  in

  Log.info "Wait for level 2" ;
  let* (_ : int) = Node.wait_for_level node 2 in

  let giver = "bootstrap1" in
  Log.info "Transfer from giver %s to recipient %s" giver recipient.alias ;
  let transfer_amount = Tez.of_int 500 in
  let* () =
    Client.transfer
      ~amount:transfer_amount
      ~giver
      ~receiver:recipient.alias
      client
  in

  Log.info "Bake again" ;
  let* () =
    Client.propose_for client ~minimal_timestamp:true ~key:[level3_baker.alias]
  in

  Log.info "Wait for level 3" ;
  let* (_ : int) = Node.wait_for_level node 3 in

  Log.info "Test balance" ;
  let* balance = Client.get_balance_for client ~account:recipient.alias in
  let* deposit =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate_frozen_deposits
         recipient.public_key_hash
  in
  Check.(balance = Tez.(recipient_initial_balance + transfer_amount - deposit))
    Tez.typ
    ~__LOC__
    ~error_msg:"Expected balance of recipient to be %R, got %L" ;

  unit

let test_repropose =
  Protocol.register_test
    ~__FILE__
    ~title:"Tenderbake low level repropose"
    ~tags:
      [
        team;
        "propose";
        "attest";
        "preattest";
        "tenderbake";
        "low_level";
        "repropose";
      ]
  @@ fun protocol ->
  let* _proto_hash, endpoint, client, _node = init protocol in
  Log.info "Doing a propose -> preattest -> attest cycle" ;
  let proposer = attesters in
  let preattesters = attesters in
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 3)
      ~giver:Constant.bootstrap1.alias
      ~receiver:Constant.bootstrap2.alias
      client
  in
  let* () = Client.propose_for client ~protocol ~endpoint ~key:proposer in
  let* () = preattest endpoint protocol client preattesters in
  let* () = attest endpoint protocol client attesters in
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 2)
      ~giver:Constant.bootstrap1.alias
      ~receiver:Constant.bootstrap2.alias
      client
  in
  let* () = Client.propose_for client ~protocol ~endpoint ~key:proposer in
  let sleeping_time = 5. in
  Log.debug "Waiting %.0fs so that the previous round ends" sleeping_time ;
  let* () = Lwt_unix.sleep sleeping_time in
  let* () = Client.propose_for client ~protocol ~endpoint ~key:proposer in
  Lwt.return_unit

(* Construct a 2-level re-org scenario.

   In Tenderbake, payload finality requires 1 confirmation and block finality
   requires 2 confirmations. Different validators may decide on the same
   payload at different rounds, producing blocks that agree on content but
   differ in their header (round number). A block's fitness includes the
   predecessor's round as its 4th component (negated), so the chain built on
   a lower-round predecessor has better head fitness, even if the predecessor
   block itself had lower fitness at its own level.

   --- Real-world scenario ---

   In a real network, the 2-level re-org arises from message propagation
   delays rather than a clean partition. Consider fork_level:

   1. The round-0 proposer broadcasts its block. All validators see it and
      attest at round 0.
   2. Some attestations propagate slowly. One group of nodes collects enough
      round-0 attestations to form a QC and moves on to the next level.
   3. Another group does not receive enough round-0 attestations in time.
      After the round timeout, the round-1 proposer proposes a new block.
      Validators on this side attest at round 1. Crucially, attesting at a
      different round of the same level is NOT double-attesting: the protocol
      only considers same-level, same-round attestations with different
      payloads (or branches) as punishable (see misbehaviour_repr.ml). So
      validators who already attested at round 0 can also attest at round 1
      without risk of slashing.
   4. Both groups now have enough attestation power to bake at the next
      level. One group's chain has a round-0 predecessor, the other has a
      round-1 predecessor.
   5. When the network heals, nodes on the round-1 side discover the
      round-0 chain. Because the fitness at the next level favours a lower
      predecessor round (4th fitness component: -(0)-1 > -(1)-1), those
      nodes switch to the round-0 chain, replacing blocks at both
      fork_level and next_level: a 2-level re-org.

   Note that the 2/3 quorum threshold (171 out of 256 slots) means no strict
   partition of validators can independently form two QCs (since
   2/3 + 2/3 > 1). The scenario above works because the SAME validators
   contribute attestations to both rounds -- this is the key mechanism.

   --- Test simplification ---

   The Tezt framework models network issues as clean disconnects, which
   cannot capture the partial propagation delays described above. To
   simulate the effect, we inject attestations from ALL 5 delegates on
   EACH disconnected node after baking fork_level. This means each
   delegate's key is used on both nodes (signing round-1 attestations on
   Node 1 and round-0 attestations on Node 2), which would not happen in
   a real deployment where each baker's key lives on a single node. The
   attestation operations themselves are valid and non-slashable (different
   rounds), so the protocol-level behaviour is faithful -- only the key
   management is simplified.

   --- Test structure ---

   The test creates a fork where:
   - Node 1 bakes at fork_level with round 1 (higher fitness at fork_level)
   - Node 2 bakes at fork_level with round 0 (lower fitness at fork_level)
   - Both extend their chains by one more level (next_level)
   At next_level, Node 2's chain has strictly better fitness (4th component:
   -(0)-1 > -(1)-1). When the nodes reconnect, Node 1 switches to Node 2's
   chain, replacing blocks at both fork_level and next_level: a 2-level
   re-org. *)

let baker_at_round ?level round client =
  let* json =
    Client.RPC.call client @@ RPC.get_chain_block_helper_baking_rights ?level ()
  in
  match JSON.(json |=> round |-> "delegate" |> as_string_opt) with
  | Some delegate_id -> return delegate_id
  | None ->
      Test.fail
        "Could not find the baker at round %d for level %s"
        round
        (match level with None -> "head" | Some level -> string_of_int level)

let wait_for_branch_switch node level =
  let filter json =
    match JSON.(json |-> "level" |> as_int_opt) with
    | Some l when l = level -> Some ()
    | Some _ -> None
    | None -> None
  in
  Node.wait_for node "branch_switch.v0" filter

let test_two_levels_reorg =
  Protocol.register_test
    ~__FILE__
    ~title:"Tenderbake 2-level re-org"
    ~tags:[team; "tenderbake"; "reorg"]
  @@ fun protocol ->
  let consensus_threshold_name =
    if Protocol.(number protocol >= 022) then "consensus_threshold_size"
    else "consensus_threshold"
  in
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Either.Right (protocol, None))
      [([consensus_threshold_name], `Int 171)]
  in
  let nodes_args = Node.[Synchronisation_threshold 0; Connections 1] in
  let* node1, client1 =
    Client.init_with_protocol ~protocol ~nodes_args ~parameter_file `Client ()
  in
  let* node2, client2 = Client.init_with_node ~nodes_args `Client () in
  let* () =
    Client.Admin.connect_address ~endpoint:(Node node1) ~peer:node2 client1
  in
  let* () =
    repeat 2 (fun () -> Client.bake_for_and_wait ~keys:attesters client1)
  in
  let* current_level = Node.get_level node1 in
  let* _ = Node.wait_for_level node2 current_level in
  let* sync_hash = Node.RPC.call node1 @@ RPC.get_chain_block_hash () in
  Log.info "Both nodes synced at level %d (head: %s)" current_level sync_hash ;

  let node1_keys =
    [
      Constant.bootstrap1.alias;
      Constant.bootstrap2.alias;
      Constant.bootstrap3.alias;
    ]
  in
  let node2_keys = [Constant.bootstrap4.alias; Constant.bootstrap5.alias] in

  (* Find a level where round 0 and round 1 have different bakers, so that
     we can force each node to bake at a specific round. *)
  let* fork_level, baker_round0, baker_round1 =
    let rec find level =
      let* b0 = baker_at_round ~level 0 client1 in
      let* b1 = baker_at_round ~level 1 client1 in
      if b0 <> b1 then return (level, b0, b1)
      else
        let* () = Client.bake_for_and_wait ~keys:attesters client1 in
        let* current = Node.get_level node1 in
        let* _ = Node.wait_for_level node2 current in
        find (current + 1)
    in
    find (current_level + 1)
  in
  let next_level = fork_level + 1 in
  Log.info
    "fork_level = %d (round 0: %s, round 1: %s)"
    fork_level
    baker_round0
    baker_round1 ;

  (* Inject attestations from all 5 delegates for the current head while
     both nodes are still connected. This ensures both mempools have
     enough attestation power (256 slots >= 171 threshold) for the
     fork_level bake. *)
  let* () = Client.attest_for ~protocol ~key:attesters ~force:true client1 in
  Log.info "Injected attestations from all delegates for current head" ;

  (* Disconnect the two nodes *)
  let* node2_id = Node.wait_for_identity node2 in
  let* () =
    Client.Admin.kick_peer ~endpoint:(Node node1) ~peer:node2_id client1
  in
  Log.info "Nodes disconnected" ;

  (* Node 1: bake at fork_level round 1 (higher fitness at this level).
     The baker uses attestations from the mempool (all 5 delegates for
     the previous level, injected above). *)
  let* () = Client.bake_for_and_wait ~keys:[baker_round1] client1 in
  let* n1_fl_head = Node.RPC.call node1 @@ RPC.get_chain_block_hash () in
  let* n1_fl_pred =
    Node.RPC.call node1 @@ RPC.get_chain_block_hash ~block:"head~1" ()
  in
  Log.info
    "Node 1: baked level %d at round 1 (head: %s, pred: %s)"
    fork_level
    n1_fl_head
    n1_fl_pred ;

  (* Node 2: bake at fork_level round 0 (lower fitness at this level) *)
  let* () = Client.bake_for_and_wait ~keys:[baker_round0] client2 in
  let* n2_fl_head = Node.RPC.call node2 @@ RPC.get_chain_block_hash () in
  let* n2_fl_pred =
    Node.RPC.call node2 @@ RPC.get_chain_block_hash ~block:"head~1" ()
  in
  Log.info
    "Node 2: baked level %d at round 0 (head: %s, pred: %s)"
    fork_level
    n2_fl_head
    n2_fl_pred ;

  (* Inject attestations from all 5 delegates on each disconnected node
     for fork_level. This is a simplification: in a real network, each
     delegate's key lives on a single node, but the same validators
     contribute attestations to both rounds via P2P propagation before
     the delay takes full effect. Here we simulate this by having all
     keys available on both nodes. The resulting attestation operations
     are protocol-valid and non-slashable (different rounds). See the
     comment above for the full real-world scenario. *)
  let* () = Client.attest_for ~protocol ~key:attesters ~force:true client1 in
  Log.info
    "Node 1: injected attestations from all delegates for level %d (simulating \
     cross-round attestation, see test comment)"
    fork_level ;
  let* () = Client.attest_for ~protocol ~key:attesters ~force:true client2 in
  Log.info
    "Node 2: injected attestations from all delegates for level %d (simulating \
     cross-round attestation, see test comment)"
    fork_level ;

  (* Both nodes extend their branch by one more block. Each node uses only
     its own partition of delegate keys for proposing. *)
  let* () = Client.bake_for_and_wait ~keys:node1_keys client1 in
  let* n1_nl_head = Node.RPC.call node1 @@ RPC.get_chain_block_hash () in
  let* n1_nl_pred =
    Node.RPC.call node1 @@ RPC.get_chain_block_hash ~block:"head~1" ()
  in
  Log.info
    "Node 1: baked level %d (predecessor round = 1, head: %s, pred: %s)"
    next_level
    n1_nl_head
    n1_nl_pred ;
  let* () = Client.bake_for_and_wait ~keys:node2_keys client2 in
  let* n2_nl_head = Node.RPC.call node2 @@ RPC.get_chain_block_hash () in
  let* n2_nl_pred =
    Node.RPC.call node2 @@ RPC.get_chain_block_hash ~block:"head~1" ()
  in
  Log.info
    "Node 2: baked level %d (predecessor round = 0, head: %s, pred: %s)"
    next_level
    n2_nl_head
    n2_nl_pred ;

  (* Verify pre-reorg state *)
  let* round_n1 =
    Node.RPC.call node1 @@ RPC.get_chain_block_helper_round ~block:"head~1" ()
  in
  let* round_n2 =
    Node.RPC.call node2 @@ RPC.get_chain_block_helper_round ~block:"head~1" ()
  in
  Log.info
    "Pre-reorg: node1 round at level %d = %d, node2 round at level %d = %d"
    fork_level
    round_n1
    fork_level
    round_n2 ;
  Check.(
    (round_n1 = 1) int ~error_msg:"Expected node1 round 1 at fork_level, got %L") ;
  Check.(
    (round_n2 = 0) int ~error_msg:"Expected node2 round 0 at fork_level, got %L") ;

  (* Register the branch_switch listener before reconnecting. The switch
     fires at next_level (not fork_level) because the node evaluates node2's
     fork_level block first and rejects it (round 1 > round 0 at that level),
     then accepts node2's next_level block which has better fitness due to
     the lower predecessor round. *)
  let wait_switch = wait_for_branch_switch node1 next_level in

  (* Start monitoring validated blocks on node1 before reconnecting.
     This streams JSON objects for each block validated by the node,
     letting us observe the re-org as it happens. *)
  let validated_blocks = ref [] in
  let* close_monitor =
    Node.RPC.call_streamed node1 RPC.get_monitor_validated_blocks (fun json ->
        let hash = JSON.(json |-> "hash" |> as_string) in
        let level = JSON.(json |-> "header" |-> "level" |> as_int) in
        validated_blocks := (level, hash) :: !validated_blocks)
  in

  (* Reconnect: node1 should switch to node2's chain because the head
     fitness at next_level is better on node2's chain (lower predecessor
     round). This replaces both fork_level and next_level on node1. *)
  Log.info "Reconnecting nodes" ;
  let* () =
    Client.Admin.connect_address ~endpoint:(Node node1) ~peer:node2 client1
  in
  Log.info "Waiting for 2-level branch switch on node1" ;
  let* () = wait_switch in
  Log.info "Branch switch detected" ;

  let* () = Lwt_unix.sleep 1.0 in
  let* () = close_monitor () in
  List.iter
    (fun (level, hash) ->
      Log.info "monitor/validated_blocks on node1: level %d, hash %s" level hash)
    (List.rev !validated_blocks) ;

  (* Verify post-reorg: node1 adopted node2's round-0 block at fork_level *)
  let* round_after =
    Node.RPC.call node1 @@ RPC.get_chain_block_helper_round ~block:"head~1" ()
  in
  Log.info "Post-reorg: node1 round at level %d = %d" fork_level round_after ;
  Check.(
    (round_after = 0)
      int
      ~error_msg:
        "Expected node1 to have round 0 at fork_level after reorg, got %L") ;

  (* Verify both nodes now agree on the same head *)
  let* hash1 = Node.RPC.call node1 @@ RPC.get_chain_block_hash () in
  let* hash2 = Node.RPC.call node2 @@ RPC.get_chain_block_hash () in
  Log.info "node1 head = %s" hash1 ;
  Log.info "node2 head = %s" hash2 ;
  Check.(
    (hash1 = hash2)
      string
      ~error_msg:"Expected both nodes to agree on head after reorg: %L vs %R") ;
  unit

let register ~protocols =
  test_bake_two protocols ;
  test_low_level_commands protocols ;
  test_manual_bake protocols ;
  test_manual_bake_null_threshold protocols ;
  test_repropose protocols ;
  test_two_levels_reorg protocols
