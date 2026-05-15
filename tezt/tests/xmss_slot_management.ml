(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Signer / XMSS slot state management
    Invocation:   dune exec tezt/tests/main.exe -- --file xmss_slot_management.ml
    Subject:      Verify that XMSS signing slots are allocated monotonically,
                  persisted to disk across process restarts, and that non-
                  canonical signings (operations that never reach the chain)
                  still consume slots. *)

(* ---------------------------------------------------------------------------
   Helpers
   --------------------------------------------------------------------------- *)

(** Resolve the sk URI stored in [secret_keys] for [alias]. *)
let read_sk_uri client alias =
  let path = Filename.concat (Client.base_dir client) "secret_keys" in
  if not (Sys.file_exists path) then None
  else
    let content = In_channel.input_all (open_in path) in
    let json = JSON.parse ~origin:"secret_keys" content in
    JSON.as_list json
    |> List.find_map (fun entry ->
           let name = JSON.get "name" entry |> JSON.as_string in
           if name = alias then Some (JSON.get "value" entry |> JSON.as_string)
           else None)

(** Read the current XMSS slot counter for [alias] from the wallet's
    [xmss_slots] JSON file.  The slot value is the next slot to be used
    (i.e., the number of signings performed so far).  Returns [0l] when the
    file does not exist or when the key has never been used for signing. *)
let read_xmss_slot client alias =
  let slots_path = Filename.concat (Client.base_dir client) "xmss_slots" in
  if not (Sys.file_exists slots_path) then Lwt.return 0l
  else
    match read_sk_uri client alias with
    | None -> Lwt.return 0l
    | Some uri_str ->
        let content = In_channel.input_all (open_in slots_path) in
        let json = JSON.parse ~origin:"xmss_slots" content in
        let slot =
          JSON.as_list json
          |> List.find_map (fun entry ->
                 let u = JSON.get "uri" entry |> JSON.as_string in
                 if u = uri_str then
                   Some (JSON.get "slot" entry |> JSON.as_int32)
                 else None)
          |> Option.value ~default:0l
        in
        Lwt.return slot

(** [sign_n client alias n] signs [n] distinct messages and returns the
    signature strings. *)
let sign_n client alias n =
  Lwt_list.map_s
    (fun i -> Client.sign_message client ~src:alias (sf "message %d" i))
    (List.init n Fun.id)

(* ---------------------------------------------------------------------------
   Tests
   --------------------------------------------------------------------------- *)

let test_slot_starts_at_zero =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: initial value is 0"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ = Client.gen_keys ~alias:"k" ~sig_alg:"xmss" client in
  let* slot = read_xmss_slot client "k" in
  Check.((slot = 0l) int32 ~error_msg:"Expected initial slot 0, got %L") ;
  unit

let test_slot_increments_on_each_sign =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: increments by 1 after each signing operation"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ = Client.gen_keys ~alias:"k" ~sig_alg:"xmss" client in
  let n = 5 in
  let* _ =
    Lwt_list.fold_left_s
      (fun expected_slot i ->
        let* _sig = Client.sign_message client ~src:"k" (sf "message %d" i) in
        let* slot = read_xmss_slot client "k" in
        Check.(
          (slot = expected_slot)
            int32
            ~error_msg:
              (sf "After %d signing(s), expected slot %%R, got %%L" (i + 1))) ;
        Lwt.return (Int32.succ expected_slot))
      1l
      (List.init n Fun.id)
  in
  unit

(** Each call to [Client.sign_message] spawns a fresh [octez-client] process.
    This test verifies that the slot counter survives across process
    boundaries — i.e., is truly persisted to disk, not held in memory. *)
let test_slot_persists_across_process_restarts =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: persists across octez-client process restarts"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ = Client.gen_keys ~alias:"k" ~sig_alg:"xmss" client in
  (* Each sign_message call is a separate process invocation.  If the slot
     were held only in memory it would reset to 0 on every call and the
     final value would be 1 instead of 3. *)
  let* _ = sign_n client "k" 3 in
  let* slot = read_xmss_slot client "k" in
  Check.(
    (slot = 3l)
      int32
      ~error_msg:"Expected slot 3 after 3 separate process invocations, got %L") ;
  unit

(** Signing a message with [sign message] is a purely local operation: the
    produced signature is printed but the operation is never submitted to the
    chain.  The slot must still be consumed — XMSS state tracks all signing
    events, not just canonical ones. *)
let test_non_canonical_signing_consumes_slot =
  Protocol.register_test
    ~__FILE__
    ~title:
      "XMSS slot: non-canonical signing (no chain submission) still increments \
       slot"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ = Client.gen_keys ~alias:"k" ~sig_alg:"xmss" client in
  (* sign message is local-only; nothing reaches the chain. *)
  let* _sig = Client.sign_message client ~src:"k" "will not be submitted" in
  let* slot = read_xmss_slot client "k" in
  Check.(
    (slot = 1l)
      int32
      ~error_msg:
        "Non-canonical signing must still increment the slot counter, got %L") ;
  unit

(** Signing the same message twice must produce different signatures: each
    signing uses a different slot, so the raw bytes differ. *)
let test_same_message_signed_twice_yields_different_signatures =
  Protocol.register_test
    ~__FILE__
    ~title:
      "XMSS slot: same message signed twice yields distinct signatures \
       (different slots)"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ = Client.gen_keys ~alias:"k" ~sig_alg:"xmss" client in
  let* sig1 = Client.sign_message client ~src:"k" "hello" in
  let* sig2 = Client.sign_message client ~src:"k" "hello" in
  if sig1 = sig2 then
    Test.fail
      "Two signings of the same message produced identical signatures — slot \
       reuse detected!" ;
  unit

(* ---------------------------------------------------------------------------
   Registration
   --------------------------------------------------------------------------- *)

let register_protocol_independent () =
  (* Key generation works with any protocol; signing requires V4 (alpha). *)
  test_slot_starts_at_zero Protocol.all ;
  test_slot_increments_on_each_sign [Protocol.Alpha] ;
  test_slot_persists_across_process_restarts [Protocol.Alpha] ;
  test_non_canonical_signing_consumes_slot [Protocol.Alpha] ;
  test_same_message_signed_twice_yields_different_signatures [Protocol.Alpha]
