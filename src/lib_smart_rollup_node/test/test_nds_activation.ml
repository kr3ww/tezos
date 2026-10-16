(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Smart rollup node NDS activation level
    Invocation:   dune exec src/lib_smart_rollup_node/test/main.exe \
                  -- --file test_nds_activation.ml
    Subject:      The NDS activation level, read from the Layer 1 signals
                  of the canonical rollup.
*)

module Proof = Tezos_shell_services.Block_services.Proof
module Internal = Nds_activation.Internal_for_tests

let signal = Tezos_scoru_wasm.Wasm_pvm_config.nds_host_functions_signal

let stored_value signals =
  Proof.Key
    (Data_encoding.Binary.to_bytes_exn Internal.signals_encoding signals)

let check_read ~__LOC__:loc ~expected res =
  match res with
  | Ok activation_level ->
      Check.(
        (activation_level = expected)
          (option int32)
          ~__LOC__:loc
          ~error_msg:"activation level = %L, expected %R")
  | Error trace ->
      Test.fail
        ~__LOC__:loc
        "the read failed: %a"
        Error_monad.pp_print_trace
        trace

let check_level ~__LOC__ ~expected raw =
  check_read ~__LOC__ ~expected (Internal.of_raw_context raw)

let status_typ =
  Check.equalable
    (fun fmt -> function
      | Nds_activation.No_backend -> Format.pp_print_string fmt "no backend"
      | Not_enabled -> Format.pp_print_string fmt "not activated on chain"
      | Pending level -> Format.fprintf fmt "pending %ld" level
      | Active level -> Format.fprintf fmt "active %ld" level)
    ( = )

let mismatch_typ =
  Check.option
    (Check.equalable
       (fun fmt -> function
         | Nds_activation.Needs_dual l -> Format.fprintf fmt "needs dual %ld" l
         | Needs_irmin l -> Format.fprintf fmt "needs irmin %ld" l)
       ( = ))

let test_reads_the_level () =
  let open Lwt_result_syntax in
  check_level ~__LOC__ ~expected:(Some 42l) (stored_value [(signal, 42l)]) ;
  check_level
    ~__LOC__
    ~expected:(Some 7l)
    (stored_value
       [("some_other_signal", 1l); (signal, 7l); ("later_signal", 99l)]) ;
  (* Level 0 is a real activation level, not an absent signal. *)
  check_level ~__LOC__ ~expected:(Some 0l) (stored_value [(signal, 0l)]) ;
  return_unit

let test_absent_signal () =
  let open Lwt_result_syntax in
  check_level ~__LOC__ ~expected:None (stored_value []) ;
  check_level ~__LOC__ ~expected:None (stored_value [("some_other_signal", 5l)]) ;
  return_unit

(* A "not activated on chain" answer here makes the node diverge. *)
let test_malformed_value_is_an_error () =
  let open Lwt_result_syntax in
  let expect_error ~__LOC__:loc what raw =
    match Internal.of_raw_context raw with
    | Error _ -> ()
    | Ok level ->
        Test.fail
          ~__LOC__:loc
          "%s was accepted, yielding %a"
          what
          (Format.pp_print_option
             ~none:(fun fmt () -> Format.pp_print_string fmt "no level")
             (fun fmt -> Format.fprintf fmt "%ld"))
          level
  in
  expect_error
    ~__LOC__
    "a stored value whose bytes are not a signal set"
    (Proof.Key (Bytes.of_string "\xff\xff\xff\xff\xff")) ;
  expect_error
    ~__LOC__
    "a directory where the signal set is expected"
    (Proof.Dir String.Map.empty) ;
  expect_error
    ~__LOC__
    "a value that the depth limit of the RPC omits"
    Proof.Cut ;
  return_unit

