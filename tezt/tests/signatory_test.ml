(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Signatory remote signer
   Invocation:   SIGNATORY_BIN=/path/to/signatory \
                   dune exec tezt/tests/main.exe -- --file signatory_test.ml
   Subject:      Run a baker and perform a transfer while delegating all
                 signing to the external Signatory remote signer
                 (https://github.com/ecadlabs/signatory), to assess its
                 compatibility with the current protocol.

   Note: the [signatory] binary is NOT built by Octez. Point [SIGNATORY_BIN]
   at a downloaded release binary (or have [signatory] on [$PATH]) to run
   these tests locally. *)

let team = Tag.layer1

(* A signing key allowed to sign everything a baker and a wallet need.
   The point of these tests is to surface protocol-parsing incompatibilities
   in Signatory, not policy misconfiguration, so we keep the policy permissive. *)
let signing_key ?(allow_proof_of_possession = false) account : Signatory.key =
  {
    account;
    active = true;
    log_payloads = true;
    allow_proof_of_possession;
    restrictions =
      [
        `Block;
        `Attestation;
        `Preattestation;
        `Generic
          [
            `Failing_noop;
            `Transaction;
            `Reveal;
            `Delegation;
            `Origination;
            `Seed_nonce_revelation;
            `Update_consensus_key;
            `Set_deposits_limit;
            `Increase_paid_storage;
          ];
      ];
  }

(* Same intent as [signer_test.ml]'s [signer_test], but using Signatory as the
   remote signer backend instead of octez-signer. *)
let signatory_baker_test protocol ~keys =
  let* signatory = Signatory.init (List.map signing_key keys) in
  let* parameter_file =
    Protocol.write_parameter_file
      ~overwrite_bootstrap_accounts:(Some (List.map (fun k -> (k, None)) keys))
      ~base:(Right (protocol, None))
      []
  in
  let* node, client =
    Client.init_with_protocol
      ~keys:[Constant.activator]
      `Client
      ~protocol
      ~timestamp:Now
      ~parameter_file
      ()
  in
  let uri = Signatory.uri signatory in
  let* () =
    (* Tell the client/baker to ask Signatory for the bootstrap keys. *)
    Lwt_list.iter_s
      (fun (account : Account.key) ->
        Client.import_signer_key
          client
          ~alias:account.alias
          ~public_key_hash:account.public_key_hash
          ~signer:uri)
      keys
  in
  let level_2_promise = Node.wait_for_level node 2 in
  let level_3_promise = Node.wait_for_level node 3 in
  let* baker = Agnostic_baker.init node client in
  let* _ = level_2_promise in
  Log.info "New head at level 2" ;
  let* _ = level_3_promise in
  Log.info "New head at level 3" ;
  (* Sign and inject a generic operation (transfer) through Signatory. *)
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 1)
      ~giver:Constant.bootstrap1.alias
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Node.wait_for_level node 4 in
  Log.info "Transfer baked at level 4" ;
  let* () = Agnostic_baker.terminate baker in
  unit

let signatory_simple_test =
  Protocol.register_test
    ~__FILE__
    ~title:"signatory baker and transfer test"
    ~tags:[team; "signatory"; "signer"; "baker"; "tz1"]
    ~uses:(fun _protocol -> [Constant.octez_agnostic_baker])
  @@ fun protocol ->
  signatory_baker_test protocol ~keys:(Account.Bootstrap.keys |> Array.to_list)

(* Same intent as [signer_test.ml]'s [signer_bls_test]: sign transfers for a
   BLS (tz4) account through Signatory. Exercises Signatory's BLS signing path
   against the protocol. *)
let signatory_bls_test =
  Protocol.register_test
    ~__FILE__
    ~title:"signatory BLS test"
    ~tags:[team; "signatory"; "signer"; "bls"; "tz4"]
    ~uses:(fun _protocol -> [])
  @@ fun protocol ->
  let* _node, client = Client.init_with_protocol `Client ~protocol () in
  let* signatory =
    Signatory.init
      [signing_key ~allow_proof_of_possession:true Constant.tz4_account]
  in
  let* () =
    let Account.{alias; public_key_hash; _} = Constant.tz4_account in
    Client.import_signer_key
      client
      ~alias
      ~public_key_hash
      ~signer:(Signatory.uri signatory)
  in
  (* Fund the tz4 account. *)
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.public_key_hash
      ~receiver:Constant.tz4_account.public_key_hash
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* () = Client.bake_for_and_wait client in
  let get_balance_tz4 client =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_balance
         ~id:Constant.tz4_account.public_key_hash
         ()
  in
  let* balance_0 = get_balance_tz4 client in
  (* Have the tz4 account sign and send a transfer through Signatory. *)
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 5)
      ~giver:Constant.tz4_account.public_key_hash
      ~receiver:Constant.bootstrap1.public_key_hash
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* balance_1 = get_balance_tz4 client in
  Check.((Tez.mutez_int64 balance_0 > Tez.mutez_int64 balance_1) int64)
    ~error_msg:"Tz4 sender has not decreased balance after transfer" ;
  unit

(* Register a BLS (tz4) consensus key for a delegate, with both the delegate
   key and the consensus key served by Signatory. This exercises Signatory
   signing the [update_consensus_key] operation AND producing the BLS
   proof-of-possession for the new consensus key (fetched by the client from
   Signatory's [/bls_prove_possession] endpoint). This is a protocol feature
   that is most likely to expose Signatory/protocol incompatibilities. *)
let signatory_consensus_key_test =
  Protocol.register_test
    ~__FILE__
    ~title:"signatory consensus key test"
    ~tags:[team; "signatory"; "signer"; "bls"; "consensus_key"]
    ~uses:(fun _protocol -> [])
  @@ fun protocol ->
  let delegate = Constant.bootstrap1 in
  let consensus_key = Constant.tz4_account in
  let* _node, client = Client.init_with_protocol `Client ~protocol () in
  let* signatory =
    Signatory.init
      [
        signing_key delegate;
        signing_key ~allow_proof_of_possession:true consensus_key;
      ]
  in
  let uri = Signatory.uri signatory in
  (* Force-import the delegate (already in the wallet as a local key) and the
     consensus key as remote Signatory keys so that all signing goes through
     Signatory. *)
  let* () =
    Lwt_list.iter_s
      (fun (account : Account.key) ->
        Client.import_signer_key
          client
          ~force:true
          ~alias:account.alias
          ~public_key_hash:account.public_key_hash
          ~signer:uri)
      [delegate; consensus_key]
  in
  let* () =
    Client.update_consensus_key
      ~src:delegate.alias
      ~pk:consensus_key.alias
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Consensus key update for %s baked" delegate.alias ;
  unit

(* Same intent as [signer_test.ml]'s [signer_prove_possession_test]: a BLS
   consensus key can only be registered if the signer is allowed to answer
   proof-of-possession requests. Checks that Signatory refuses by default and
   accepts once [allow_proof_of_possession] is set. *)
let signatory_prove_possession_test =
  Protocol.register_test
    ~__FILE__
    ~title:"signatory prove possession test"
    ~tags:[team; "signatory"; "signer"; "bls"; "prove"; "possession"]
    ~uses:(fun _protocol -> [])
  @@ fun protocol ->
  let* _node, client = Client.init_with_protocol `Client ~protocol () in
  (* Signatory NOT allowed to prove possession: setting a consensus key fails. *)
  let* signatory_ko = Signatory.init [signing_key Constant.tz4_account] in
  let alias_ko = "alias_ko" in
  let* () =
    Client.import_signer_key
      ~alias:alias_ko
      client
      ~signer:(Signatory.uri signatory_ko)
      ~public_key_hash:Constant.tz4_account.public_key_hash
  in
  let process =
    Client.spawn_set_consensus_key
      client
      ~account:Constant.bootstrap1.alias
      ~key:alias_ko
  in
  let* () =
    Process.check_error ~msg:(rex "proof of possession is not allowed") process
  in
  Signatory.terminate signatory_ko ;
  (* Signatory allowed to prove possession: setting a consensus key succeeds. *)
  let* signatory_ok =
    Signatory.init
      [signing_key ~allow_proof_of_possession:true Constant.tz4_account]
  in
  let alias_ok = "alias_ok" in
  let* () =
    Client.import_signer_key
      ~force:true
      ~alias:alias_ok
      client
      ~signer:(Signatory.uri signatory_ok)
      ~public_key_hash:Constant.tz4_account.public_key_hash
  in
  let process =
    Client.spawn_set_consensus_key
      client
      ~account:Constant.bootstrap2.alias
      ~key:alias_ok
  in
  Process.check process

let register ~protocols =
  signatory_simple_test protocols ;
  signatory_bls_test protocols ;
  signatory_consensus_key_test protocols ;
  signatory_prove_possession_test protocols
