(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Michelson runtime storage tracking
   Requirement:  make -f etherlink.mk build
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file michelson_runtime_storage.ml
   Subject:      Tests comparing storage accounting between L1 and
                 the Tezos X Michelson runtime, and storage limit enforcement.
*)

open Rpc.Syntax
open Setup

(* ---------- Registration ------------------------------------------------ *)

(** Register a test that runs on the Michelson runtime (tezosx) only.
    Based on [register_tezosx_test] from tezlink.ml. *)
let register_test ~title ~tags ?bootstrap_accounts body =
  let body setup protocol =
    let* () =
      Test_helpers.produce_block_and_wait_for ~sequencer:setup.sequencer 1
    in
    let* () =
      Test_helpers.produce_block_and_wait_for ~sequencer:setup.sequencer 2
    in
    body setup protocol
  in
  Setup.register_test
    ~__FILE__
    ~rpc_server:Evm_node.Resto
    ~michelson_runtime_chain_id:"NetXH12DFfBVHi4"
    ~time_between_blocks:Nothing
    ~kernel:Latest
    ~title
    ~tags:("tezlink" :: "tezosx" :: "storage" :: tags)
    ~with_runtimes:[Tezos]
    ~enable_dal:false
    ~enable_multichain:false
    ~instant_confirmations:false
    ?tez_bootstrap_accounts:bootstrap_accounts
    body

let produce_block sequencer = Rpc.produce_block sequencer

(* ---------- Helpers ----------------------------------------------------- *)

(** Build a tezlink client (talks to the /tezlink RPC endpoint). *)
let make_tezlink_client sequencer =
  let endpoint =
    Client.(
      Foreign_endpoint
        Endpoint.
          {(Evm_node.rpc_endpoint_record sequencer) with path = "/tezlink"})
  in
  Client.init ~endpoint ()

(** Extract [operation_result] from block operations JSON.
    Finds the last content entry in pass 3 whose kind matches
    [~kind] (e.g. "transaction" or "origination"), to skip
    reveals and other setup operations in the same block. *)
let get_operation_result ?(kind = "transaction") operations =
  let pass3 = JSON.(operations |> geti 3 |> as_list) in
  let all_contents =
    List.concat_map
      (fun op -> JSON.(op |> get "contents" |> as_list))
      pass3
  in
  let matching =
    List.filter
      (fun c -> JSON.(c |> get "kind" |> as_string) = kind)
      all_contents
  in
  match List.rev matching with
  | last :: _ ->
      JSON.(last |> get "metadata" |> get "operation_result")
  | [] -> Test.fail "No %s operation found in block" kind

let get_int_field result field =
  match JSON.(result |> get field |> as_string_opt) with
  | Some s -> int_of_string s
  | None -> 0

let get_storage_size ?kind ops =
  get_int_field (get_operation_result ?kind ops) "storage_size"

let get_paid_storage_size_diff ?kind ops =
  get_int_field (get_operation_result ?kind ops) "paid_storage_size_diff"

let get_status ?kind ops =
  JSON.(get_operation_result ?kind ops |> get "status" |> as_string)

let get_block_ops client =
  Client.RPC.call client @@ RPC.get_chain_block_operations ()

(** Assert storage metrics match between L1 and Tezlink. *)
let assert_storage_parity ?kind ~test_name l1_ops tz_ops =
  let l1_ss = get_storage_size ?kind l1_ops in
  let tz_ss = get_storage_size ?kind tz_ops in
  Check.((l1_ss = tz_ss) int)
    ~error_msg:(sf "%s: storage_size L1=%%L Tezlink=%%R" test_name) ;
  let l1_psd = get_paid_storage_size_diff ?kind l1_ops in
  let tz_psd = get_paid_storage_size_diff ?kind tz_ops in
  Check.((l1_psd = tz_psd) int)
    ~error_msg:(sf "%s: paid_storage_size_diff L1=%%L Tezlink=%%R" test_name)

(* ======================================================================== *)
(* Positive tests 1-8: compare L1 vs Tezlink                               *)
(* ======================================================================== *)

(** 1. Implicit transfer — expect storage_size=0, paid_storage_size_diff=0 *)
let test_implicit_transfer =
  register_test
    ~title:"Storage tracking: implicit transfer"
    ~tags:["transfer"; "implicit"]
    ~bootstrap_accounts:[Constant.bootstrap4; Constant.bootstrap5]
  @@ fun {sequencer; client; _} _protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let transfer c =
    Client.transfer
      ~fee:Tez.one ~amount:Tez.one
      ~giver:Constant.bootstrap4.alias
      ~receiver:Constant.bootstrap5.alias
      ~burn_cap:Tez.one c
  in
  (* L1 *)
  let* () = transfer client in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  (* Tezlink *)
  let* () = transfer client_tezlink in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"implicit transfer" l1_ops tz_ops ;
  unit

