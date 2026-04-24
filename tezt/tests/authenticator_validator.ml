(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Authenticator validator-contract PoC (Tier A, Alpha-only)
   Invocation:   dune exec tezt/tests/main.exe -- --file authenticator_validator.ml
   Subject:      Scenario coverage that runs against the current built-in
                 authenticator and will be retargeted once the validator
                 contract PoC lands. See
                 session-notes/authenticator-validator-contract-test-plan.md §2,
                 §6, §9, §11.
*)

let team = Tag.layer1

let tags extra = [team; "client"; "authenticator"; "validator_contract"] @ extra

(* ------------------------------------------------------------------------ *)
(* Scenario harness                                                          *)
(* ------------------------------------------------------------------------ *)

(** Activate Alpha and return a client with a node attached. *)
let setup protocol =
  let parameter_file =
    Protocol.parameter_file ~constants:Constants_test protocol
  in
  Client.init_with_protocol ~parameter_file `Client ~protocol ()

(** A named key set usable with [Client.set_multiple_keys_for]. The second
    entry's key-name is [default] to match the client's convention for a
    bare transfer without [--key-name]. *)
let default_three_keys =
  [
    ("key2", Constant.bootstrap2.alias);
    ("key3", Constant.bootstrap3.alias);
    ("default", Constant.bootstrap4.alias);
  ]

let burn_cap = Tez.parse_floating "0.1"

let transfer_fee = Tez.parse_floating "0.0006"

let auth_update_fee = Tez.parse_floating "0.01"

(** Read the on-chain counter of a contract as an [int]. *)
let get_counter ~id client =
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_counter ~id ()
  in
  return (JSON.as_int json)

(** Read the manager-key RPC as a JSON value. Returns [`Null] if the account
    is not revealed. *)
let get_manager_key ~id client =
  Client.RPC.call client
  @@ RPC.get_chain_block_context_contract_manager_key ~id ()

(* ------------------------------------------------------------------------ *)
(* Scenario: single key — reveal + transfer                                  *)
(* ------------------------------------------------------------------------ *)