let test_backend_mismatch () =
  let open Lwt_result_syntax in
  let check ~__LOC__:loc ~what status ~level ~expected =
    Check.(
      (Nds_activation.backend_mismatch status ~level = expected)
        mismatch_typ
        ~__LOC__:loc
        ~error_msg:(what ^ ": got %L, expected %R"))
  in
  check
    ~__LOC__
    ~what:"a block at the activation level"
    (Nds_activation.Pending 10l)
    ~level:10l
    ~expected:None ;
  check
    ~__LOC__
    ~what:"a block below the activation level"
    (Nds_activation.Pending 10l)
    ~level:9l
    ~expected:None ;
  check
    ~__LOC__
    ~what:"the first block above the activation level"
    (Nds_activation.Pending 10l)
    ~level:11l
    ~expected:(Some (Nds_activation.Needs_dual 10l)) ;
  check
    ~__LOC__
    ~what:"a block above the activation level"
    (Nds_activation.Active 10l)
    ~level:11l
    ~expected:None ;
  check
    ~__LOC__
    ~what:"a block back at the activation level"
    (Nds_activation.Active 10l)
    ~level:10l
    ~expected:(Some (Nds_activation.Needs_irmin 10l)) ;
  check
    ~__LOC__
    ~what:"a block well below the activation level after a reorganization"
    (Nds_activation.Active 10l)
    ~level:3l
    ~expected:(Some (Nds_activation.Needs_irmin 10l)) ;
  check
    ~__LOC__
    ~what:"any block while NDS is not activated on chain"
    Nds_activation.Not_enabled
    ~level:1000l
    ~expected:None ;
  return_unit

(* An off-by-one error in [select] makes a node exit at every restart. *)
let test_select_boundary () =
  let open Lwt_result_syntax in
  let check ~__LOC__:loc ~what ?l2_head_level ?(genesis_level = 1l)
      ~activation_level expected =
    let status =
      Nds_activation.select
        ~signal:activation_level
        ~l2_head_level
        ~genesis_level
    in
    Check.(
      (status = expected)
        status_typ
        ~__LOC__:loc
        ~error_msg:(what ^ ": got %L, expected %R"))
  in
  check
    ~__LOC__
    ~what:"an L2 head at the activation level"
    ~activation_level:(Some 10l)
    ~l2_head_level:10l
    (Nds_activation.Active 10l) ;
  check
    ~__LOC__
    ~what:"an L2 head one below the activation level"
    ~activation_level:(Some 10l)
    ~l2_head_level:9l
    (Nds_activation.Pending 10l) ;
  check
    ~__LOC__
    ~what:"an L2 head well below the activation level"
    ~activation_level:(Some 10l)
    ~l2_head_level:2l
    (Nds_activation.Pending 10l) ;
  check
    ~__LOC__
    ~what:"an L2 head well above the activation level"
    ~activation_level:(Some 10l)
    ~l2_head_level:4999l
    (Nds_activation.Active 10l) ;
  check
    ~__LOC__
    ~what:"a fresh node originated above the activation level"
    ~activation_level:(Some 10l)
    ~genesis_level:11l
    (Nds_activation.Active 10l) ;
  check
    ~__LOC__
    ~what:"a fresh node originated well above the activation level"
    ~activation_level:(Some 10l)
    ~genesis_level:5000l
    (Nds_activation.Active 10l) ;
  check
    ~__LOC__
    ~what:"a fresh node originated at the activation level"
    ~activation_level:(Some 10l)
    ~genesis_level:10l
    (Nds_activation.Pending 10l) ;
  check
    ~__LOC__
    ~what:"NDS not activated on this chain"
    ~activation_level:None
    ~l2_head_level:4999l
    Nds_activation.Not_enabled ;
  return_unit

let uri = Uri.of_string "/nds_activation_test"

let missing_key = Tezos_rpc.Context.Not_found {meth = `GET; uri}

let some_other_failure = Exn (Failure "layer 1 unreachable")

let request_failed error =
  Tezos_rpc_http.RPC_client_errors.Request_failed {meth = `GET; uri; error}

