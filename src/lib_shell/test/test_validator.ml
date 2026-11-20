(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2020 Nomadic Labs. <contact@nomadic-labs.com>               *)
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

(** Testing
    -------
    Component:    Shell (Validator)
    Invocation:   dune exec src/lib_shell/test/main.exe \
                  -- --file test_validator.ml
    Subject:      Validator events, admitted request ownership, and
                  test-chain retirement.
*)

(** [init_validator f] setups a mock validator, a mock block validator and
    mock chain and passes it them to the test function [f]. *)
let init_validator
    ?(init_chain =
      Shell_test_helpers.init_chain ~history_mode:History_mode.Archive)
    ?(start_testchain = false)
    (f :
      Validator.t ->
      Block_validator_process.t ->
      Store.chain_store ->
      'a ->
      unit ->
      unit Lwt.t) test_dir switch () : unit Lwt.t =
  let open Lwt_result_syntax in
  let*! r =
    let*! store = init_chain test_dir in
    let* p2p =
      Shell_test_helpers.init_mock_p2p Distributed_db_version.Name.zero
    in
    let chain_store = Store.(main_chain_store store) in
    let db = Distributed_db.create store p2p in
    let validator_environment =
      {
        Block_validator_process.user_activated_upgrades = [];
        user_activated_protocol_overrides = [];
        operation_metadata_size_limit = Unlimited;
      }
    in
    let* block_validator =
      Block_validator_process.init
        (Block_validator_process.Internal (validator_environment, chain_store))
    in
    let* validator =
      Validator.create
        store
        db
        Shell_limits.default_peer_validator_limits
        Shell_limits.default_block_validator_limits
        block_validator
        Shell_limits.default_prevalidator_limits
        Shell_limits.default_chain_validator_limits
        ~start_testchain
    in
    Lwt.return_ok (block_validator, validator, Store.main_chain_store store)
  in
  match r with
  | Ok (block_validator, validator, chain) ->
      f validator block_validator chain switch ()
  | Error errors ->
      Lwt.fail_with
        (Format.asprintf
           "Could not initialize validator: %a"
           pp_print_trace
           errors)

(** [wrap f _switch] wraps a test function [f] by setting up a Mock_sink if
    necessary, initializing a mock p2p network, an empty chain state and a
    validator. It passes the validator to the test function [f] *)
let wrap f _switch () =
  Tztest.with_empty_mock_sink (fun _ ->
      Lwt_utils_unix.with_tempdir "tezos_test_" (fun test_dir ->
          init_validator f test_dir _switch ()))

(** Start tests *)

(** Checks that validator emits activation and shutdown events. *)
let validator_events validator block_validator chain _switch () =
  (* activate validator and check that the corresponding event is emitted *)
  let open Lwt_syntax in
  let* r =
    Validator.activate
      ~start_prevalidator:false
      validator
      ~validator_process:block_validator
      chain
  in
  match r with
  | Error trace ->
      Format.printf "Error:\n   %a\n" pp_print_trace trace ;
      Format.print_flush () ;
      Lwt.return_unit
  | Ok _ ->
      let section =
        Some (Internal_event.Section.make_sanitized ["node"; "validator"])
      in
      let filter = Some section in
      Mock_sink.assert_has_event
        "Should have an activate_chain event"
        ?filter
        {
          level = Some Internal_event.Notice;
          section = Some section;
          name = "activate_chain";
        } ;
      Mock_sink.clear_events () ;
      (* now shutdown the validator and verify that shutdown events are emitted
        *)
      let* () = Validator.shutdown validator in
      Mock_sink.assert_has_events
        "Should have an shutdown_block_validator"
        ?filter
        Mock_sink.Pattern.
          [
            {
              level = Some Internal_event.Notice;
              section = Some section;
              name = "shutdown_chain_validator";
            };
            {
              level = Some Internal_event.Notice;
              section = Some section;
              name = "shutdown_block_validator";
            };
          ] ;
      Lwt.return_unit

(* These gates use the ordinary event-sink interface. The store and workers run
   their normal operations with a controlled wait at one observable boundary. *)
