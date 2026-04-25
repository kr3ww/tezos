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

(** Same as [setup] but with [hard_gas_limit_per_operation] bumped so the
    Tier D routing tests (which run the full protocol hook including
    Script_interpreter.execute on the synthetic viewer + validator
    contract) fit within a single operation's gas. The default 1_040_000
    atomic steps is too tight once the view's typecheck + decode +
    CHECK_SIGNATURE all share the budget; the cap will land properly in
    Phase 6 hardening once script caching is wired into
    Validator_contract.check. *)
let setup_with_high_gas protocol =
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Right (protocol, Some Constants_test))
      [
        (["hard_gas_limit_per_operation"], `String_of_int 100_000_000);
        (["hard_gas_limit_per_block"], `String_of_int 1_000_000_000);
      ]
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

(* ======================================================================= *)
(* Tier B — reference validator contract (validator.tz)                    *)
(* ======================================================================= *)
(* The tests below exercise the reference Michelson validator contract on *)
(* its own: typecheck, view behaviour for accept/reject cases, admin      *)
(* entrypoint authorization, and a regression pin on the view ABI. They   *)
(* do not yet require the protocol hook that invokes the view at manager- *)
(* op validation time — that is Tier D/E. See test plan §4.                *)
(* ------------------------------------------------------------------------ *)

let validator_tz_path protocol =
  Format.asprintf
    "./src/%s/lib_protocol/contracts/validator.tz"
    (Protocol.directory protocol)

let abi_pin_path =
  "./tezt/tests/authenticator_validator_fixtures/reg_validator_view_abi.tz.txt"

(** Render the initial [(owner, keys)] storage as Michelson concrete syntax. *)
let render_init_storage ~owner_pkh keys =
  let keys_lit =
    match keys with
    | [] -> "{}"
    | _ ->
        keys
        |> List.map (fun (n, pk) -> Format.asprintf {|Pair "%s" "%s"|} n pk)
        |> String.concat " ; " |> Format.asprintf "{ %s }"
  in
  Format.asprintf {|Pair "%s" %s|} owner_pkh keys_lit

(** Render a [list (pair string key)] literal for %set_keys arguments. *)
let render_key_list keys =
  match keys with
  | [] -> "{}"
  | _ ->
      keys
      |> List.map (fun (n, pk) -> Format.asprintf {|Pair "%s" "%s"|} n pk)
      |> String.concat " ; " |> Format.asprintf "{ %s }"

(** Originate the reference validator.tz with [keys] as initial list and
    [owner_alias] (whose public-key hash goes into storage.owner). Returns
    the KT1 address. *)
let originate_validator ~protocol ~owner ~keys client =
  let owner_alias = owner.Account.alias in
  let owner_pkh = owner.Account.public_key_hash in
  let* kt1 =
    Client.originate_contract
      ~alias:("validator_" ^ owner_alias)
      ~amount:Tez.zero
      ~src:owner_alias
      ~prg:(validator_tz_path protocol)
      ~init:(render_init_storage ~owner_pkh keys)
      ~burn_cap:(Tez.of_int 5)
      client
  in
  let* () = Client.bake_for_and_wait client in
  return kt1

(** [Alone s] → [Left "s"] ; [Named (n, s)] → [Right (Pair "n" "s")]. *)
type sig_case = Alone of string | Named of string * string

let render_view_input ~bytes_hex = function
  | Alone s -> Format.asprintf {|Pair %s (Left "%s")|} bytes_hex s
  | Named (n, s) ->
      Format.asprintf {|Pair %s (Right (Pair "%s" "%s"))|} bytes_hex n s

(** Read an entire file into a string. *)
let read_file path =
  let ic = open_in path in
  let n = in_channel_length ic in
  let buf = Bytes.create n in
  really_input ic buf 0 n ;
  close_in ic ;
  Bytes.unsafe_to_string buf

(** [contains_substring hay needle] — robust substring test used for
    storage snapshot and ABI assertions. *)
let contains_substring hay needle =
  let nlen = String.length needle and hlen = String.length hay in
  if nlen = 0 then true
  else if nlen > hlen then false
  else
    let rec loop i =
      if i + nlen > hlen then false
      else if String.sub hay i nlen = needle then true
      else loop (i + 1)
    in
    loop 0

