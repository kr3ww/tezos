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
   Customizable slot range at key generation (--slot-start / --slot-end)
   --------------------------------------------------------------------------- *)

(** Read the public key hash registered for [alias]. *)
let read_pkh client alias =
  let* key = Client.show_address ~alias client in
  Lwt.return key.Account.public_key_hash

(** Generating an XMSS key with an explicit slot range succeeds and yields a
    [tz6] key. *)
let test_gen_keys_custom_slot_range =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: gen keys with explicit --slot-start/--slot-end"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ =
    Client.gen_keys ~alias:"k" ~sig_alg:"xmss" ~slot_start:0 ~slot_end:7 client
  in
  let* pkh = read_pkh client "k" in
  Check.(
    (String.sub pkh 0 3 = "tz6")
      string
      ~error_msg:"Expected an XMSS (tz6) key, got %L") ;
  unit

(** The slot range is genuinely baked into the key: a key generated for slots
    [0..1] can be used for exactly two signings; the third signing requests
    slot 2, which is outside the range, and must fail. *)
let test_slot_end_bounds_signing =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: signing past --slot-end fails"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ =
    Client.gen_keys ~alias:"k" ~sig_alg:"xmss" ~slot_start:0 ~slot_end:1 client
  in
  (* Slots 0 and 1 are valid. *)
  let* _ = Client.sign_message client ~src:"k" "message 0" in
  let* _ = Client.sign_message client ~src:"k" "message 1" in
  let* slot = read_xmss_slot client "k" in
  Check.(
    (slot = 2l) int32 ~error_msg:"Expected slot 2 after two signings, got %L") ;
  (* Slot 2 is outside [0, 1]: signing must fail. *)
  let p = Client.spawn_sign_message client ~src:"k" "message 2" in
  Process.check_error p

(** A key generated with [slot_start > 0] must be immediately usable: the
    wallet signing counter is seeded to [slot_start] at generation time, so the
    first signature targets a slot within the key's range and succeeds. *)
let test_slot_start_seeds_counter =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: slot-start > 0 seeds the wallet counter"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ =
    Client.gen_keys ~alias:"k" ~sig_alg:"xmss" ~slot_start:5 ~slot_end:20 client
  in
  (* Counter must start at slot_start (5), not 0. *)
  let* slot = read_xmss_slot client "k" in
  Check.(
    (slot = 5l)
      int32
      ~error_msg:"Expected counter seeded to slot-start 5, got %L") ;
  (* And the key must actually be signable from that slot. *)
  let* _sig = Client.sign_message client ~src:"k" "message" in
  let* slot = read_xmss_slot client "k" in
  Check.(
    (slot = 6l) int32 ~error_msg:"Expected slot 6 after one signing, got %L") ;
  unit

(** Inverting the range (slot-start > slot-end) is rejected with a clear
    error. *)
let test_slot_range_inverted_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: inverted --slot-start/--slot-end is rejected"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let p =
    Client.spawn_command
      client
      [
        "gen";
        "keys";
        "k";
        "--sig";
        "xmss";
        "--slot-start";
        "9";
        "--slot-end";
        "4";
      ]
  in
  Process.check_error ~msg:(rex "must not be greater than") p

(** The slot options only apply to XMSS keys; supplying them with another
    algorithm is rejected rather than silently ignored. *)
let test_slot_flags_rejected_for_non_xmss =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: --slot-* rejected for non-XMSS algorithms"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let p =
    Client.spawn_command
      client
      ["gen"; "keys"; "k"; "--sig"; "ed25519"; "--slot-end"; "4"]
  in
  Process.check_error ~msg:(rex "only apply to XMSS keys") p

(* ---------------------------------------------------------------------------
   Registration
   --------------------------------------------------------------------------- *)

let register_protocol_independent () =
  (* Key generation works with any protocol; signing requires V4 (alpha). *)
  test_slot_starts_at_zero Protocol.all ;
  test_slot_increments_on_each_sign [Protocol.Alpha] ;
  test_slot_persists_across_process_restarts [Protocol.Alpha] ;
  test_non_canonical_signing_consumes_slot [Protocol.Alpha] ;
  test_same_message_signed_twice_yields_different_signatures [Protocol.Alpha] ;
  test_gen_keys_custom_slot_range Protocol.all ;
  test_slot_range_inverted_rejected Protocol.all ;
  test_slot_flags_rejected_for_non_xmss Protocol.all ;
  test_slot_end_bounds_signing [Protocol.Alpha] ;
  test_slot_start_seeds_counter [Protocol.Alpha]