module Shutdown_test_sink = struct
  type t = unit

  let uri_scheme = "validator-shutdown-test"

  let on_event = ref (fun (_ : string) -> Lwt.return_unit)

  let configure _ = Lwt_result_syntax.return_unit

  let close () = Lwt_result_syntax.return_unit

  let should_handle ?section:_ () _ = true

  let handle (type a) () definition ?section:_ (_ : a) =
    let module Event =
      (val definition : Internal_event.EVENT_DEFINITION with type t = a)
    in
    let open Lwt_syntax in
    let* () = !on_event Event.name in
    Lwt.return_ok ()
end

let check_result = function
  | Ok value -> value
  | Error trace -> Alcotest.failf "%a" pp_print_trace trace

let register_shutdown_test_sink =
  lazy (Internal_event.All_sinks.register (module Shutdown_test_sink))

type event_gate = {
  name : string;
  entered : unit Lwt.t;
  hold : unit -> unit Lwt.t;
  release : unit -> unit;
}

let event_gate name =
  let entered, signal = Lwt.wait () in
  let released, resume = Lwt.wait () in
  let hold () =
    if Lwt.is_sleeping entered then Lwt.wakeup_later signal () ;
    released
  in
  let release () =
    if Lwt.is_sleeping released then Lwt.wakeup_later resume ()
  in
  {name; entered; hold; release}

let with_event_gates ?(timeout = 15.) gates f =
  let open Lwt_syntax in
  let scheme = Shutdown_test_sink.uri_scheme in
  Lazy.force register_shutdown_test_sink ;
  let* activated =
    Internal_event.All_sinks.activate (Uri.of_string (scheme ^ "://"))
  in
  check_result activated ;
  (Shutdown_test_sink.on_event :=
     fun name ->
       match List.find_opt (fun gate -> String.equal gate.name name) gates with
       | None -> Lwt.return_unit
       | Some gate -> gate.hold ()) ;
  Lwt.finalize
    (fun () -> Lwt_unix.with_timeout timeout f)
    (fun () ->
      (Shutdown_test_sink.on_event := fun _ -> Lwt.return_unit) ;
      List.iter (fun gate -> gate.release ()) gates ;
      let* closed =
        Internal_event.All_sinks.close
          ~except:(fun uri -> Uri.scheme uri <> Some scheme)
          ()
      in
      Lwt.return (check_result closed))

let with_chain_validator validator process chain f =
  let open Lwt_syntax in
  let db = Validator.distributed_db validator in
  let store = Store.Chain.global_store chain in
  Lwt.finalize
    (fun () ->
      let* activated =
        Validator.activate
          validator
          ~start_prevalidator:false
          ~validator_process:process
          chain
      in
      f (check_result activated) (Block_validator.running_worker ()))
    (fun () ->
      let* () = Validator.shutdown validator in
      let* () = Distributed_db.shutdown db in
      Store.close_store store)

let preapply_successor block_validator chain predecessor =
  let open Lwt_syntax in
  let encoding = Shell_test_helpers.Genesis_proto.block_header_data_encoding in
  let data =
    Data_encoding.Json.destruct
      encoding
      (`O [("block_header_data", `String "drain")])
  in
  let protocol_data = Data_encoding.Binary.to_bytes_exn encoding data in
  let timestamp = Time.Protocol.of_seconds 1L in
  let preapply () =
    Block_validator.preapply
      block_validator
      chain
      ~predecessor
      ~timestamp
      ~protocol_data
      []
  in
  let* result = preapply () in
  let shell, _ = check_result result in
  Lwt.return (Block_header.{shell; protocol_data}, preapply)

let rec until p =
  let open Lwt_syntax in
  if p () then Lwt.return_unit
  else
    let* () = Lwt.pause () in
    until p

let assert_pending label promise =
  Alcotest.(check bool) label true (Lwt.is_sleeping promise)

let check_shutdown_times_out label cv =
  let open Lwt_syntax in
  let* expired =
    Lwt.try_bind
      (fun () -> Chain_validator.shutdown ~timeout:0.05 cv)
      (fun () -> Lwt.return_false)
      (function Lwt_unix.Timeout -> Lwt.return_true | exn -> Lwt.fail exn)
  in
  Alcotest.(check bool) label true expired ;
  Lwt.return_unit