let unserved_rpc =
  request_failed
    (Unexpected_content_type
       {
         received = "text/html";
         acceptable = ["application/json"];
         body = "<html><head><title>404 Not Found</title></head></html>";
       })

let acl_denied = request_failed Unauthorized_uri

let reader ~signals_rpc ~raw =
  {
    Internal.signals_rpc = (fun _block -> signals_rpc ());
    raw = (fun _block ~depth path -> raw ~depth path);
  }

let answer value () = Lwt.return_ok value

let fail_with error () = Lwt.return_error [error]

let raw_not_read ~depth:_ _path =
  Test.fail "the read used the raw context although the signals RPC answered"

let raw_without_signals ~depth:_ path =
  if path = ["smart_rollup"] then Lwt.return_ok Proof.Cut
  else Lwt.return_error [missing_key]

let read ?(block = `Head 0) reader = Internal.read_with reader ~block

let check_unreadable ~__LOC__:loc res =
  match res with
  | Error [Rollup_node_errors.Nds_signals_unreadable _] -> ()
  | Error trace ->
      Test.fail
        ~__LOC__:loc
        "the read failed with the wrong error: %a"
        Error_monad.pp_print_trace
        trace
  | Ok _ -> Test.fail ~__LOC__:loc "the read accepted an unserved endpoint"

let check_failed ~__LOC__:loc res =
  match res with
  | Error _ -> ()
  | Ok _ ->
      Test.fail ~__LOC__:loc "the read took a failing Layer 1 as an answer"

let check_not_unreadable ~__LOC__:loc res =
  match res with
  | Error trace
    when List.exists
           (function
             | Rollup_node_errors.Nds_signals_unreadable _ -> true | _ -> false)
           trace ->
      Test.fail
        ~__LOC__:loc
        "the read took a failing Layer 1 as an unserved endpoint: %a"
        Error_monad.pp_print_trace
        trace
  | Error _ | Ok _ -> ()

let test_read_signals_rpc () =
  let open Lwt_result_syntax in
  let*! res =
    read
      (reader
         ~signals_rpc:(answer [("other", 3l); (signal, 42l)])
         ~raw:raw_not_read)
  in
  check_read ~__LOC__ ~expected:(Some 42l) res ;
  let*! res = read (reader ~signals_rpc:(answer []) ~raw:raw_not_read) in
  check_read ~__LOC__ ~expected:None res ;
  return_unit

let test_read_falls_back_to_raw_context () =
  let open Lwt_result_syntax in
  let raw_with_signal ~depth path =
    if path = ["smart_rollup"; "signals"] then
      (* At depth 0 the shell answers [Cut] for any value. *)
      if depth = 0 then Lwt.return_ok Proof.Cut
      else Lwt.return_ok (stored_value [(signal, 7l)])
    else Test.fail ~__LOC__ "the read used an unexpected path"
  in
  let*! res =
    read (reader ~signals_rpc:(fail_with missing_key) ~raw:raw_with_signal)
  in
  check_read ~__LOC__ ~expected:(Some 7l) res ;
  let*! res =
    read (reader ~signals_rpc:(fail_with acl_denied) ~raw:raw_with_signal)
  in
  check_read ~__LOC__ ~expected:(Some 7l) res ;
  let*! res =
    read (reader ~signals_rpc:(fail_with missing_key) ~raw:raw_without_signals)
  in
  check_read ~__LOC__ ~expected:None res ;
  return_unit

let test_read_empty_404_everywhere () =
  let open Lwt_result_syntax in
  let everything_missing ~depth:_ _path = Lwt.return_error [missing_key] in
  let*! res =
    read (reader ~signals_rpc:(fail_with missing_key) ~raw:everything_missing)
  in
  check_unreadable ~__LOC__ res ;
  return_unit

let test_read_unserved_endpoint () =
  let open Lwt_result_syntax in
  let* () =
    List.iter_es
      (fun error ->
        let*! res =
          read
            (reader ~signals_rpc:(fail_with error) ~raw:(fun ~depth:_ _path ->
                 Lwt.return_error [error]))
        in
        check_unreadable ~__LOC__ res ;
        return_unit)
      [acl_denied; unserved_rpc]
  in
  return_unit

(* A "not activated on chain" answer here makes the node diverge silently. *)
let test_read_other_error_fails () =
  let open Lwt_result_syntax in
  let*! res =
    read (reader ~signals_rpc:(fail_with some_other_failure) ~raw:raw_not_read)
  in
  check_failed ~__LOC__ res ;
  let*! res =
    read
      (reader ~signals_rpc:(fail_with missing_key) ~raw:(fun ~depth:_ _path ->
           Lwt.return_error [some_other_failure]))
  in
  check_failed ~__LOC__ res ;
  (* The signals key answers 404, then the parent read fails. *)
  let raw_parent_fails ~depth:_ path =
    if path = ["smart_rollup"] then Lwt.return_error [some_other_failure]
    else Lwt.return_error [missing_key]
  in
  let*! res =
    read (reader ~signals_rpc:(fail_with missing_key) ~raw:raw_parent_fails)
  in
  check_failed ~__LOC__ res ;
  check_not_unreadable ~__LOC__ res ;
  return_unit

let test_read_at_block () =
  let open Lwt_result_syntax in
  let hash = Block_hash.hash_string ["the head of the endpoint"] in
  let read_at = ref None in
  let l1 =
    {
      (reader ~signals_rpc:(answer [(signal, 5l)]) ~raw:raw_not_read) with
      signals_rpc =
        (fun b ->
          read_at := Some b ;
          Lwt.return_ok [(signal, 5l)]);
    }
  in
  let*! res = read ~block:(`Hash (hash, 0)) l1 in
  check_read ~__LOC__ ~expected:(Some 5l) res ;
  (match !read_at with
  | Some (`Hash (read_hash, 0)) when Block_hash.equal read_hash hash -> ()
  | Some _ | None -> Test.fail ~__LOC__ "the read did not use the given block") ;
  return_unit

let test_of_row () =
  let open Lwt_result_syntax in
  let check ~__LOC__:loc ~signal ~dual_open ~expect =
    Check.(
      (Nds_activation.of_row signal ~dual_open = expect)
        status_typ
        ~__LOC__:loc
        ~error_msg:"of_row gives %L, expected %R")
  in
  check ~__LOC__ ~signal:(Some 4l) ~dual_open:true ~expect:(Active 4l) ;
  check ~__LOC__ ~signal:(Some 4l) ~dual_open:false ~expect:(Pending 4l) ;
  check ~__LOC__ ~signal:None ~dual_open:true ~expect:Not_enabled ;
  check ~__LOC__ ~signal:None ~dual_open:false ~expect:Not_enabled ;
  (* A migration with Irmin open finds the level 10: block 11 needs dual. *)
  (match
     Nds_activation.backend_mismatch
       (Nds_activation.of_row (Some 10l) ~dual_open:false)
       ~level:11l
   with
  | Some (Needs_dual 10l) -> ()
  | _ ->
      Test.fail ~__LOC__ "a migration with Irmin open did not ask for a restart") ;
  (match
     Nds_activation.backend_mismatch
       (Nds_activation.of_row (Some 10l) ~dual_open:true)
       ~level:11l
   with
  | None -> ()
  | Some _ ->
      Test.fail
        ~__LOC__
        "the block above the signal level asks for the wrong backend") ;
  return_unit

let test_check_import () =
  let open Lwt_result_syntax in
  let check ~__LOC__:loc ~stored ~layer1 ~ok =
    match (Nds_activation.check_import ~stored ~layer1 ~head_level:10l, ok) with
    | Ok (), true | Error _, false -> ()
    | Ok (), false -> Test.fail ~__LOC__:loc "the import check accepted"
    | Error trace, true ->
        Test.fail
          ~__LOC__:loc
          "the import check refused: %a"
          Error_monad.pp_print_trace
          trace
  in
  check ~__LOC__ ~stored:(Some 7l) ~layer1:(Some 7l) ~ok:true ;
  check ~__LOC__ ~stored:None ~layer1:None ~ok:true ;
  check ~__LOC__ ~stored:None ~layer1:(Some 10l) ~ok:false ;
  check ~__LOC__ ~stored:(Some 7l) ~layer1:(Some 6l) ~ok:false ;
  check ~__LOC__ ~stored:(Some 7l) ~layer1:None ~ok:false ;
  (* Layer 1 recorded the signal above the snapshot head. *)
  check ~__LOC__ ~stored:None ~layer1:(Some 11l) ~ok:true ;
  return_unit

module Loader = Node_context_loader.Internal_for_tests

let wasm = Octez_smart_rollup.Kind.Wasm_2_0_0

(* A registered protocol whose plugin has, or has no, dual backend. *)
let protocol_with ~dual =
  List.find
    (fun protocol ->
      match Protocol_plugins.proto_plugin_for_protocol protocol with
      | Ok (module P) -> Option.is_some (P.Pvm.nds_context wasm) = dual
      | Error _ -> false)
    (Protocol_plugins.registered_protocols ())

let bootstrap_reader ?(on_read = fun () -> ()) ~protocol signal_level =
  {
    Loader.protocols =
      (fun () ->
        Lwt.return_ok
          [
            {
              Tezos_shell_services.Chain_services.protocol;
              proto_level = 1;
              activation_block = (Block_hash.zero, 1l);
            };
          ]);
    signals =
      (fun block ->
        on_read () ;
        (match block with
        | `Head 0 -> ()
        | _ ->
            Test.fail
              "the first start read the signals at %s"
              (Tezos_shell_services.Block_services.to_string block)) ;
        signal_level ());
  }

