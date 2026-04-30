(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Authenticator-contract PoC (Tier A, Alpha-only)
   Invocation:   dune exec tezt/tests/main.exe -- --file authenticator_contract.ml
   Subject:      Scenario coverage that runs against the current built-in
                 authenticator and will be retargeted once the authenticator
                 contract PoC lands. See
                 session-notes/authenticator-contract-test-plan.md §2,
                 §6, §9, §11.
*)

let team = Tag.layer1

let tags extra =
  [team; "client"; "authenticator"; "authenticator_contract"] @ extra

(* ------------------------------------------------------------------------ *)
(* Scenario harness                                                          *)
(* ------------------------------------------------------------------------ *)

(** Activate Alpha and return a client with a node attached. *)
let setup protocol =
  let parameter_file =
    Protocol.parameter_file ~constants:Constants_test protocol
  in
  Client.init_with_protocol ~parameter_file `Client ~protocol ()

let burn_cap = Tez.parse_floating "0.1"

(* Test fee large enough to clear the baker's prefilter for the
   inflated [gas_limit] this PoC produces. The
   [Plugin.Mempool.pre_filter_manager] floor is
   [minimal_fees + gas_limit * minimal_nanotez_per_gas_unit + size *
    minimal_nanotez_per_byte] (defaults: 100 mutez, 100 nanotez/gas,
   1_000 nanotez/byte = 1 mutez/byte). The PoC's per-algo
   authenticator-view cap pre-charges up to {!Multi_key_cap}
   (= BLS / For_auth, 14_000 atomic-step gas) on the first op of each
   batch at validate, so manager-op [gas_limit] sits around
   ~14_100 + apply work for one-op batches. With Mldsa44 (tz5)
   signatures (2_420 bytes on the wire) plus the transfer payload
   the size component alone reaches ~2_500 mutez; combined with the
   ~1_410 mutez gas component the floor sits around 4_000 mutez for
   tz5-signed ops and around 1_700 mutez for Ed25519/Secp256k1.
   5_000 mutez clears all algos with margin and matches the value
   the client surfaces in its "fee that baker expect by default"
   safety check (see [src/proto_alpha/lib_client/injection.ml]).
   Below this floor the client's --force-low-fee lets the op into
   the mempool, but the baker's prefilter then silently drops it
   from block construction — the chain state is unchanged and any
   downstream counter or storage assertion looks like a race. *)
let transfer_fee = Tez.parse_floating "0.005"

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
    ~title:"authenticator_contract: reveal fresh tz1 and single-key transfer"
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

let test_counter_replay_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: same-counter replay rejected"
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
  let* _ = Process.check_error ~msg:(rex "[Cc]ounter") process in
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: counter-gap rejection — skipped counter rejected                *)
(* §2 Edge cases                                                              *)
(* ------------------------------------------------------------------------ *)

let test_counter_gap_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: skipped counter (gap) rejected"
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
  let* _ = Process.check_error ~msg:(rex "[Cc]ounter") process in
  unit

(* ======================================================================= *)
(* Tier B — reference authenticator contract (authenticator.tz)                    *)
(* ======================================================================= *)
(* The tests below exercise the reference Michelson authenticator contract on *)
(* its own: typecheck, view behaviour for accept/reject cases, admin      *)
(* entrypoint authorization, and a regression pin on the view ABI. They   *)
(* do not yet require the protocol hook that invokes the view at manager- *)
(* op validation time — that is Tier D/E. See test plan §4.                *)
(* ------------------------------------------------------------------------ *)

let validator_tz_path protocol =
  Format.asprintf
    "./src/%s/lib_protocol/contracts/authenticator.tz"
    (Protocol.directory protocol)

let abi_pin_path =
  "./tezt/tests/authenticator_contract_fixtures/reg_authenticator_view_abi.tz.txt"

let error_ids_pin_path =
  "./tezt/tests/authenticator_contract_fixtures/reg_protocol_error_ids.json"

let migration_output_pin_path =
  "./tezt/tests/authenticator_contract_fixtures/reg_migration_output.json"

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

(** Originate the reference authenticator.tz with [keys] as initial list and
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
    ~title:"authenticator_contract: authenticator.tz typechecks"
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
    ~title:"authenticator_contract: view ABI matches golden fixture"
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
(* §4.2 authenticate_manager: single-key accept and reject                       *)
(* ------------------------------------------------------------------------ *)

let bytes_to_sign = "0x01"

let test_ref_contract_single_pk_accept =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view accepts Signature_alone with default pk"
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
    Client.run_view ~view:"authenticate_manager" ~contract:kt1 ~input client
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
    ~title:"authenticator_contract: view rejects Signature_alone with wrong sig"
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
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_signature") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.2 authenticate_manager: multi-key by name, and unknown name                *)
(* ------------------------------------------------------------------------ *)

let test_ref_contract_multi_pk_by_name_accept =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: view accepts For_auth (name, sig) by name"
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
    Client.run_view ~view:"authenticate_manager" ~contract:kt1 ~input client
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
    ~title:"authenticator_contract: view rejects For_auth with unknown name"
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
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: unknown_key_name") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %set_keys                                         *)
(* ------------------------------------------------------------------------ *)

let test_set_keys_replaces_full_list =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys replaces the full list"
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
    ~title:"authenticator_contract: %set_keys rejects non-owner"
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
  let* _ = Process.check_error ~msg:(rex "authenticator: not_owner") process in
  unit

let test_set_keys_rejects_empty_list =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys with [] rejected"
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
  let* _ =
    Process.check_error ~msg:(rex "authenticator: empty_key_list") process
  in
  unit

let test_set_keys_rejects_too_many_keys =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys caps list at MAX_KEYS=10"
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
  let* _ =
    Process.check_error ~msg:(rex "authenticator: too_many_keys") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %remove_key                                       *)
(* ------------------------------------------------------------------------ *)

let test_remove_key_last_key_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %remove_key on a 1-key list rejected"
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
  let* _ = Process.check_error ~msg:(rex "authenticator: last_key") process in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %add_key — current policy on duplicate names     *)
(* ------------------------------------------------------------------------ *)

(* Pins the current PoC-v1 behaviour of %add_key when the new entry's name
   is already present: the contract does NOT reject it, and [authenticate_manager]
   resolves the name to the ORIGINAL (older) public key — the newly added
   entry is shadowed.

   Rationale: lookup iterates the storage list head-to-tail and lets later
   matches overwrite earlier ones (see the [ITER] loop in authenticator.tz);
   because %add_key prepends via [CONS], the existing entry appears later
   in the list and wins.

   This test pins the observed behaviour so a future change (either "reject
   duplicates" or "last-write-wins") is caught. It resolves the placeholder
   left in test plan §4.3 [test_add_key_duplicate_name_rejected]. *)
let test_add_key_duplicate_name_current_policy =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %add_key duplicate name — original key wins"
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
      ~view:"authenticate_manager"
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
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input:(render_view_input ~bytes_hex:bytes_to_sign (Alone sig_shadowed))
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_signature") process
  in
  unit

(* ======================================================================= *)
(* Tier C — new client key-management commands, end-to-end                  *)
(* ======================================================================= *)
(* These tests drive the auto-originated authenticator KT1 through the new      *)
(* [set keys for] / [add key] / [remove key] client commands and verify    *)
(* that subsequent manager operations are accepted/rejected by the         *)
(* updated key list via the authenticator's view. They exercise the full       *)
(* loop: client → authenticator admin entrypoint → view-based hook in Validate.*)
(* ------------------------------------------------------------------------ *)

(** Fetch the authenticator KT1 mapped to [pkh], or [None] if unmapped. *)
let get_validator_kt1 ~pkh client =
  let* json =
    Client.rpc
      Client.GET
      [
        "chains";
        "main";
        "blocks";
        "head";
        "context";
        "contracts";
        pkh;
        "authenticator_contract";
      ]
      client
  in
  if JSON.is_null json then return None else return (Some (JSON.as_string json))

(** Decode the authenticator's storage into the list of [(name, pk)] pairs it
    currently holds. *)
let get_validator_keys ~kt1 client =
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_storage ~id:kt1 ()
  in
  let key_pairs = JSON.(json |-> "args" |=> 1 |> as_list) in
  return
    (List.map
       (fun pair ->
         let args = JSON.(pair |-> "args" |> as_list) in
         match args with
         | [name; pk] ->
             ( JSON.(name |-> "string" |> as_string),
               JSON.(pk |-> "string" |> as_string) )
         | _ -> Test.fail "Unexpected key entry shape: %s" (JSON.encode pair))
       key_pairs)

(* The authenticator's admin entrypoints grow the contract's Michelson
   storage when keys are added; allow the client to burn enough storage
   in tests by default. *)
let admin_burn_cap = Tez.parse_floating "0.5"

(** Spawn [octez-client add key <named>:<pkh> for <src>]. The [--wait none]
    leg short-circuits the client's default confirmation wait; the test bakes
    afterwards via [Client.bake_for_and_wait]. *)
let spawn_add_key ?fee ?key_name ?(burn_cap = admin_burn_cap) ~name ~pkh ~src
    client =
  Client.spawn_command
    client
    ([
       "--wait";
       "none";
       "add";
       "key";
       Format.sprintf "%s:%s" name pkh;
       "for";
       src;
     ]
    @ ["--burn-cap"; Tez.to_string burn_cap]
    @ Cli_arg.optional_arg "fee" Tez.to_string fee
    @ Cli_arg.optional_arg "key-name" Fun.id key_name)

let add_key ?fee ?key_name ?burn_cap ~name ~pkh ~src client =
  spawn_add_key ?fee ?key_name ?burn_cap ~name ~pkh ~src client |> Process.check

(** Spawn [octez-client remove key <name> from <src>]. *)
let spawn_remove_key ?fee ?key_name ?(burn_cap = admin_burn_cap) ~name ~src
    client =
  Client.spawn_command
    client
    (["--wait"; "none"; "remove"; "key"; name; "from"; src]
    @ ["--burn-cap"; Tez.to_string burn_cap]
    @ Cli_arg.optional_arg "fee" Tez.to_string fee
    @ Cli_arg.optional_arg "key-name" Fun.id key_name)

let remove_key ?fee ?key_name ?burn_cap ~name ~src client =
  spawn_remove_key ?fee ?key_name ?burn_cap ~name ~src client |> Process.check

(** Spawn [octez-client set keys for <src> to <name1>:<pkh1> ...]. *)
let spawn_set_keys ?fee ?key_name ?(burn_cap = admin_burn_cap) ~src ~keys client
    =
  let rendered =
    List.map (fun (name, pkh) -> Format.sprintf "%s:%s" name pkh) keys
  in
  Client.spawn_command
    client
    (["--wait"; "none"; "set"; "keys"; "for"; src; "to"]
    @ rendered
    @ ["--burn-cap"; Tez.to_string burn_cap]
    @ Cli_arg.optional_arg "fee" Tez.to_string fee
    @ Cli_arg.optional_arg "key-name" Fun.id key_name)

let set_keys ?fee ?key_name ?burn_cap ~src ~keys client =
  spawn_set_keys ?fee ?key_name ?burn_cap ~src ~keys client |> Process.check

(** Tier C-1. The full loop: a bootstrap account (whose authenticator was
    pre-originated by the activation-time migration) appends an extra
    key, then a transfer signed by that new key under its on-chain name
    is accepted by the view-based hook. *)
let test_add_key_then_transfer_with_new_key =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: add_key, then transfer authorised by new key"
    ~tags:(tags ["add_key"; "end_to_end"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let extra =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"alt"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  Log.info "Authenticator contract should be pre-originated for bootstrap1" ;
  let* kt1_opt = get_validator_kt1 ~pkh:src_pkh client in
  let kt1 =
    match kt1_opt with
    | Some kt1 -> kt1
    | None ->
        Test.fail
          "Expected bootstrap1 to have an authenticator after activation"
  in
  Log.info "Append %s as on-chain name 'alt' to the authenticator" extra.alias ;
  let* () = add_key ~name:"alt" ~pkh:extra.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  let* keys_after_add = get_validator_keys ~kt1 client in
  Check.(
    (List.length keys_after_add = 2)
      int
      ~__LOC__
      ~error_msg:"Expected 2 keys after add_key, got %L") ;
  Check.is_true
    (List.exists (fun (n, _) -> n = "alt") keys_after_add)
    ~__LOC__
    ~error_msg:"Expected 'alt' key in storage after add_key" ;
  Log.info "Transfer signed with the new key (--key-name alt)" ;
  let* counter_before = get_counter ~id:src_pkh client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"alt"
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:src_pkh client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance when transfer is signed with the new on-chain \
         key 'alt': %L -> %R") ;
  unit

(** Tier C-2. After [remove key], a transfer signed under that name is
    rejected by the view (the key is no longer in the authenticator's list).
    Confirms the removal is end-to-end visible to the protocol hook. *)
let test_remove_key_then_signature_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: remove_key, then transfer signed by removed key \
       is rejected"
    ~tags:(tags ["remove_key"; "end_to_end"; "negative"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  (* Wallet alias must match the on-chain key name: [--key-name X] uses
     X both to look up the signing key in the wallet and to tag the
     signature for the authenticator's view to dispatch on. *)
  let extra =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"aux"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  Log.info "Add a second key 'aux' so that remove_key is allowed (>1 keys)" ;
  let* () = add_key ~name:"aux" ~pkh:extra.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Remove the 'aux' key via the client command" ;
  let* () = remove_key ~name:"aux" ~src client in
  let* () = Client.bake_for_and_wait client in
  let* kt1_opt = get_validator_kt1 ~pkh:src_pkh client in
  let kt1 = Option.get kt1_opt in
  let* keys_after_remove = get_validator_keys ~kt1 client in
  Check.is_false
    (List.exists (fun (n, _) -> n = "aux") keys_after_remove)
    ~__LOC__
    ~error_msg:"'aux' should be gone after remove_key" ;
  Log.info "Transfer signed with the now-removed key must be rejected" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"aux"
      client
  in
  let* _ =
    Process.check_error
      ~msg:
        (rex "authenticator: unknown_key_name|Authenticator_contract_rejected")
      process
  in
  unit

(** Tier C-3. The full loop with [set keys for]: the bootstrap account
    replaces its key list entirely, including dropping the [default]
    key. A subsequent transfer signed by [default] is rejected; a
    transfer signed by one of the new keys is accepted. *)
let test_set_keys_replaces_default_then_routing =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: set keys replaces default; new keys route, \
       default rejected"
    ~tags:(tags ["set_keys"; "end_to_end"; "routing"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let new_key =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"only"
  in
  let* () =
    Client.import_secret_key client new_key.secret_key ~alias:new_key.alias
  in
  Log.info "Replace the authenticator's key list with a single non-default key" ;
  let* () = set_keys ~src ~keys:[("only", new_key.public_key_hash)] client in
  let* () = Client.bake_for_and_wait client in
  let* kt1_opt = get_validator_kt1 ~pkh:src_pkh client in
  let kt1 = Option.get kt1_opt in
  let* keys_after_set = get_validator_keys ~kt1 client in
  Check.(
    (List.length keys_after_set = 1)
      int
      ~__LOC__
      ~error_msg:"Expected exactly 1 key after set_keys, got %L") ;
  Check.is_false
    (List.exists (fun (n, _) -> n = "default") keys_after_set)
    ~__LOC__
    ~error_msg:"Expected 'default' to be removed by set_keys" ;
  Log.info "Transfer signed with the now-removed 'default' must be rejected" ;
  let process_default =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  let* _ =
    Process.check_error
      ~msg:
        (rex "authenticator: unknown_key_name|Authenticator_contract_rejected")
      process_default
  in
  Log.info "Transfer signed with the new 'only' key must succeed" ;
  let* counter_before = get_counter ~id:src_pkh client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"only"
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:src_pkh client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance after transfer signed with the post-set_keys \
         key: %L -> %R") ;
  unit

(** Tier C-4. The client validates [<name>:<key>] pairs locally before
    submitting any operation: a name containing the For_auth wire-format
    separator [.] is rejected at parse time. The error must surface as
    [authenticator.invalid_key_name] (the protocol-registered id), so
    wallets and indexers can match on it. *)
let test_add_key_rejects_name_with_dot =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: add_key with '.' in name is rejected"
    ~tags:(tags ["add_key"; "negative"; "key_name_format"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let extra =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"someone"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  let process =
    spawn_add_key
      ~name:"bad.name"
      ~pkh:extra.public_key_hash
      ~src:Constant.bootstrap1.alias
      client
  in
  let* _ =
    Process.check_error
      ~msg:(rex "[Ii]nvalid_key_name|outside the allowed set")
      process
  in
  unit

(** Tier C-5. Length cap: a name of 32+ bytes is rejected. *)
let test_add_key_rejects_overlong_name =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: add_key with over-long name is rejected"
    ~tags:(tags ["add_key"; "negative"; "key_name_format"; "limits"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let extra =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"longname"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  (* 32 bytes — exceeds [max_key_name_bytes = 31]. *)
  let too_long = String.make 32 'a' in
  let process =
    spawn_add_key
      ~name:too_long
      ~pkh:extra.public_key_hash
      ~src:Constant.bootstrap1.alias
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "[Ii]nvalid_key_name|longer than") process
  in
  unit

(** Tier C-6. [remove key] also bounces invalid names locally without
    submitting a no-op transaction. *)
let test_remove_key_rejects_invalid_name =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: remove_key with invalid name is rejected"
    ~tags:(tags ["remove_key"; "negative"; "key_name_format"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let process =
    spawn_remove_key ~name:"bad:name" ~src:Constant.bootstrap1.alias client
  in
  let* _ =
    Process.check_error
      ~msg:(rex "[Ii]nvalid_key_name|outside the allowed set")
      process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* On-chain validator: same allowlist enforced inside authenticator.tz so   *)
(* a hand-crafted Transaction that bypasses the client also gets rejected.  *)
(* ------------------------------------------------------------------------ *)

(** Bypassing the client's [parse_named_key] check, send the contract a
    [%add_key] payload directly with a name in the input. The on-chain
    validator must FAILWITH ["authenticator: invalid_key_name"]. *)
let test_onchain_add_key_rejects_invalid_name name_input title_suffix =
  Protocol.register_test
    ~__FILE__
    ~title:("authenticator_contract: on-chain %add_key rejects " ^ title_suffix)
    ~tags:(tags ["contract"; "admin"; "add_key"; "negative"; "key_name_format"])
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
  let arg =
    Format.asprintf {|Pair "%s" "%s"|} name_input Constant.bootstrap2.public_key
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"add_key"
      ~arg
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: invalid_key_name") process
  in
  unit

let test_onchain_add_key_rejects_name_with_dot =
  test_onchain_add_key_rejects_invalid_name "bad.name" "name with '.'"

let test_onchain_add_key_rejects_overlong_name =
  test_onchain_add_key_rejects_invalid_name
    (String.make 32 'a')
    "over-long name"

let test_onchain_add_key_rejects_empty_name =
  test_onchain_add_key_rejects_invalid_name "" "empty name"

(** Cross-check: the same set of bad names is rejected by both the
    client (OCaml [Authenticator.check_key_name_format]) and the
    contract (Michelson allowlist in [%add_key]). Drives the canonical
    "both paths agree" property called out in the design doc; if either
    side ever drifts (e.g. someone relaxes the OCaml allowlist or
    forgets to update the Michelson loop), one of the two assertions
    will start passing while the other still fails. *)
let test_both_paths_reject_same_bad_names =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: client and on-chain validators agree on bad \
       names"
    ~tags:
      (tags
         [
           "contract";
           "admin";
           "key_name_format";
           "negative";
           "regression";
           "both_paths";
         ])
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
  (* [':'] is excluded here because the client's [<name>:<key>] argument
     parser splits on the first colon before the OCaml allowlist runs;
     the CLI rejection message is "no public key hash alias" rather
     than "invalid_key_name", and the colon case is already covered by
     [test_remove_key_rejects_invalid_name]. *)
  let bad_names =
    [
      ("dot", "bad.name");
      ("space", "bad name");
      ("slash", "bad/name");
      ("non_ascii_dollar", "$abc");
      ("over_long", String.make 32 'a');
    ]
  in
  let extra =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"agree_alt"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  Lwt_list.iter_s
    (fun (label, bad_name) ->
      Log.info
        "Both-paths agreement: %s = %S must be rejected by both validators"
        label
        bad_name ;
      (* (a) Client-side path: parse_named_key bounces locally with the
         protocol's [authenticator.invalid_key_name] error id. *)
      let client_proc =
        spawn_add_key
          ~name:bad_name
          ~pkh:extra.public_key_hash
          ~src:Constant.bootstrap1.alias
          client
      in
      let* _ =
        Process.check_error
          ~msg:(rex "[Ii]nvalid_key_name|outside the allowed set")
          client_proc
      in
      (* (b) On-chain path: a hand-crafted Transaction targeting %add_key
         with the same name is rejected by the contract's Michelson
         allowlist. *)
      let arg = Format.asprintf {|Pair "%s" "%s"|} bad_name extra.public_key in
      let onchain_proc =
        Client.spawn_transfer
          ~amount:Tez.zero
          ~giver:owner.alias
          ~receiver:kt1
          ~entrypoint:"add_key"
          ~arg
          ~burn_cap:(Tez.of_int 1)
          client
      in
      let* _ =
        Process.check_error
          ~msg:(rex "authenticator: invalid_key_name")
          onchain_proc
      in
      unit)
    bad_names

(* ======================================================================= *)
(* Tier C — regression goldens                                              *)
(* ======================================================================= *)
(* These pins detect drift in protocol-level surfaces that wallets and     *)
(* indexers depend on: the stable set of protocol error ids the           *)
(* authenticator-contract subsystem can emit, and the per-account state    *)
(* the activation-time migration produces. Updating either pin must be    *)
(* an explicit MR change.                                                  *)
(* ------------------------------------------------------------------------ *)

(** Enumerate the source-level [~id:"..."] strings that the
    authenticator and authenticator-contract modules pass to
    [register_error_kind]. Static text grep — runs offline, no node
    required. The two registration shapes are:

    1. [register_error_kind ~id:"authenticator.invalid_key_name" ...] —
       full id is the literal.
    2. [register_variant ~id:"missing_script" ...] (in
       [authenticator_contract.ml]) where the helper prepends
       ["authenticator_contract."]. Full id =
       ["authenticator_contract." ^ literal].

    The suffix-only literals appear inside calls to [register_variant],
    so we identify them by proximity rather than parsing OCaml.

    A handful of error ids the authenticator subsystem emits are
    registered in cross-cutting modules ([validate_errors.ml] for the
    reveal-validation errors, [contract_manager_storage.ml] for
    [contract.previously_revealed_key]). We pin those by exact id;
    the test verifies each is registered in the named source file so
    that a removal or rename in those files breaks the diff. *)
let authenticator_id_set_from_source () =
  let read path =
    let ic = open_in path in
    let n = in_channel_length ic in
    let buf = Bytes.create n in
    really_input ic buf 0 n ;
    close_in ic ;
    Bytes.unsafe_to_string buf
  in
  (* [Re] regexp lib: capture string-literals after [~id:]. *)
  let re_id = Re.Pcre.re {|~id:"([^"]*)"|} |> Re.compile in
  let ids_in_file path ~prefix_for_helper =
    let src = read path in
    Re.all re_id src
    |> List.map (fun m -> Re.Group.get m 1)
    |> List.map (fun lit ->
           if String.contains lit '.' then lit
           else (* helper-shortened form *)
             prefix_for_helper ^ "." ^ lit)
  in
  let from_authenticator_namespace =
    ids_in_file
      "./src/proto_alpha/lib_protocol/authenticator.ml"
      ~prefix_for_helper:"authenticator"
    @ ids_in_file
        "./src/proto_alpha/lib_protocol/authenticator_contract.ml"
        ~prefix_for_helper:"authenticator_contract"
  in
  let cross_cutting_ids =
    [
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.inconsistent_authenticator_storage" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.old_reveal_with_tzx" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.tzx_reveal_with_pkh" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.inconsistent_tzx_reveal" );
      ( "./src/proto_alpha/lib_protocol/contract_manager_storage.ml",
        "contract.previously_revealed_key" );
    ]
  in
  let from_cross_cutting =
    List.filter_map
      (fun (path, id) ->
        let src = read path in
        let needle = Printf.sprintf {|~id:"%s"|} id in
        if contains_substring src needle then Some id else None)
      cross_cutting_ids
  in
  from_authenticator_namespace @ from_cross_cutting
  |> List.sort_uniq String.compare

(** Read [error_ids] from the fixture as a sorted-unique list of
    strings. *)
let read_pinned_error_ids () =
  let json = JSON.parse_file error_ids_pin_path in
  JSON.(json |-> "error_ids" |> as_list)
  |> List.map JSON.as_string
  |> List.sort_uniq String.compare

let test_protocol_error_ids_pin =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: protocol error ids match golden fixture"
    ~tags:(tags ["error_ids"; "regression"])
    ~uses_node:false
  @@ fun _protocol ->
  let actual = authenticator_id_set_from_source () in
  let pinned = read_pinned_error_ids () in
  Check.(
    (actual = pinned)
      (list string)
      ~__LOC__
      ~error_msg:
        "Authenticator-namespace error ids drifted from the golden fixture. \
         Update reg_protocol_error_ids.json in the same MR if the change is \
         intentional. actual=%L pinned=%R") ;
  unit

(** Read [accounts] from the migration fixture: a list of
    [(pkh, kt1, owner, keys)] quads. Sorted by pkh for stable diffing. *)
type migrated_account = {
  pkh : string;
  kt1 : string;
  owner : string;
  keys : (string * string) list;
}

let migrated_account_compare a b = String.compare a.pkh b.pkh

let parse_migrated_account j =
  let pkh = JSON.(j |-> "pkh" |> as_string) in
  let kt1 = JSON.(j |-> "kt1" |> as_string) in
  let owner = JSON.(j |-> "owner" |> as_string) in
  let keys =
    JSON.(j |-> "keys" |> as_list)
    |> List.map (fun k ->
           JSON.(k |-> "name" |> as_string, k |-> "public_key" |> as_string))
  in
  {pkh; kt1; owner; keys}

let read_pinned_migration () =
  let json = JSON.parse_file migration_output_pin_path in
  JSON.(json |-> "accounts" |> as_list)
  |> List.map parse_migrated_account
  |> List.sort migrated_account_compare

(** For [pkh], read the authenticator KT1 and decode its
    [(owner, keys)] storage. *)
let migrated_account_of_pkh ~pkh client =
  let* kt1_opt = get_validator_kt1 ~pkh client in
  let kt1 =
    match kt1_opt with
    | Some kt1 -> kt1
    | None ->
        Test.fail
          "Bootstrap account %s has no authenticator after activation"
          pkh
  in
  let* storage_json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_storage ~id:kt1 ()
  in
  let owner = JSON.(storage_json |-> "args" |=> 0 |-> "string" |> as_string) in
  let keys =
    JSON.(storage_json |-> "args" |=> 1 |> as_list)
    |> List.map (fun pair ->
           let args = JSON.(pair |-> "args" |> as_list) in
           match args with
           | [name; pk] ->
               ( JSON.(name |-> "string" |> as_string),
                 JSON.(pk |-> "string" |> as_string) )
           | _ -> Test.fail "Unexpected key entry shape: %s" (JSON.encode pair))
  in
  return {pkh; kt1; owner; keys}

let test_migration_output_pin =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: migration output matches golden fixture"
    ~tags:(tags ["migration"; "regression"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let bootstraps =
    [
      Constant.bootstrap1.public_key_hash;
      Constant.bootstrap2.public_key_hash;
      Constant.bootstrap3.public_key_hash;
      Constant.bootstrap4.public_key_hash;
      Constant.bootstrap5.public_key_hash;
    ]
  in
  let* actual =
    Lwt_list.map_s (fun pkh -> migrated_account_of_pkh ~pkh client) bootstraps
  in
  let actual = List.sort migrated_account_compare actual in
  let pinned = read_pinned_migration () in
  let same a b =
    String.equal a.pkh b.pkh && String.equal a.kt1 b.kt1
    && String.equal a.owner b.owner
    && List.length a.keys = List.length b.keys
    && List.for_all2
         (fun (n1, p1) (n2, p2) -> String.equal n1 n2 && String.equal p1 p2)
         a.keys
         b.keys
  in
  Check.is_true
    (List.length actual = List.length pinned && List.for_all2 same actual pinned)
    ~__LOC__
    ~error_msg:
      (Format.asprintf
         "Activation-time migration output drifted from the golden fixture.\n\
          Update %s in the same MR if the change is intentional."
         migration_output_pin_path) ;
  unit

(* ======================================================================= *)
(* Tier C — view-gas benchmark                                              *)
(* ======================================================================= *)
(* Drives the worst-case scenario for [Authenticator_contract.check_via_view]
   so the [Authenticator_contract.global_gas_cap] in proto-alpha can be
   tightened from "1k fails, 2k passes" to a measurement-backed value.
   Grows bootstrap1's authenticator to MAX_KEYS = 10 by submitting nine
   [%add_key] manager ops in sequence (each one triggers the view check
   on a list of size 1, 2, …, 9 — observed via the temporary
   [bench] log line emitted from [check_via_view]), then submits a final
   transfer signed with [--key-name k9] which forces the view's [ITER]
   to scan the full 10-entry list before finding the match. A successful
   run means every observed view consumption fits under the configured
   cap; a failure (with [Operation_quota_exceeded] from the interpreter)
   means the cap is too tight for the real worst case. Read the gas
   numbers from the [bench] notice lines in the node log when
   adjusting the cap. *)
let test_bench_view_gas =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view gas under MAX_KEYS-list, last-of-list \
       lookup"
    ~tags:(tags ["benchmark"; "gas"; "node"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let aliases = List.init 9 (fun i -> Format.sprintf "bench_k%d" (i + 1)) in
  let* () =
    Lwt_list.iter_s
      (fun alias ->
        let extra =
          Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias
        in
        let* () = Client.import_secret_key client extra.secret_key ~alias in
        Log.info
          "bench: add key %s (n_keys before view check = %d)"
          alias
          (List.length
             (List.filter (fun a -> String.compare a alias < 0) aliases)
          + 1) ;
        let* () = add_key ~name:alias ~pkh:extra.public_key_hash ~src client in
        Client.bake_for_and_wait client)
      aliases
  in
  Log.info "bench: transfer signed with last-of-list key bench_k9 (n_keys = 10)" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"bench_k9"
      client
  in
  Client.bake_for_and_wait client

(* Per-algorithm cap canary: reveal a fresh account of the given algo
   (which seeds its authenticator with a single ["default"] key
   matching the source pkh's algo) and submit a transfer signed via
   the [Signature_alone] envelope. Pins the per-algo dispatch in
   [Authenticator_contract.gas_cap_kind_for_op]: a regression that
   tightened a per-algo cap below the actual view consumption would
   surface here as [Authenticator_contract.rejected] /
   [Operation_quota_exceeded].

   BLS is excluded: the [Old_reveal] proof-of-possession requirement
   from {!Authenticator.check_bls_proof_for_manager_pk} adds a
   different concern that the existing
   [test_hook_signature_algo_canary_bls] already covers. *)
let bench_view_gas_per_algo ~algo ~tag =
  Protocol.register_test
    ~__FILE__
    ~title:
      (Format.sprintf
         "authenticator_contract: per-algo view gas (%s, single-key)"
         tag)
    ~tags:(tags ["benchmark"; "gas"; "per_algo"; tag; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let alias = "fresh_" ^ tag in
  let fresh = Account.generate_new_key ~algo ~alias in
  let* () = Client.import_secret_key client fresh.secret_key ~alias in
  Log.info
    "Fund fresh %s account (pkh=%s) with 10 tez from bootstrap1"
    tag
    fresh.public_key_hash ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Reveal the %s account" tag ;
  let*! () = Client.reveal ~src:alias client in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Transfer signed via Signature_alone (default key path); exercises the %s \
     per-algo cap"
    tag ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:alias
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  Client.bake_for_and_wait client

let test_bench_view_gas_per_algo_secp256k1 =
  bench_view_gas_per_algo
    ~algo:Tezos_crypto.Signature.Secp256k1
    ~tag:"secp256k1"

let test_bench_view_gas_per_algo_p256 =
  bench_view_gas_per_algo ~algo:Tezos_crypto.Signature.P256 ~tag:"p256"

(* Mldsa44 (post-quantum, tz5) sits in the same 12_000-gas classical
   bucket as Ed25519/Secp256k1/P256 because its bench-derived
   [CHECK_SIGNATURE] cost curve matches Ed25519's. This canary pins
   the Signature_alone tz5 path against future [Mldsa44_cap] or
   cost-model regressions. *)
let test_bench_view_gas_per_algo_mldsa44 =
  bench_view_gas_per_algo ~algo:Tezos_crypto.Signature.Mldsa44 ~tag:"mldsa44"

(* ======================================================================= *)
(* §11 adversarial canaries — pin the hook surfaces engineered rejections *)
(* ======================================================================= *)
(* These tests engineer failures that go through the protocol hook end-     *)
(* to-end and assert the canonical contract's [FAILWITH] text reaches the   *)
(* client. The hook wraps every Script_interpreter error under              *)
(* [Authenticator_contract_rejected] (see authenticator_contract.ml:50-80   *)
(* for the rationale: env-v17 'err trace is abstract, so out_of_gas /       *)
(* unexpected_failure / wrong_view_type cannot be distinguished today). The *)
(* existence of the umbrella id is separately pinned by the error-ids       *)
(* golden ([test_protocol_error_ids_pin]); these tests pin that an actual   *)
(* engineered failure reaches the user and that the canonical contract's   *)
(* two reachable rejection branches (unknown_key_name, bad_signature) both  *)
(* fire as expected.                                                        *)

(** Phase-7 canary. The wallet has an alias "ghost" but the source's
    authenticator never registered it; the view's lookup falls through
    to [FAILWITH "authenticator: unknown_key_name"]. *)
let test_hook_emits_rejected_on_unknown_key_name =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook umbrella rejected (unknown name)"
    ~tags:(tags ["hook"; "rejected_umbrella"; "negative"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let ghost =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"ghost"
  in
  let* () =
    Client.import_secret_key client ghost.secret_key ~alias:ghost.alias
  in
  Log.info
    "Wallet has alias %S; source's authenticator does NOT register it"
    ghost.alias ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:ghost.alias
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: unknown_key_name") process
  in
  unit

(** Phase-7 canary. Engineered signature mismatch: the on-chain
    authenticator registers ("wrong_sig", kA.pk), but the wallet alias
    "wrong_sig" is force-overwritten to point at kB's secret key. A
    transfer signed under [--key-name wrong_sig] therefore signs with
    kB but dispatches the view to kA.pk, failing [CHECK_SIGNATURE]
    inside the contract. *)
let test_hook_emits_rejected_on_wrong_signature =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook umbrella rejected (signature mismatch)"
    ~tags:
      (tags
         [
           "hook"; "rejected_umbrella"; "negative"; "signature"; "node"; "client";
         ])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let kA =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"k_a_ref"
  in
  let kB =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"k_b_ref"
  in
  let* () = Client.import_secret_key client kA.secret_key ~alias:kA.alias in
  let* () = Client.import_secret_key client kB.secret_key ~alias:kB.alias in
  Log.info
    "Register on-chain key 'wrong_sig' = kA.pk on bootstrap1's authenticator" ;
  let* () = add_key ~name:"wrong_sig" ~pkh:kA.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Force-overwrite wallet alias 'wrong_sig' to point at kB's secret key" ;
  let* () =
    Client.import_secret_key client ~force:true kB.secret_key ~alias:"wrong_sig"
  in
  Log.info
    "Transfer with --key-name wrong_sig signs by kB; view checks against kA.pk \
     → fails" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"wrong_sig"
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_signature") process
  in
  unit

(** Phase-7 canary. The hook's view runs Michelson [CHECK_SIGNATURE],
    which is algo-agnostic. This test pins acceptance of a Secp256k1
    signature through the hook (the rest of the suite implicitly covers
    Ed25519 via bootstrap accounts). Catches a future regression that
    accidentally hard-codes Ed25519 in the signing pipeline.

    Note: full malleability testing (canonical-form rejection of
    re-encoded signatures) belongs at the lib_crypto unit-test layer.
    The Tezos signature wire format is canonical and [octez-client sign
    bytes] does not produce non-canonical variants, so a Tezt scenario
    would have to byte-tweak the hex outside the supported API. *)
let test_hook_signature_algo_canary =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook accepts a Secp256k1 signature"
    ~tags:
      (tags ["hook"; "signature"; "algo_canary"; "secp256k1"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let secp =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Secp256k1
      ~alias:"secp_alt"
  in
  let* () = Client.import_secret_key client secp.secret_key ~alias:secp.alias in
  Log.info "Add Secp256k1 key %S to bootstrap1's authenticator" secp.alias ;
  let* () = add_key ~name:secp.alias ~pkh:secp.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer signed with the Secp256k1 key" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:secp.alias
      client
  in
  Client.bake_for_and_wait client

(** Phase-7 canary, BLS counterpart. Same shape as the Secp256k1 canary
    above. The BLS proof-of-possession requirement (see
    [Authenticator.check_bls_proof_for_manager_pk]) only fires when a
    BLS key is being revealed as the source's *manager* key; an
    authenticator sub-key added via [add_key] is consumed only by the
    canonical view's [CHECK_SIGNATURE], which does not require a proof.
    This test pins exactly that path: an Ed25519 source (bootstrap1)
    grants a BLS sub-key, then a transfer signed by the BLS sub-key
    routes through the hook end to end. *)
let test_hook_signature_algo_canary_bls =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook accepts a BLS signature"
    ~tags:(tags ["hook"; "signature"; "algo_canary"; "bls"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let bls =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Bls ~alias:"bls_alt"
  in
  let* () = Client.import_secret_key client bls.secret_key ~alias:bls.alias in
  Log.info "Add BLS key %S to bootstrap1's authenticator" bls.alias ;
  let* () = add_key ~name:bls.alias ~pkh:bls.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer signed with the BLS key" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:bls.alias
      client
  in
  Client.bake_for_and_wait client

(** AT2.1 / AT2.M1 (acceptance leg): per-algo canary for Mldsa44 (tz5)
    sub-keys. Mirrors the Secp256k1 / BLS canaries above. The
    authenticator's view runs CHECK_SIGNATURE under [Mldsa44_cap]
    (= 12_000 atomic-step gas), sized for one Mldsa44 verification on
    a typical manager op; this canary pins that the per-algo cap leg
    accepts a real tz5 signature end to end through the wallet
    [--key-name] flow. *)
let test_hook_signature_algo_canary_mldsa44 =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook accepts a Mldsa44 signature"
    ~tags:
      (tags
         [
           "hook"; "signature"; "algo_canary"; "mldsa44"; "tz5"; "node"; "client";
         ])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let tz5 =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Mldsa44
      ~alias:"tz5_alt"
  in
  let* () = Client.import_secret_key client tz5.secret_key ~alias:tz5.alias in
  Log.info "Add Mldsa44 key %S to bootstrap1's authenticator" tz5.alias ;
  let* () = add_key ~name:tz5.alias ~pkh:tz5.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer signed with the Mldsa44 key" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:tz5.alias
      client
  in
  Client.bake_for_and_wait client

(** AT2.2: a tz5 sub-key can authorise the removal of the tz1 default
    entry — the wallet's "promote tz5, retire tz1" flow. After
    [add_key tz5sub] (signed with the tz1 default) and
    [remove_key "default"] (signed with tz5sub via [--key-name]), the
    ring carries only the tz5 entry. Subsequent transfers signed with
    the tz5 sub-key continue to apply, and a default-routed transfer
    (no [--key-name], i.e. [Signature_alone] dispatched to "default")
    is rejected because "default" no longer exists in the
    authenticator's keys list. *)
let test_retire_default_signed_by_tz5 =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: tz5 sub-key removes the tz1 default; tz5 \
       continues to sign, default is rejected"
    ~tags:
      (tags
         ["mldsa44"; "tz5"; "retire_default"; "end_to_end"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let tz5 =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Mldsa44
      ~alias:"tz5sub"
  in
  let* () = Client.import_secret_key client tz5.secret_key ~alias:tz5.alias in
  Log.info
    "Add Mldsa44 key %S as a sub-key on bootstrap1's authenticator"
    tz5.alias ;
  let* () = add_key ~name:tz5.alias ~pkh:tz5.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "remove_key \"default\" signed with the tz5 sub-key" ;
  (* Tz5 signatures are large enough that the client's default fee
     estimation falls below the baker's minimal-fee floor; pass an
     explicit fee with a margin over the floor to clear the
     [octez-client]-side check before injection. *)
  let* () =
    remove_key
      ~fee:(Tez.parse_floating "0.01")
      ~name:"default"
      ~key_name:tz5.alias
      ~src
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* kt1_opt = get_validator_kt1 ~pkh:src_pkh client in
  let kt1 = Option.get kt1_opt in
  let* keys_after_remove = get_validator_keys ~kt1 client in
  Check.(
    (List.length keys_after_remove = 1)
      int
      ~__LOC__
      ~error_msg:"Expected exactly 1 key after removing default, got %L") ;
  Check.is_false
    (List.exists (fun (n, _) -> n = "default") keys_after_remove)
    ~__LOC__
    ~error_msg:"Expected 'default' to be gone after remove_key" ;
  Log.info
    "Transfer signed with the tz5 key under its on-chain name continues to work" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:tz5.alias
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "A default-routed transfer (no --key-name, Signature_alone -> \"default\") \
     must be rejected" ;
  let process_default =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  let* _ =
    Process.check_error
      ~msg:
        (rex "authenticator: unknown_key_name|Authenticator_contract_rejected")
      process_default
  in
  unit

(** Tz5 counterpart of [test_remove_key_then_signature_rejected]: after
    [remove_key] of a tz5 sub-key, a transfer signed under that name is
    rejected by the view (the key is no longer in the authenticator's
    list). *)
let test_remove_tz5_subkey_then_signature_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: remove a tz5 sub-key, then transfer signed by \
       the removed tz5 key is rejected"
    ~tags:(tags ["mldsa44"; "tz5"; "remove_key"; "negative"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let tz5 =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Mldsa44
      ~alias:"tz5aux"
  in
  let* () = Client.import_secret_key client tz5.secret_key ~alias:tz5.alias in
  Log.info
    "Add a Mldsa44 sub-key %S so remove_key is allowed (>1 keys)"
    tz5.alias ;
  let* () = add_key ~name:tz5.alias ~pkh:tz5.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Remove the %S key via the client command" tz5.alias ;
  let* () = remove_key ~name:tz5.alias ~src client in
  let* () = Client.bake_for_and_wait client in
  let* kt1_opt = get_validator_kt1 ~pkh:src_pkh client in
  let kt1 = Option.get kt1_opt in
  let* keys_after_remove = get_validator_keys ~kt1 client in
  Check.is_false
    (List.exists (fun (n, _) -> n = tz5.alias) keys_after_remove)
    ~__LOC__
    ~error_msg:"%R should be gone after remove_key" ;
  Log.info "Transfer signed with the now-removed tz5 sub-key must be rejected" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:tz5.alias
      client
  in
  let* _ =
    Process.check_error
      ~msg:
        (rex "authenticator: unknown_key_name|Authenticator_contract_rejected")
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
    (* Tier A — basic auto-originated authenticator scenarios. *)
    test_reveal_and_single_key_transfer protocols ;
    test_counter_replay_rejected protocols ;
    test_counter_gap_rejected protocols ;
    (* Tier B — reference authenticator contract standalone. *)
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
    (* Tier C — end-to-end through the new client commands. *)
    test_add_key_then_transfer_with_new_key protocols ;
    test_remove_key_then_signature_rejected protocols ;
    test_set_keys_replaces_default_then_routing protocols ;
    test_add_key_rejects_name_with_dot protocols ;
    test_add_key_rejects_overlong_name protocols ;
    test_remove_key_rejects_invalid_name protocols ;
    (* Tier C — on-chain validator agreement. *)
    test_onchain_add_key_rejects_name_with_dot protocols ;
    test_onchain_add_key_rejects_overlong_name protocols ;
    test_onchain_add_key_rejects_empty_name protocols ;
    test_both_paths_reject_same_bad_names protocols ;
    (* §11 adversarial canaries (rejected-umbrella + algo canary). *)
    test_hook_emits_rejected_on_unknown_key_name protocols ;
    test_hook_emits_rejected_on_wrong_signature protocols ;
    test_hook_signature_algo_canary protocols ;
    test_hook_signature_algo_canary_bls protocols ;
    test_hook_signature_algo_canary_mldsa44 protocols ;
    (* tz5 (Mldsa44) acceptance + retirement scenarios. *)
    test_retire_default_signed_by_tz5 protocols ;
    test_remove_tz5_subkey_then_signature_rejected protocols ;
    (* Regression goldens. *)
    test_protocol_error_ids_pin protocols ;
    test_migration_output_pin protocols ;
    (* View-gas bench (worst case under MAX_KEYS, Multi_key_cap path). *)
    test_bench_view_gas protocols ;
    (* Per-algo cap canaries (Signature_alone path, one cap each). *)
    test_bench_view_gas_per_algo_secp256k1 protocols ;
    test_bench_view_gas_per_algo_p256 protocols ;
    test_bench_view_gas_per_algo_mldsa44 protocols)