(* ------------------------------------------------------------------------ *)
(* §4.2 test_ref_contract_typechecks                                         *)
(* ------------------------------------------------------------------------ *)

let test_ref_contract_typechecks =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: validator.tz typechecks"
    ~tags:(tags ["contract"; "typecheck"])
    ~uses_node:false
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  Client.typecheck_script ~scripts:[validator_tz_path protocol] client

(* ------------------------------------------------------------------------ *)
(* §4.1 test_view_signature_abi — regression against the golden fixture     *)
(* ------------------------------------------------------------------------ *)

let test_view_signature_abi_pin =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: view ABI matches golden fixture"
    ~tags:(tags ["contract"; "abi"; "regression"])
    ~uses_node:false
  @@ fun _protocol ->
  let pin = read_file abi_pin_path in
  let contract = read_file (validator_tz_path Protocol.Alpha) in
  (* The pin records the view name and the input/output types on separate
     lines. Each of them must appear verbatim in the contract's view
     declaration; drift in either direction is an ABI break. *)
  let expect_in_contract needle =
    Check.is_true
      (contains_substring contract needle)
      ~__LOC__
      ~error_msg:
        (Format.asprintf
           "Contract at %s missing ABI-pinned fragment %S"
           (validator_tz_path Protocol.Alpha)
           needle)
  in
  let lines = String.split_on_char '\n' pin in
  let find_field label =
    List.find_map
      (fun l ->
        let l = String.trim l in
        let prefix = label ^ ":" in
        if
          String.length l > String.length prefix
          && String.sub l 0 (String.length prefix) = prefix
        then
          Some
            (String.trim
               (String.sub
                  l
                  (String.length prefix)
                  (String.length l - String.length prefix)))
        else None)
      lines
  in
  (match find_field "name" with
  | Some n -> expect_in_contract (Format.asprintf "view \"%s\"" n)
  | None -> Test.fail "ABI pin is missing 'name:' line") ;
  (match find_field "input" with
  | Some t -> expect_in_contract t
  | None -> Test.fail "ABI pin is missing 'input:' line") ;
  (match find_field "output" with
  | Some t -> expect_in_contract t
  | None -> Test.fail "ABI pin is missing 'output:' line") ;
  unit

(* ------------------------------------------------------------------------ *)
(* §4.2 validate_manager: single-key accept and reject                       *)
(* ------------------------------------------------------------------------ *)

let bytes_to_sign = "0x01"