let test_bootstrap_without_signals () =
  let open Lwt_result_syntax in
  match protocol_with ~dual:false with
  | None -> Test.fail ~__LOC__ "every registered protocol has a dual backend"
  | Some protocol ->
      let+ signal =
        Loader.bootstrap_nds_signal
          (bootstrap_reader
             ~on_read:(fun () ->
               Test.fail ~__LOC__ "the first start read the signals")
             ~protocol
             (fun () -> Lwt.return_ok (Some 5l)))
          ~kind:wasm
          ~genesis_level:10l
      in
      if Option.is_some signal then
        Test.fail ~__LOC__ "the first start found a signal before signals"

let test_bootstrap_with_signals () =
  let open Lwt_result_syntax in
  match protocol_with ~dual:true with
  | None -> Test.fail ~__LOC__ "no registered protocol has a dual backend"
  | Some protocol -> (
      let bootstrap level =
        Loader.bootstrap_nds_signal
          (bootstrap_reader ~protocol level)
          ~kind:wasm
          ~genesis_level:10l
      in
      let* signal = bootstrap (fun () -> Lwt.return_ok (Some 10l)) in
      Check.(
        (signal = Some 10l)
          (option int32)
          ~__LOC__
          ~error_msg:"the first start selects %L, expected %R") ;
      let* signal = bootstrap (fun () -> Lwt.return_ok (Some 5l)) in
      Check.(
        (signal = Some 5l)
          (option int32)
          ~__LOC__
          ~error_msg:"the first start selects %L, expected %R") ;
      let* signal = bootstrap (fun () -> Lwt.return_ok (Some 11l)) in
      if Option.is_some signal then
        Test.fail ~__LOC__ "the first start kept a signal above genesis" ;
      let*! res =
        bootstrap (fun () ->
            Lwt.return_error
              [
                Rollup_node_errors.Nds_signals_unreadable
                  {path = "signals"; reason = "unserved"};
              ])
      in
      match res with
      | Error [Rollup_node_errors.Nds_signals_unreadable _] -> return_unit
      | Error trace ->
          Test.fail
            ~__LOC__
            "the first start failed with the wrong error: %a"
            Error_monad.pp_print_trace
            trace
      | Ok _ -> Test.fail ~__LOC__ "the first start accepted an unserved read")