let chain_writer_shutdown validator process chain _switch () =
  let open Lwt_syntax in
  with_chain_validator validator process chain (fun cv bv ->
      let owner = Chain_validator.chain_db cv in
      let* predecessor = Store.Chain.current_head chain in
      let* header, _ = preapply_successor bv chain predecessor in
      let hash = Block_header.hash header in
      let head_gate = event_gate "set_head" in
      with_event_gates [head_gate] (fun () ->
          let* applied =
            Chain_validator.validate_block cv ~force:true hash header []
          in
          check_result applied ;
          let* () = head_gate.entered in
          let* () =
            check_shutdown_times_out "active head writer prevents shutdown" cv
          in
          Alcotest.(check bool)
            "retiring chain stopped accepting work"
            false
            (Distributed_db.is_active owner) ;
          let stopped = Chain_validator.shutdown cv in
          assert_pending "retry still waits for the head writer" stopped ;
          head_gate.release () ;
          let* () = stopped in
          let* head = Store.Chain.current_head chain in
          Alcotest.(check bool)
            "head update finished before successful shutdown"
            true
            (Block_hash.equal hash (Store.Block.hash head)) ;
          Lwt.return_unit))

let shared_writer_shutdown validator process chain _switch () =
  let open Lwt_syntax in
  with_chain_validator validator process chain (fun cv bv ->
      let owner = Chain_validator.chain_db cv in
      let db = Distributed_db.db owner in
      let chain_id = Store.Chain.chain_id chain in
      let* predecessor = Store.Chain.current_head chain in
      let* header, preapply = preapply_successor bv chain predecessor in
      let validate owner header =
        Block_validator.validate_and_apply
          bv
          ~advertise_after_validation:false
          owner
          (Block_header.hash header)
          header
          []
      in
      let writing = event_gate "store_block" in
      let completing = event_gate "validation_and_application_success" in
      with_event_gates [writing; completing] (fun () ->
          let admitted = validate owner header in
          let observer = Lwt.protected admitted in
          let* () = writing.entered in
          Lwt.cancel observer ;
          (match Lwt.state observer with
          | Lwt.Fail Lwt.Canceled -> ()
          | _ -> Alcotest.fail "request observer did not cancel") ;
          let stale = {header with protocol_data = Bytes.of_string "queued"} in
          let queued_validation = validate owner stale in
          let queued_preapply = preapply () in
          let* () =
            until (fun () ->
                List.length (Block_validator.pending_requests bv) = 2)
          in
          let alias =
            WithExceptions.Option.get
              ~loc:__LOC__
              (Distributed_db.get_chain db chain_id)
          in
          Alcotest.(check bool)
            "lookup shares the active owner"
            true
            (Distributed_db.same_instance owner alias) ;
          let stopped = Chain_validator.shutdown cv in
          let* () = until (fun () -> not (Distributed_db.is_active owner)) in
          let drained = Distributed_db.await_requests alias in
          assert_pending
            "cancelling the requester leaves the writer active"
            drained ;
          assert_pending "chain shutdown waits for its writer" stopped ;
          let* inactive_preapply = preapply () in
          (match inactive_preapply with
          | Error [Canceled] -> ()
          | _ -> Alcotest.fail "preapply accepted an inactive store") ;
          let callbacks =
            P2p_reader.
              {
                notify_branch = (fun _ _ -> ());
                notify_head = (fun _ _ _ _ -> ());
                disconnection = (fun _ -> ());
              }
          in
          let replacement = Distributed_db.activate db chain callbacks in
          Lwt.finalize
            (fun () ->
              Alcotest.(check bool)
                "reactivation creates a different owner"
                false
                (Distributed_db.same_instance owner replacement) ;
              let* () = Distributed_db.deactivate owner in
              Alcotest.(check bool)
                "deactivating an old handle preserves its replacement"
                true
                (Distributed_db.is_active replacement) ;
              writing.release () ;
              let* () = completing.entered in
              let* () = drained in
              let* () = stopped in
              (* The shared worker cannot take another request until this
                 callback returns. A FIFO drain would wait here forever. *)
              Alcotest.(check int)
                "retired queued requests still await dispatch"
                2
                (List.length (Block_validator.pending_requests bv)) ;
              let* active_result = admitted in
              (match active_result with
              | Block_validator.Valid -> ()
              | _ -> Alcotest.fail "admitted commit failed") ;
              completing.release () ;
              let* result = queued_validation in
              (match result with
              | Block_validator.Invalid [Canceled] -> ()
              | _ ->
                  Alcotest.fail "old validation was accepted after reactivation") ;
              let* result = queued_preapply in
              (match result with
              | Error [Canceled] -> ()
              | _ ->
                  Alcotest.fail "old preapply was accepted after reactivation") ;
              let* stale_lookup = validate owner header in
              (match stale_lookup with
              | Block_validator.Invalid [Canceled] -> ()
              | _ -> Alcotest.fail "old owner accepted an already known block") ;
              let* stale_public =
                Chain_validator.validate_block
                  cv
                  ~force:true
                  (Block_header.hash header)
                  header
                  []
              in
              (match stale_public with
              | Error [Canceled] -> ()
              | _ -> Alcotest.fail "retired chain accepted public validation") ;
              let* fresh = preapply () in
              let _ = check_result fresh in
              Lwt.return_unit)
            (fun () -> Distributed_db.deactivate replacement)))