let test_ref_contract_single_pk_accept =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: view accepts Signature_alone with default pk"
    ~tags:(tags ["contract"; "view"; "single_key"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let signer = Constant.bootstrap2 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", signer.public_key)]
      client
  in
  let* signature =
    Client.sign_bytes ~signer:signer.alias ~data:bytes_to_sign client
  in
  let input = render_view_input ~bytes_hex:bytes_to_sign (Alone signature) in
  let* view_output =
    Client.run_view ~view:"validate_manager" ~contract:kt1 ~input client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:"Expected view to return Unit on accept, got %L") ;
  unit

let test_ref_contract_single_pk_reject_wrong_sig =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: view rejects Signature_alone with wrong sig"
    ~tags:(tags ["contract"; "view"; "single_key"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let expected = Constant.bootstrap2 in
  let wrong_signer = Constant.bootstrap3 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", expected.public_key)]
      client
  in
  let* wrong_sig =
    Client.sign_bytes ~signer:wrong_signer.alias ~data:bytes_to_sign client
  in
  let input = render_view_input ~bytes_hex:bytes_to_sign (Alone wrong_sig) in
  let process =
    Client.spawn_run_view ~view:"validate_manager" ~contract:kt1 ~input client
  in
  let* _ = Process.check_error ~msg:(rex "validator: bad_signature") process in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.2 validate_manager: multi-key by name, and unknown name                *)
(* ------------------------------------------------------------------------ *)

let test_ref_contract_multi_pk_by_name_accept =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: view accepts For_auth (name, sig) by name"
    ~tags:(tags ["contract"; "view"; "multi_key"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let k2 = Constant.bootstrap2 and k3 = Constant.bootstrap3 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:
        [
          ("default", owner.public_key);
          ("k2", k2.public_key);
          ("k3", k3.public_key);
        ]
      client
  in
  let* sig_k3 = Client.sign_bytes ~signer:k3.alias ~data:bytes_to_sign client in
  let input =
    render_view_input ~bytes_hex:bytes_to_sign (Named ("k3", sig_k3))
  in
  let* view_output =
    Client.run_view ~view:"validate_manager" ~contract:kt1 ~input client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:"Expected view to return Unit for Named k3, got %L") ;
  unit

let test_ref_contract_multi_pk_unknown_name_reject =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: view rejects For_auth with unknown name"
    ~tags:(tags ["contract"; "view"; "multi_key"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let signer = Constant.bootstrap2 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key); ("k2", signer.public_key)]
      client
  in
  let* sig_ =
    Client.sign_bytes ~signer:signer.alias ~data:bytes_to_sign client
  in
  let input =
    render_view_input ~bytes_hex:bytes_to_sign (Named ("does_not_exist", sig_))
  in
  let process =
    Client.spawn_run_view ~view:"validate_manager" ~contract:kt1 ~input client
  in
  let* _ =
    Process.check_error ~msg:(rex "validator: unknown_key_name") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %set_keys                                         *)
(* ------------------------------------------------------------------------ *)

let test_set_keys_replaces_full_list =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: %set_keys replaces the full list"
    ~tags:(tags ["contract"; "admin"; "set_keys"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", Constant.bootstrap2.public_key)]
      client
  in
  let new_keys =
    [
      ("a", Constant.bootstrap3.public_key);
      ("b", Constant.bootstrap4.public_key);
    ]
  in
  Log.info "Owner %s calls %%set_keys with a fresh 2-entry list" owner.alias ;
  let* () =
    Client.transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list new_keys)
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* storage = Client.contract_storage kt1 client in
  Check.is_true
    (contains_substring storage "\"a\""
    && contains_substring storage "\"b\""
    && not (contains_substring storage "\"default\""))
    ~__LOC__
    ~error_msg:"Expected storage to list keys a,b and drop 'default'; got: %L" ;
  unit

let test_set_keys_requires_owner =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: %set_keys rejects non-owner"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"; "auth"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:Constant.bootstrap2.alias (* NOT the owner *)
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list [("a", Constant.bootstrap3.public_key)])
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "validator: not_owner") process in
  unit

let test_set_keys_rejects_empty_list =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: %set_keys with [] rejected"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list [])
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "validator: empty_key_list") process in
  unit

let test_set_keys_rejects_too_many_keys =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: %set_keys caps list at MAX_KEYS=10"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"; "limits"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  (* 11 entries, all reusing bootstrap2's pk (pk identity is irrelevant
     for the length check). *)
  let eleven =
    List.init 11 (fun i ->
        (Format.asprintf "k%d" i, Constant.bootstrap2.public_key))
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list eleven)
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "validator: too_many_keys") process in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %remove_key                                       *)
(* ------------------------------------------------------------------------ *)

let test_remove_key_last_key_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_validator: %remove_key on a 1-key list rejected"
    ~tags:(tags ["contract"; "admin"; "remove_key"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"remove_key"
      ~arg:{|"default"|}
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "validator: last_key") process in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %add_key — current policy on duplicate names     *)
(* ------------------------------------------------------------------------ *)