(* Genesis runs on the protocol activated last before it. *)
let test_bootstrap_takes_the_protocol_of_genesis () =
  let open Lwt_result_syntax in
  match (protocol_with ~dual:false, protocol_with ~dual:true) with
  | None, _ | _, None -> Test.fail ~__LOC__ "no protocol pair to test"
  | Some old_protocol, Some new_protocol ->
      let bootstrap ?on_read protocols =
        let reader =
          bootstrap_reader ?on_read ~protocol:old_protocol (fun () ->
              Lwt.return_ok (Some 7l))
        in
        let protocols () =
          Lwt.return_ok
            (List.map
               (fun (protocol, level) ->
                 {
                   Tezos_shell_services.Chain_services.protocol;
                   proto_level = 1;
                   activation_block = (Block_hash.zero, level);
                 })
               protocols)
        in
        Loader.bootstrap_nds_signal
          {reader with protocols}
          ~kind:wasm
          ~genesis_level:10l
      in
      let* signal = bootstrap [(old_protocol, 1l); (new_protocol, 5l)] in
      Check.(
        (signal = Some 7l)
          (option int32)
          ~__LOC__
          ~error_msg:"the first start selects %L, expected %R") ;
      let+ signal =
        bootstrap
          ~on_read:(fun () ->
            Test.fail ~__LOC__ "the first start read the signals")
          [(new_protocol, 1l); (old_protocol, 5l)]
      in
      if Option.is_some signal then
        Test.fail ~__LOC__ "the first start found a signal before signals"