(** 2. Origination *)
let test_origination =
  register_test
    ~title:"Storage tracking: origination"
    ~tags:["origination"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let prg =
    Michelson_script.(find ["mini_scenarios"; "str_id"] protocol |> path)
  in
  let originate ~alias c =
    Client.originate_contract ~alias ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"None" ~prg
      ~burn_cap:Tez.one ~force:true c
  in
  (* L1 *)
  let* _ = originate ~alias:"str_id_l1" client in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  (* Tezlink *)
  let* _ = originate ~alias:"str_id_tz" client_tezlink in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~kind:"origination" ~test_name:"origination" l1_ops tz_ops ;
  unit

(** 3. Transfer — storage growth *)
let test_storage_growth =
  register_test
    ~title:"Storage tracking: storage growth"
    ~tags:["transfer"; "storage_growth"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let prg =
    Michelson_script.(find ["mini_scenarios"; "str_id"] protocol |> path)
  in
  (* Originate on both sides *)
  let* l1_addr =
    Client.originate_contract ~alias:"sid_l1" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:{|Some "a"|}
      ~prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  let* tz_addr =
    Client.originate_contract ~alias:"sid_tz" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:{|Some "a"|}
      ~prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  (* Call with longer string *)
  let arg = {|"abcdefghijklmnopqrstuvwxyz"|} in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:l1_addr
      ~burn_cap:Tez.one ~arg client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:tz_addr
      ~burn_cap:Tez.one ~arg client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"storage growth" l1_ops tz_ops ;
  let psd = get_paid_storage_size_diff tz_ops in
  Check.((psd > 0) int)
    ~error_msg:"storage growth: expected paid_storage_size_diff > 0, got %L" ;
  unit

(** 4. Transfer — storage shrink (paid_storage_size_diff must be 0) *)
let test_storage_shrink =
  register_test
    ~title:"Storage tracking: storage shrink"
    ~tags:["transfer"; "storage_shrink"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let prg =
    Michelson_script.(find ["mini_scenarios"; "str_id"] protocol |> path)
  in
  let* l1_addr =
    Client.originate_contract ~alias:"sid_l1" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash
      ~init:{|Some "abcdefghijklmnopqrstuvwxyz"|}
      ~prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  let* tz_addr =
    Client.originate_contract ~alias:"sid_tz" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash
      ~init:{|Some "abcdefghijklmnopqrstuvwxyz"|}
      ~prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  (* Call with shorter string *)
  let arg = {|"a"|} in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:l1_addr
      ~burn_cap:Tez.one ~arg client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:tz_addr
      ~burn_cap:Tez.one ~arg client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"storage shrink" l1_ops tz_ops ;
  let psd = get_paid_storage_size_diff tz_ops in
  Check.((psd = 0) int)
    ~error_msg:"storage shrink: expected paid_storage_size_diff = 0, got %L" ;
  unit

(** 5. Big map — new key *)
let test_big_map_new_key =
  register_test
    ~title:"Storage tracking: big map new key"
    ~tags:["big_map"; "new_key"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let receiver_prg =
    Michelson_script.(
      find ["big_maps"; "receiver_store_updated"] protocol |> path)
  in
  let sender_prg =
    Michelson_script.(find ["big_maps"; "sender_fresh"] protocol |> path)
  in
  (* Originate on L1 — bake between each to avoid mempool conflicts *)
  let* l1_receiver =
    Client.originate_contract ~alias:"l1_recv" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"{}"
      ~prg:receiver_prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_sender =
    Client.originate_contract ~alias:"l1_send" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit"
      ~prg:sender_prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  (* Originate on Tezlink *)
  let* tz_receiver =
    Client.originate_contract ~alias:"tz_recv" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"{}"
      ~prg:receiver_prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_sender =
    Client.originate_contract ~alias:"tz_send" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit"
      ~prg:sender_prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  (* Call sender with receiver address *)
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:l1_sender
      ~burn_cap:Tez.one ~arg:(sf "%S" l1_receiver) client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:tz_sender
      ~burn_cap:Tez.one ~arg:(sf "%S" tz_receiver) client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"big map new key" l1_ops tz_ops ;
  let psd = get_paid_storage_size_diff tz_ops in
  Check.((psd > 0) int)
    ~error_msg:"big map new key: expected paid_storage_size_diff > 0, got %L" ;
  unit

(** 6. Big map — update existing key *)
let test_big_map_update =
  register_test
    ~title:"Storage tracking: big map update existing key"
    ~tags:["big_map"; "update"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let receiver_prg =
    Michelson_script.(
      find ["big_maps"; "receiver_store_updated"] protocol |> path)
  in
  let sender_prg =
    Michelson_script.(
      find ["big_maps"; "sender_stored_updated"] protocol |> path)
  in
  (* Originate on L1 — bake between each *)
  let* l1_receiver =
    Client.originate_contract ~alias:"l1_recv" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"{}"
      ~prg:receiver_prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_sender =
    Client.originate_contract ~alias:"l1_send" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash
      ~init:{|{Elt "b" 0x; Elt "d" 0x; }|} ~prg:sender_prg
      ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  (* Originate on Tezlink *)
  let* tz_receiver =
    Client.originate_contract ~alias:"tz_recv" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"{}"
      ~prg:receiver_prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_sender =
    Client.originate_contract ~alias:"tz_send" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash
      ~init:{|{Elt "b" 0x; Elt "d" 0x; }|} ~prg:sender_prg
      ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:l1_sender
      ~burn_cap:Tez.one ~arg:(sf "%S" l1_receiver) client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:tz_sender
      ~burn_cap:Tez.one ~arg:(sf "%S" tz_receiver) client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"big map update" l1_ops tz_ops ;
  unit

(** 7. Internal origination via CREATE_CONTRACT *)
let test_internal_origination =
  register_test
    ~title:"Storage tracking: internal origination"
    ~tags:["internal"; "origination"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let prg =
    Michelson_script.(
      find ["mini_scenarios"; "create_contract_simple"] protocol |> path)
  in
  let originate ~alias c =
    Client.originate_contract ~alias ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit" ~prg
      ~burn_cap:(Tez.of_int 2) ~force:true c
  in
  let* l1_addr = originate ~alias:"factory_l1" client in
  let* _ = Client.bake_for_and_wait client in
  let* tz_addr = originate ~alias:"factory_tz" client_tezlink in
  let*@ _ = produce_block sequencer in
  (* Call: triggers internal CREATE_CONTRACT *)
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:l1_addr
      ~burn_cap:(Tez.of_int 2) ~arg:"Unit" client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:tz_addr
      ~burn_cap:(Tez.of_int 2) ~arg:"Unit" client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"internal origination" l1_ops tz_ops ;
  unit

(** 8. Internal transfer — sender_fresh → receiver_drop *)
let test_internal_transfer =
  register_test
    ~title:"Storage tracking: internal transfer"
    ~tags:["internal"; "transfer"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let receiver_prg =
    Michelson_script.(find ["big_maps"; "receiver_drop"] protocol |> path)
  in
  let sender_prg =
    Michelson_script.(find ["big_maps"; "sender_fresh"] protocol |> path)
  in
  (* Originate on L1 — bake between each *)
  let* l1_receiver =
    Client.originate_contract ~alias:"l1_recv" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit"
      ~prg:receiver_prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_sender =
    Client.originate_contract ~alias:"l1_send" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit"
      ~prg:sender_prg ~burn_cap:Tez.one ~force:true client
  in
  let* _ = Client.bake_for_and_wait client in
  (* Originate on Tezlink *)
  let* tz_receiver =
    Client.originate_contract ~alias:"tz_recv" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit"
      ~prg:receiver_prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_sender =
    Client.originate_contract ~alias:"tz_send" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:"Unit"
      ~prg:sender_prg ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:l1_sender
      ~burn_cap:Tez.one ~arg:(sf "%S" l1_receiver) client
  in
  let* _ = Client.bake_for_and_wait client in
  let* l1_ops = get_block_ops client in
  let* () =
    Client.transfer ~fee:Tez.one ~amount:Tez.zero
      ~giver:Constant.bootstrap5.alias ~receiver:tz_sender
      ~burn_cap:Tez.one ~arg:(sf "%S" tz_receiver) client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* tz_ops = get_block_ops client_tezlink in
  assert_storage_parity ~test_name:"internal transfer" l1_ops tz_ops ;
  unit

(* ======================================================================== *)
(* Negative tests 9-11: storage limit enforcement                           *)
(* ======================================================================== *)

(** 9. Origination with storage_limit too small — must fail *)
let test_origination_limit_exceeded =
  register_test
    ~title:"Storage tracking: origination storage limit exceeded"
    ~tags:["origination"; "limit"; "negative"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let script_path =
    Michelson_script.(find ["mini_scenarios"; "str_id"] protocol |> path)
  in
  let* code = Client.convert_script_to_json ~script:script_path client in
  let* init_storage = Client.convert_data_to_json ~data:"None" client in
  let* op =
    Operation.Manager.(
      operation
        [
          make ~source:Constant.bootstrap5 ~fee:1000 ~counter:1
            ~gas_limit:100_000 ~storage_limit:1
            (origination ~code ~init_storage ());
        ])
      client_tezlink
  in
  let* (`OpHash _) =
    Operation.inject ~force:true ~request:`Inject op client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* ops = get_block_ops client_tezlink in
  let status = get_status ops in
  Check.((status <> "applied") string)
    ~error_msg:"origination limit: expected failure, got status %L" ;
  unit

(** 10. Transfer with storage_limit too small — must fail *)
let test_transfer_limit_exceeded =
  register_test
    ~title:"Storage tracking: transfer storage limit exceeded"
    ~tags:["transfer"; "limit"; "negative"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let prg =
    Michelson_script.(find ["mini_scenarios"; "str_id"] protocol |> path)
  in
  let* addr =
    Client.originate_contract ~alias:"sid_tz" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:{|Some "a"|} ~prg
      ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* arg =
    Client.convert_data_to_json
      ~data:{|"abcdefghijklmnopqrstuvwxyz"|} client
  in
  let* op =
    Operation.Manager.(
      operation
        [
          make ~source:Constant.bootstrap5 ~fee:1000 ~counter:2
            ~gas_limit:100_000 ~storage_limit:1
            (call ~dest:addr ~arg ~entrypoint:"default" ~amount:0 ());
        ])
      client_tezlink
  in
  let* (`OpHash _) =
    Operation.inject ~force:true ~request:`Inject op client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* ops = get_block_ops client_tezlink in
  let status = get_status ops in
  Check.((status <> "applied") string)
    ~error_msg:"transfer limit: expected failure, got status %L" ;
  unit

(** 11. Batch — second op has storage_limit=1, must fail *)
let test_batch_limit_exceeded =
  register_test
    ~title:"Storage tracking: batch storage limit exceeded"
    ~tags:["batch"; "limit"; "negative"]
    ~bootstrap_accounts:[Constant.bootstrap5]
  @@ fun {sequencer; client; _} protocol ->
  let* client_tezlink = make_tezlink_client sequencer in
  let prg =
    Michelson_script.(find ["mini_scenarios"; "str_id"] protocol |> path)
  in
  let* addr1 =
    Client.originate_contract ~alias:"sid1_tz" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:{|Some "a"|} ~prg
      ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* addr2 =
    Client.originate_contract ~alias:"sid2_tz" ~amount:Tez.zero
      ~src:Constant.bootstrap5.public_key_hash ~init:{|Some "a"|} ~prg
      ~burn_cap:Tez.one ~force:true client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* counter_json =
    Client.RPC.call client_tezlink
    @@ RPC.get_chain_block_context_contract_counter
         ~id:Constant.bootstrap5.public_key_hash ()
  in
  let counter = JSON.as_string counter_json |> int_of_string in
  let* arg1 = Client.convert_data_to_json ~data:{|"xyz"|} client in
  let* arg2 =
    Client.convert_data_to_json
      ~data:{|"abcdefghijklmnopqrstuvwxyz"|} client
  in
  let batch =
    Operation.Manager.
      [
        make ~source:Constant.bootstrap5 ~fee:1000 ~gas_limit:100_000
          ~storage_limit:60000 ~counter:(counter + 1)
          (call ~dest:addr1 ~arg:arg1 ~entrypoint:"default" ~amount:0 ());
        make ~source:Constant.bootstrap5 ~fee:1000 ~gas_limit:100_000
          ~storage_limit:1 ~counter:(counter + 2)
          (call ~dest:addr2 ~arg:arg2 ~entrypoint:"default" ~amount:0 ());
      ]
  in
  let* op = Operation.Manager.operation batch client_tezlink in
  let* (`OpHash _) =
    Operation.inject ~force:true ~request:`Inject op client_tezlink
  in
  let*@ _ = produce_block sequencer in
  let* ops = get_block_ops client_tezlink in
  let contents = JSON.(ops |> geti 3 |> geti 0 |> get "contents") in
  let second_status =
    JSON.(
      contents |> geti 1 |> get "metadata" |> get "operation_result"
      |> get "status" |> as_string)
  in
  Check.((second_status <> "applied") string)
    ~error_msg:"batch limit: second op should fail, got status %L" ;
  unit

(* ======================================================================== *)
(* Registration                                                             *)
(* ======================================================================== *)

let () =
  test_implicit_transfer [Alpha] ;
  test_origination [Alpha] ;
  test_storage_growth [Alpha] ;
  test_storage_shrink [Alpha] ;
  test_big_map_new_key [Alpha] ;
  test_big_map_update [Alpha] ;
  test_internal_origination [Alpha] ;
  test_internal_transfer [Alpha] ;
  test_origination_limit_exceeded [Alpha] ;
  test_transfer_limit_exceeded [Alpha] ;
  test_batch_limit_exceeded [Alpha]