let test_reveal_and_single_key_transfer =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: reveal fresh tz1 and single-key transfer"
    ~tags:(tags ["single_key"; "reveal"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let fresh =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"fresh_single"
  in
  Log.info "Import fresh key %s (%s)" fresh.alias fresh.public_key_hash ;
  let* () =
    Client.import_secret_key client fresh.secret_key ~alias:fresh.alias
  in
  Log.info "Fund fresh account with 10 tez from bootstrap1" ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:fresh.alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Account should be un-revealed before first spend" ;
  let* manager_before = get_manager_key ~id:fresh.public_key_hash client in
  Check.is_true
    (JSON.is_null manager_before)
    ~__LOC__
    ~error_msg:"Expected unrevealed manager_key (null), got %L" ;
  Log.info "Reveal the fresh account" ;
  let*! () = Client.reveal ~src:fresh.alias client in
  let* () = Client.bake_for_and_wait client in
  let* manager_after = get_manager_key ~id:fresh.public_key_hash client in
  Check.is_true
    (not (JSON.is_null manager_after))
    ~__LOC__
    ~error_msg:"Expected manager_key to be set after reveal, got %L" ;
  Log.info "Single-key transfer from the now-revealed account" ;
  let* counter_before = get_counter ~id:fresh.public_key_hash client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:fresh.alias
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:fresh.public_key_hash client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance by 1 after single-key transfer: %L -> %R") ;
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: multi-key — set, then spend with each named key                 *)
(* ------------------------------------------------------------------------ *)

let test_multi_key_set_spend_each =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: set multi-key and spend with each name"
    ~tags:(tags ["multi_key"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  Log.info "Install three named keys (key2, key3, default) on %s" src ;
  let* () =
    Client.set_multiple_keys_for
      ~fee:auth_update_fee
      client
      ~source:src
      ~named_keys:default_three_keys
  in
  let* () = Client.bake_for_and_wait client in
  let spend ?key_name () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap5.alias
      ~burn_cap
      ~fee:transfer_fee
      ?key_name
      client
  in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let* c0 = get_counter ~id:src_pkh client in
  Log.info "Spend with no --key-name (signs with the 'default' name)" ;
  let* () = spend () in
  let* () = Client.bake_for_and_wait client in
  Log.info "Spend with --key-name key2" ;
  let* () = spend ~key_name:"key2" () in
  let* () = Client.bake_for_and_wait client in
  Log.info "Spend with --key-name key3" ;
  let* () = spend ~key_name:"key3" () in
  let* () = Client.bake_for_and_wait client in
  let* c1 = get_counter ~id:src_pkh client in
  Check.(
    (c1 = c0 + 3)
      int
      ~__LOC__
      ~error_msg:"Counter should advance by 3 after three spends: %L -> %R") ;
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: multi-key rejection for an unknown --key-name (client CLI)      *)
(* ------------------------------------------------------------------------ *)

let test_transfer_unknown_key_name_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: --key-name absent from authenticator rejected"
    ~tags:(tags ["multi_key"; "cli"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let* () =
    Client.set_multiple_keys_for
      ~fee:auth_update_fee
      client
      ~source:src
      ~named_keys:default_three_keys
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Attempting --key-name 'does_not_exist' should fail" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"does_not_exist"
      client
  in
  (* The exact error string is pinned once the contract path lands; for now
     we only require the process to fail so the test has a stable shape. The
     [key_name_error_msg_regex] constant below is the single place to update
     when normalized error ids ship. *)
  let* _ = Process.check_error process in
  unit

(* The error message to pin once the error enum is frozen. Today the client
   reports an unknown-key-name failure with a message that varies across
   protocols; once the validator-contract path normalizes it to a stable id
   (see test-plan §3.4), replace [Process.check_error] above with
   [Process.check_error ~msg:key_name_error_msg_regex]. *)
let _key_name_error_msg_regex =
  rex "unknown key[- ]?name|Authenticator_rejected"

(* ------------------------------------------------------------------------ *)
(* Scenario: replay protection — same-counter re-injection rejected          *)
(* §11 test_replay_protection_unchanged                                      *)
(* ------------------------------------------------------------------------ *)

let test_counter_replay_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: same-counter replay rejected"
    ~tags:(tags ["negative"; "replay"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let* counter_start = get_counter ~id:src_pkh client in
  let next = counter_start + 1 in
  Log.info "Transfer with explicit counter %d" next ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~counter:next
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Re-injecting with the same counter %d must fail" next ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~counter:next
      client
  in
  let* _ = Process.check_error ~msg:(rex "counter") process in
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: counter-gap rejection — skipped counter rejected                *)
(* §2 Edge cases                                                              *)
(* ------------------------------------------------------------------------ *)

let test_counter_gap_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: skipped counter (gap) rejected"
    ~tags:(tags ["negative"; "counter"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let* counter_start = get_counter ~id:src_pkh client in
  let gap = counter_start + 5 in
  Log.info "Transfer with non-sequential counter %d must fail" gap ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~counter:gap
      client
  in
  let* _ = Process.check_error ~msg:(rex "counter") process in
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: self-transfer with a multi-key authenticator                    *)
(* §2 Edge cases — self-transfer                                              *)
(* ------------------------------------------------------------------------ *)

let test_self_transfer_with_named_key =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: self-transfer under multi-key auth"
    ~tags:(tags ["multi_key"; "edge_case"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let* () =
    Client.set_multiple_keys_for
      ~fee:auth_update_fee
      client
      ~source:src
      ~named_keys:default_three_keys
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_before = get_counter ~id:src_pkh client in
  Log.info "Self-transfer with --key-name key2" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:src
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"key2"
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:src_pkh client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:"Counter should advance exactly 1 on self-transfer: %L -> %R") ;
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: set_multiple_keys_for with an empty list rejected client-side   *)
(* §9 client-CLI guardrail; complements the existing authenticator.ml test   *)
(* ------------------------------------------------------------------------ *)

let test_set_empty_keys_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: empty named_keys list rejected"
    ~tags:(tags ["cli"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  Log.info "set_multiple_keys_for %s with [] must fail client-side" src ;
  let* err =
    Client.spawn_set_multiple_keys_for
      ~fee:Tez.one
      client
      ~source:src
      ~named_keys:[]
    |> Process.check_and_read_stderr ~expect_failure:true
  in
  Check.(
    (err =~ rex "empty list of keys")
      ~error_msg:"Expected empty-list rejection, got %L") ;
  unit

(* ------------------------------------------------------------------------ *)
(* Registration                                                              *)
(* ------------------------------------------------------------------------ *)

let register ~protocols =
  let protocols = List.filter (fun p -> p = Protocol.Alpha) protocols in
  if protocols = [] then ()
  else (
    test_reveal_and_single_key_transfer protocols ;
    test_multi_key_set_spend_each protocols ;
    test_transfer_unknown_key_name_rejected protocols ;
    test_counter_replay_rejected protocols ;
    test_counter_gap_rejected protocols ;
    test_self_transfer_with_named_key protocols ;
    test_set_empty_keys_rejected protocols)