let wrap name f =
  Alcotest_lwt.test_case name `Quick @@ fun _sw () ->
  let open Lwt_syntax in
  let+ result = f () in
  match result with
  | Ok () -> ()
  | Error trace ->
      Format.kasprintf Stdlib.failwith "%a" Error_monad.pp_print_trace trace

let tests =
  [
    wrap "the NDS signal's level is read out of the set" test_reads_the_level;
    wrap
      "a set without the NDS signal means NDS is not activated on chain"
      test_absent_signal;
    wrap "a malformed signal set is an error" test_malformed_value_is_an_error;
    wrap
      "a block needing the other context backend is detected"
      test_backend_mismatch;
    wrap "select draws the boundary one past the L2 head" test_select_boundary;
    wrap "the signals RPC answers without a raw read" test_read_signals_rpc;
    wrap
      "an endpoint without the signals RPC gets the raw-context read"
      test_read_falls_back_to_raw_context;
    wrap
      "an empty 404 on every path is an unserved endpoint"
      test_read_empty_404_everywhere;
    wrap
      "a 401 or a proxy error page on both paths is an unserved endpoint"
      test_read_unserved_endpoint;
    wrap
      "an unreachable Layer 1 is an error, not \"not activated on chain\""
      test_read_other_error_fails;
    wrap "the read uses the block that the node gives" test_read_at_block;
    wrap "of_row gives the status of the open backend" test_of_row;
    wrap "the import check compares the two signals" test_check_import;
    wrap
      "a first start reads no signal when genesis predates signals"
      test_bootstrap_without_signals;
    wrap
      "a first start selects a signal at or below genesis only"
      test_bootstrap_with_signals;
    wrap
      "a first start takes the protocol activated last before genesis"
      test_bootstrap_takes_the_protocol_of_genesis;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ "lib_smart_rollup_node" [("NDS activation", tests)]
  |> Lwt_main.run