let validation_precheck_shutdown entry validator process chain _switch () =
  let open Lwt_syntax in
  with_chain_validator validator process chain (fun cv bv ->
      let owner = Chain_validator.chain_db cv in
      let* predecessor = Store.Chain.current_head chain in
      let* header, _ = preapply_successor bv chain predecessor in
      let hash = Block_header.hash header in
      let* validity =
        Block_validator.validate_and_apply
          bv
          ~advertise_after_validation:false
          owner
          hash
          header
          []
      in
      (match validity with
      | Block_validator.Valid -> ()
      | _ -> Alcotest.fail "could not prepare a stored successor") ;
      let* stored = Store.Block.read_block chain hash in
      let stored = check_result stored in
      let head_gate = event_gate "set_head" in
      with_event_gates [head_gate] (fun () ->
          (* This head update is owned by the test. Neither validator holds an
             active writer, so only the suspended public read can delay stop. *)
          let setting = Store.Chain.set_head chain stored in
          Lwt.finalize
            (fun () ->
              let* () = head_gate.entered in
              let next = {header with protocol_data = Bytes.of_string "next"} in
              let hash = Block_header.hash next in
              let observed =
                match entry with
                | `Public ->
                    let* request =
                      Validator.validate_block
                        validator
                        ~chain_id:(Store.Chain.chain_id chain)
                        (Block_header.to_bytes next)
                        []
                    in
                    let* result =
                      match request with
                      | Error trace -> Lwt.return_error trace
                      | Ok (_, validation) -> validation
                    in
                    Lwt.return
                      (match result with
                      | Error [Canceled] -> true
                      | Error [Validation_errors.Inactive_chain id] ->
                          Chain_id.equal id (Store.Chain.chain_id chain)
                      | _ -> false)
                | `Chain ->
                    let* result =
                      Chain_validator.validate_block cv ~force:true hash next []
                    in
                    Lwt.return
                      (match result with
                      | Error [Canceled] -> true
                      | _ -> false)
                | `Block ->
                    let* result =
                      Block_validator.validate_and_apply
                        bv
                        ~advertise_after_validation:false
                        owner
                        hash
                        next
                        []
                    in
                    Lwt.return
                      (match result with
                      | Block_validator.Invalid [Canceled] -> true
                      | _ -> false)
              in
              assert_pending "validation precheck is suspended" observed ;
              Alcotest.(check int)
                "no request has entered the shared queue"
                0
                (List.length (Block_validator.pending_requests bv)) ;
              let* () =
                check_shutdown_times_out
                  "suspended precheck retains its owner"
                  cv
              in
              head_gate.release () ;
              let* rejected = observed in
              Alcotest.(check bool)
                "retired precheck cannot enqueue"
                true
                rejected ;
              Chain_validator.shutdown cv)
            (fun () ->
              head_gate.release () ;
              let* result = setting in
              let _ = check_result result in
              Lwt.return_unit)))

let actual_request_canceler_shutdown validator process chain _switch () =
  let open Lwt_syntax in
  with_chain_validator validator process chain (fun cv bv ->
      let owner = Chain_validator.chain_db cv in
      let* predecessor = Store.Chain.current_head chain in
      let* header, _ = preapply_successor bv chain predecessor in
      let hash = Block_header.hash header in
      let canceler = Lwt_canceler.create () in
      let applying = event_gate "seq_application_request" in
      with_event_gates [applying] (fun () ->
          let validation =
            Block_validator.validate_and_apply
              bv
              ~canceler
              ~advertise_after_validation:false
              owner
              hash
              header
              []
          in
          let* () = applying.entered in
          (* Cancel the request's actual canceler, rather than an observer of
             the queue response. The real in-process application is still held
             at its ordinary event, before it applies the block's context. *)
          let* () = Error_monad.cancel_with_exceptions canceler in
          let* () =
            check_shutdown_times_out
              "request cancellation retains the actual application"
              cv
          in
          let drained = Distributed_db.await_requests owner in
          assert_pending "inner application still owns its activation" drained ;
          let stopped = Chain_validator.shutdown cv in
          assert_pending "shutdown still joins the actual application" stopped ;
          applying.release () ;
          let* result = validation in
          (match result with
          | Block_validator.Inapplicable_after_validation [Canceled] -> ()
          | _ -> Alcotest.fail "inner cancellation result was not preserved") ;
          let* () = drained in
          let* () = stopped in
          let* committed = Store.Block.is_known_valid chain hash in
          Alcotest.(check bool)
            "canceled application did not commit the block"
            false
            committed ;
          Lwt.return_unit))

module Fork_protocol = Tezos_protocol_genesis.Protocol

let init_forking_genesis public_key directory =
  let open Lwt_syntax in
  let patch_context context =
    let* context =
      Context_ops.add context ["version"] (Bytes.of_string "genesis")
    in
    let key =
      Data_encoding.Binary.to_bytes_exn
        Tezos_crypto.Signature.V0.Public_key.encoding
        public_key
    in
    let+ context = Context_ops.add context ["genesis_key"] key in
    Ok context
  in
  let genesis =
    {Shell_test_helpers.genesis with protocol = Fork_protocol.hash}
  in
  let* result =
    Store.init
      ~store_dir:(Filename.concat directory "store")
      ~data_dir:directory
      ~history_mode:History_mode.Archive
      ~allow_testchains:true
      ~patch_context
      genesis
  in
  Lwt.return (check_result result)

(* Genesis can keep validating parent blocks while a test chain is active. *)
let bake_genesis_head parent store validator secret_key parent_heads ~action
    ~timestamp sequence =
  let open Lwt_syntax in
  let module Signature = Tezos_crypto.Signature.V0 in
  let* predecessor = Store.Chain.current_head store in
  let fitness = [Bytes.make 1 (Char.chr sequence)] in
  let command =
    match action with
    | `Fork ->
        Fork_protocol.Data.Command.Activate_testchain
          {
            protocol = Shell_test_helpers.genesis_protocol_hash;
            fitness;
            protocol_parameters = Bytes.empty;
            delay = 3600L;
          }
    | `Keep_genesis ->
        Fork_protocol.Data.Command.Activate
          {
            protocol = Fork_protocol.hash;
            fitness;
            protocol_parameters = Bytes.empty;
          }
  in
  let encode signature =
    Data_encoding.Binary.to_bytes_exn
      Fork_protocol.block_header_data_encoding
      Fork_protocol.{command; signature}
  in
  let* result =
    Block_validator.preapply
      validator
      store
      ~predecessor
      ~timestamp:(Time.Protocol.of_seconds timestamp)
      ~protocol_data:(encode Signature.zero)
      []
  in
  let shell, _ = check_result result in
  let signed =
    Signature.sign
      ~watermark:(Block_header (Store.Chain.chain_id store))
      secret_key
      (Fork_protocol.Data.Command.forge shell command)
  in
  let header = Block_header.{shell; protocol_data = encode signed} in
  let hash = Block_header.hash header in
  let* result =
    Chain_validator.validate_block parent ~force:true hash header []
  in
  check_result result ;
  let* announced = Lwt_stream.get parent_heads in
  (match announced with
  | Some (head, _) when Block_hash.equal head hash -> ()
  | _ ->
      Alcotest.fail "parent did not finish processing the requested fork head") ;
  Lwt.return hash

let retiring_child_replacement _switch () =
  let open Lwt_syntax in
  let module Signature = Tezos_crypto.Signature.V0 in
  let _, public_key, secret_key =
    Signature.generate_key ~algo:Ed25519 ~seed:(Bytes.make 32 'f') ()
  in
  let scenario validator process store _switch () =
    with_chain_validator validator process store (fun parent bv ->
        let parent_heads, head_stopper =
          Chain_validator.new_head_watcher parent
        in
        let chains, chain_stopper = Validator.chains_watcher validator in
        let bake = bake_genesis_head parent store bv secret_key parent_heads in
        Lwt.finalize
          (fun () ->
            let* first_hash = bake ~action:`Fork ~timestamp:1L 1 in
            let child =
              match Chain_validator.child parent with
              | Some child -> child
              | None ->
                  Alcotest.fail
                    "first signed fork did not start a child validator"
            in
            let child_store = Chain_validator.chain_store child in
            let child_id = Store.Chain.chain_id child_store in
            let owner = Chain_validator.chain_db child in
            let* old = Store.Chain.testchain store in
            let old =
              match old with
              | Some tc -> tc
              | None ->
                  Alcotest.fail "first fork has no active test-chain store"
            in
            Alcotest.(check bool)
              "first fork owns the child store"
              true
              (Block_hash.equal
                 first_hash
                 (Store.Chain.testchain_forked_block old)
              && Store.Chain.testchain_store old == child_store) ;
            let gate = event_gate "previously_validated_and_applied" in
            let first_check_gate =
              {
                gate with
                hold =
                  (fun () ->
                    if Lwt.is_sleeping gate.entered then gate.hold ()
                    else Lwt.return_unit);
              }
            in
            let check_retained () =
              let* active = Store.Chain.testchain store in
              (match (active, Chain_validator.child parent) with
              | Some tc, Some worker when tc == old && worker == child -> ()
              | _ ->
                  Alcotest.fail
                    "replacement lost the retiring child or its store") ;
              Alcotest.(check bool)
                "retiring owner stopped accepting work"
                false
                (Distributed_db.is_active owner) ;
              (match Chain_validator.status parent with
              | Tezos_base.Worker_types.Running _ -> ()
              | _ -> Alcotest.fail "child retirement stopped the parent") ;
              Lwt.return_unit
            in
            Lwt.finalize
              (fun () ->
                with_event_gates ~timeout:60. [first_check_gate] (fun () ->
                    let* known = Store.Chain.current_head child_store in
                    (* This public request holds the admission acquired for its
                     known-valid lookup. The lookup has released chain state
                     and has not enqueued any work on the shared validator. *)
                    let checking =
                      Block_validator.validate_and_apply
                        bv
                        ~advertise_after_validation:false
                        owner
                        (Store.Block.hash known)
                        (Store.Block.header known)
                        []
                    in
                    Lwt.finalize
                      (fun () ->
                        let* () = gate.entered in
                        assert_pending
                          "known-valid child caller stays admitted"
                          checking ;
                        (* The fork expires at 3601. This ordinary parent head
                         transitions the first fork from Forking to Running;
                         its expiry initiates retirement in both versions. *)
                        let* _ =
                          bake ~action:`Keep_genesis ~timestamp:3602L 2
                        in
                        let* parent_head = Store.Chain.current_head store in
                        let* status =
                          Store.Block.testchain_status store parent_head
                        in
                        (match check_result status with
                        | Running {expiration; _}, Some forked
                          when Block_hash.equal forked first_hash
                               && Time.Protocol.(
                                    expiration
                                    < Store.Block.timestamp parent_head) ->
                            ()
                        | _ ->
                            Alcotest.fail
                              "expiry head did not refer to the original fork") ;
                        let* () = check_retained () in
                        let* competing =
                          bake ~action:`Fork ~timestamp:3603L 3
                        in
                        Alcotest.(check bool)
                          "new fork has a different genesis block"
                          false
                          (Block_hash.equal first_hash competing) ;
                        let* () = check_retained () in
                        let removals =
                          List.fold_left
                            (fun count (id, active) ->
                              if Chain_id.equal id child_id && not active then
                                count + 1
                              else count)
                            0
                            (Lwt_stream.get_available chains)
                        in
                        Alcotest.(check int)
                          "child deactivation announced once"
                          1
                          removals ;
                        gate.release () ;
                        let* validity = checking in
                        (match validity with
                        | Block_validator.Valid -> ()
                        | _ ->
                            Alcotest.fail "admitted known-valid result was lost") ;
                        let* fork = bake ~action:`Fork ~timestamp:3604L 4 in
                        let* slot = Store.Chain.testchain store in
                        let tc, replacement =
                          match (slot, Chain_validator.child parent) with
                          | Some tc, Some worker -> (tc, worker)
                          | _ ->
                              Alcotest.fail
                                "replacement fork has no child store or worker"
                        in
                        let replacement_store =
                          Chain_validator.chain_store replacement
                        in
                        Alcotest.(check bool)
                          "new child worker owns the replacement store"
                          true
                          (replacement != child && tc != old
                          && Store.Chain.testchain_store tc == replacement_store
                          ) ;
                        Alcotest.(check bool)
                          "replacement store records the requested fork"
                          true
                          (Block_hash.equal
                             fork
                             (Store.Chain.testchain_forked_block tc)) ;
                        let* head = Store.Chain.current_head store in
                        let* context = Store.Block.context store head in
                        let context = check_result context in
                        let genesis =
                          Context_ops.compute_testchain_genesis context fork
                        in
                        let expected =
                          Context_ops.compute_testchain_chain_id context genesis
                        in
                        Alcotest.(check bool)
                          "active child is the requested demo protocol chain"
                          true
                          (Chain_id.equal
                             expected
                             (Store.Chain.chain_id replacement_store)
                          && Protocol_hash.equal
                               (Store.Chain.genesis replacement_store).protocol
                               Shell_test_helpers.genesis_protocol_hash
                          && Distributed_db.is_active
                               (Chain_validator.chain_db replacement)) ;
                        Lwt.return_unit)
                      (fun () ->
                        gate.release () ;
                        let* _ = Lwt.protected checking in
                        Lwt.return_unit)))
              (fun () ->
                (* Own this original handle even when the assertion under test
                 reports that the parent has dropped it. *)
                gate.release () ;
                Chain_validator.shutdown child))
          (fun () ->
            Lwt_watcher.shutdown head_stopper ;
            Lwt_watcher.shutdown chain_stopper ;
            Lwt.return_unit))
  in
  Tztest.with_empty_mock_sink (fun () ->
      Lwt_utils_unix.with_tempdir "tezos-child-retirement" (fun directory ->
          Lwt_unix.with_timeout 90. (fun () ->
              init_validator
                ~init_chain:(init_forking_genesis public_key)
                ~start_testchain:true
                scenario
                directory
                _switch
                ())))

let tests =
  [
    Alcotest_lwt.test_case "validator_events" `Quick (wrap validator_events);
    Alcotest_lwt.test_case
      "retiring child is retried after a competing fork"
      `Slow
      retiring_child_replacement;
    Alcotest_lwt.test_case
      "chain head writer shutdown"
      `Quick
      (wrap chain_writer_shutdown);
    Alcotest_lwt.test_case
      "shared block writer shutdown"
      `Quick
      (wrap shared_writer_shutdown);
    Alcotest_lwt.test_case
      "actual request canceler shutdown"
      `Quick
      (wrap actual_request_canceler_shutdown);
    Alcotest_lwt.test_case
      "chain validation precheck shutdown"
      `Quick
      (wrap (validation_precheck_shutdown `Chain));
    Alcotest_lwt.test_case
      "block validation precheck shutdown"
      `Quick
      (wrap (validation_precheck_shutdown `Block));
    Alcotest_lwt.test_case
      "public predecessor precheck shutdown"
      `Quick
      (wrap (validation_precheck_shutdown `Public));
  ]

let () =
  Alcotest_lwt.run ~__FILE__ "tezos-shell" [("test validator", tests)]
  |> Lwt_main.run