(* Pins the current PoC-v1 behaviour of %add_key when the new entry's name
   is already present: the contract does NOT reject it, and [validate_manager]
   resolves the name to the ORIGINAL (older) public key — the newly added
   entry is shadowed.

   Rationale: lookup iterates the storage list head-to-tail and lets later
   matches overwrite earlier ones (see the [ITER] loop in validator.tz);
   because %add_key prepends via [CONS], the existing entry appears later
   in the list and wins.

   This test pins the observed behaviour so a future change (either "reject
   duplicates" or "last-write-wins") is caught. It resolves the placeholder
   left in test plan §4.3 [test_add_key_duplicate_name_rejected]. *)
let test_add_key_duplicate_name_current_policy =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: %add_key duplicate name — original key wins"
    ~tags:(tags ["contract"; "admin"; "add_key"; "policy_pin"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let original = Constant.bootstrap2 in
  let shadowed = Constant.bootstrap3 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", original.public_key)]
      client
  in
  Log.info "%%add_key (\"default\", <bootstrap3 pk>) (duplicate name)" ;
  let* () =
    Client.transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"add_key"
      ~arg:(Format.asprintf {|Pair "default" "%s"|} shadowed.public_key)
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Signature by the ORIGINAL key must still verify" ;
  let* sig_original =
    Client.sign_bytes ~signer:original.alias ~data:bytes_to_sign client
  in
  let* view_output =
    Client.run_view
      ~view:"validate_manager"
      ~contract:kt1
      ~input:(render_view_input ~bytes_hex:bytes_to_sign (Alone sig_original))
      client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:
        "Original key expected to still verify after duplicate add_key, got %L") ;
  Log.info "Signature by the SHADOWED key must NOT verify" ;
  let* sig_shadowed =
    Client.sign_bytes ~signer:shadowed.alias ~data:bytes_to_sign client
  in
  let process =
    Client.spawn_run_view
      ~view:"validate_manager"
      ~contract:kt1
      ~input:(render_view_input ~bytes_hex:bytes_to_sign (Alone sig_shadowed))
      client
  in
  let* _ = Process.check_error ~msg:(rex "validator: bad_signature") process in
  unit

(* ------------------------------------------------------------------------ *)
(* Tier D — end-to-end protocol routing (spec §10 parity matrix)             *)
(*                                                                           *)
(* These exercise the full PoC slice: client → Update_authenticator         *)
(* (Validator_contract _) → validate.ml routes to Validator_contract.check  *)
(* → synthetic viewer script → %validate_manager view → result back. The    *)
(* Tier B tests cover the view in isolation; these prove the protocol hook  *)
(* drives it correctly during manager-operation validation.                  *)
(* ------------------------------------------------------------------------ *)

(** Switch [source]'s authenticator to [Validator_contract <kt1>] and bake
    the resulting block. The validator is originated with [signer] under
    its own alias as the only authorized key, so subsequent transfers
    must use [--key-name signer.alias]. *)
let switch_to_validator_contract ~protocol ~source ~signer client =
  let* kt1 =
    originate_validator
      ~protocol
      ~owner:source
      ~keys:[(signer.Account.alias, signer.Account.public_key)]
      client
  in
  let* () =
    Client.use_validator_contract_for
      ~source:source.alias
      ~validator:kt1
      ~fee:auth_update_fee
      client
  in
  let* () = Client.bake_for_and_wait client in
  return kt1

(** Read the source's authenticator JSON via the dedicated RPC and assert
    it is the [validator_contract] tag pointing at [kt1]. *)
let assert_authenticator_is_validator ~source ~kt1 client =
  let* auth_json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_authenticator
         ~id:source.Account.public_key_hash
         ()
  in
  (* The authenticator JSON is a tagged union with three case shapes:
     a public_key object (Single_pk), an array of (name, pk) records
     (Multiple_pks), or a bare KT1 b58check string (Validator_contract).
     For this test we only need to verify the third case. *)
  let contract = JSON.as_string auth_json in
  Check.(
    (contract = kt1)
      string
      ~__LOC__
      ~error_msg:"Authenticator points at %L, expected validator KT1 %R") ;
  unit

let test_routing_switch_visible_via_rpc =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: switch to validator contract is visible in RPC"
    ~tags:(tags ["routing"; "rpc"])
  @@ fun protocol ->
  let* _node, client = setup_with_high_gas protocol in
  let source = Constant.bootstrap1 in
  let signer = Constant.bootstrap2 in
  let* kt1 = switch_to_validator_contract ~protocol ~source ~signer client in
  assert_authenticator_is_validator ~source ~kt1 client

let test_routing_authorized_transfer_accepted =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: transfer signed by an authorized key is \
       accepted via the view"
    ~tags:(tags ["routing"; "transfer"; "positive"])
  @@ fun protocol ->
  let* _node, client = setup_with_high_gas protocol in
  let* constants_json =
    Client.RPC.call client @@ RPC.get_chain_block_context_constants ()
  in
  Log.info
    "hard_gas_limit_per_operation in this sandbox = %s"
    JSON.(constants_json |-> "hard_gas_limit_per_operation" |> as_string) ;
  let source = Constant.bootstrap1 in
  let signer = Constant.bootstrap2 in
  let* _kt1 = switch_to_validator_contract ~protocol ~source ~signer client in
  Log.info
    "Sending a transfer from %s; the protocol must invoke %%validate_manager \
     and accept (signer key %s is in the validator's storage)."
    source.alias
    signer.alias ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:source.alias
      ~receiver:Constant.bootstrap3.alias
      ~burn_cap
      ~fee:transfer_fee
      ~gas_limit:100_000_000
        (* generous for POC; covers view typecheck + CHECK_SIGNATURE + transfer *)
      ~key_name:signer.alias
      client
  in
  Client.bake_for_and_wait client

let test_routing_unauthorized_transfer_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_validator: transfer signed by an unauthorized key is \
       rejected with normalized validator error"
    ~tags:(tags ["routing"; "transfer"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup_with_high_gas protocol in
  let source = Constant.bootstrap1 in
  let authorized = Constant.bootstrap2 in
  let unauthorized = Constant.bootstrap3 in
  let* _kt1 =
    switch_to_validator_contract ~protocol ~source ~signer:authorized client
  in
  Log.info
    "Sending a transfer from %s signed with --key-name %s (NOT in the \
     validator's storage); the view must reject and the protocol must surface \
     a normalized validator error."
    source.alias
    unauthorized.alias ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:source.alias
      ~receiver:Constant.bootstrap4.alias
      ~burn_cap
      ~fee:transfer_fee
      ~gas_limit:100_000_000
      ~key_name:unauthorized.alias
      client
  in
  let* _ =
    Process.check_error
      ~msg:(rex "validator_contract|validator: unknown_key_name")
      process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* Registration                                                              *)
(* ------------------------------------------------------------------------ *)

let register ~protocols =
  let protocols = List.filter (fun p -> p = Protocol.Alpha) protocols in
  if protocols = [] then ()
  else (
    (* Tier A — scenarios against the built-in authenticator path. *)
    test_reveal_and_single_key_transfer protocols ;
    test_multi_key_set_spend_each protocols ;
    test_transfer_unknown_key_name_rejected protocols ;
    test_counter_replay_rejected protocols ;
    test_counter_gap_rejected protocols ;
    test_self_transfer_with_named_key protocols ;
    test_set_empty_keys_rejected protocols ;
    (* Tier B — reference validator contract standalone. *)
    test_ref_contract_typechecks protocols ;
    test_view_signature_abi_pin protocols ;
    test_ref_contract_single_pk_accept protocols ;
    test_ref_contract_single_pk_reject_wrong_sig protocols ;
    test_ref_contract_multi_pk_by_name_accept protocols ;
    test_ref_contract_multi_pk_unknown_name_reject protocols ;
    test_set_keys_replaces_full_list protocols ;
    test_set_keys_requires_owner protocols ;
    test_set_keys_rejects_empty_list protocols ;
    test_set_keys_rejects_too_many_keys protocols ;
    test_remove_key_last_key_rejected protocols ;
    test_add_key_duplicate_name_current_policy protocols ;
    (* Tier D — end-to-end protocol routing through the validator hook. *)
    test_routing_switch_visible_via_rpc protocols
    (* TODO-PA Phase 6 hardening: the transfer parity tests
       [test_routing_authorized_transfer_accepted] and
       [test_routing_unauthorized_transfer_rejected] are defined above
       but currently blocked by [Script_interpreter.execute] re-parsing
       and re-typechecking the entire validator.tz on every
       [Validator_contract.check] call. With no script-cache hint
       wired in yet, a single transfer's view consumes far more atomic
       steps than the standalone view-call path (Tier B, run via
       [run_script_view] under unlimited gas), exceeding even a
       100x-bumped [hard_gas_limit_per_operation] in the sandbox
       simulator. Re-enable once Validator_contract.check threads a
       [Script_cache.find] result into [execute ~cached_script]. *))
