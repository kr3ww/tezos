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
    Subject:      Verify that XMSS signing slots are allocated monotonically
                  and persisted to disk across process restarts, that signing
                  refuses to proceed when the slot counter is lost, and that a
                  high-watermark signer claims slots without deadlocking. *)

(* ---------------------------------------------------------------------------
   Helpers
   --------------------------------------------------------------------------- *)

(** Resolve the sk URI stored in the [secret_keys] file of the wallet at
    [base_dir] for [alias]. *)
let read_sk_uri base_dir alias =
  let path = Filename.concat base_dir "secret_keys" in
  if not (Sys.file_exists path) then None
  else
    let content = In_channel.input_all (open_in path) in
    let json = JSON.parse ~origin:"secret_keys" content in
    JSON.as_list json
    |> List.find_map (fun entry ->
           let name = JSON.get "name" entry |> JSON.as_string in
           if name = alias then Some (JSON.get "value" entry |> JSON.as_string)
           else None)

(** Read the current XMSS slot counter for [alias] from the [xmss_slots] JSON
    file of the wallet at [base_dir] (a client's or a signer's).  The slot
    value is the next slot to be used (i.e., the number of signings performed
    so far).  Returns [0l] when the file does not exist or when the key has
    never been used for signing. *)
let read_xmss_slot base_dir alias =
  let slots_path = Filename.concat base_dir "xmss_slots" in
  if not (Sys.file_exists slots_path) then Lwt.return 0l
  else
    match read_sk_uri base_dir alias with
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
  let* slot = read_xmss_slot (Client.base_dir client) "k" in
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
        let* slot = read_xmss_slot (Client.base_dir client) "k" in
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
     were held only in memory, the on-disk counter would not be 3 after three
     calls. *)
  let* _ = sign_n client "k" 3 in
  let* slot = read_xmss_slot (Client.base_dir client) "k" in
  Check.(
    (slot = 3l)
      int32
      ~error_msg:"Expected slot 3 after 3 separate process invocations, got %L") ;
  unit

(** Losing or truncating the [xmss_slots] file must not silently restart the
    counter at 0: the key's already-consumed slots would be signed again, and
    XMSS slot reuse breaks the one-time key. Signing has to fail instead. *)
let test_missing_slot_entry_refuses_to_sign =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: signing fails when the slot counter is missing"
    ~tags:["xmss"; "slot"; "crypto"]
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  let* _ = Client.gen_keys ~alias:"k" ~sig_alg:"xmss" client in
  let* _ = sign_n client "k" 2 in
  (* Simulate a wallet restored without its slot counter. *)
  let slots_path = Filename.concat (Client.base_dir client) "xmss_slots" in
  Sys.remove slots_path ;
  let process =
    Client.spawn_sign_message client ~src:"k" "message after slot loss"
  in
  let* () =
    Process.check_error ~msg:(rex "Corrupted XMSS signing state") process
  in
  unit

(** A signer run with [--check-high-watermark] signs (pre)attestations while
    holding the wallet lock, and claiming an XMSS slot takes that same,
    non-reentrant lock. Signing through that path must neither deadlock nor
    skip the slot claim. *)
let test_signer_high_watermark_claims_slots =
  Protocol.register_test
    ~__FILE__
    ~title:"XMSS slot: high-watermark signer claims slots without deadlocking"
    ~tags:["xmss"; "slot"; "crypto"; "signer"; "highwatermark"]
    ~uses:(fun _ -> [Constant.octez_signer])
    ~supports:Protocol.Any_protocol
  @@ fun protocol ->
  let* signer = Signer.init ~keys:[] ~check_highwatermark:true () in
  let alias = "k" in
  let* () =
    Signer.spawn_command
      signer
      ["gen"; "keys"; alias; "--sig"; "xmss"; "--xmss-slot-end"; "15"]
    |> Process.check
  in
  let* public_key_hash = Signer.show_address ~alias signer in
  let* client = Client.init_mockup ~protocol () in
  let* () =
    Client.import_signer_key
      client
      ~alias
      ~public_key_hash
      ~signer:(Signer.uri signer)
  in
  (* <watermark(1)><chain_id(4)><branch(32)><kind(1)><slot(2)><level(4)>
     <round(4)>: the prefix the signer parses to check the high watermark. *)
  let consensus_payload ~watermark ~kind =
    "0x" ^ watermark ^ "7a06a770" ^ String.make 64 '0' ^ kind ^ "0000"
    ^ "00000001" ^ "00000000"
  in
  let sign ~what data =
    let process = Client.spawn_sign_bytes ~signer:alias ~data client in
    let timeout = 60. in
    Lwt.pick
      [
        Process.check process;
        (let* () = Lwt_unix.sleep timeout in
         Test.fail
           "Signing %s through a high-watermark signer did not complete within \
            %.0fs"
           what
           timeout);
      ]
  in
  let* () =
    sign ~what:"a preattestation" (consensus_payload ~watermark:"12" ~kind:"14")
  in
  let* () =
    sign ~what:"an attestation" (consensus_payload ~watermark:"13" ~kind:"15")
  in
  let* slot = read_xmss_slot (Signer.base_dir signer) alias in
  Check.(
    (slot = 2l)
      int32
      ~error_msg:"Expected slot %R after two consensus signatures, got %L") ;
  unit

(* ---------------------------------------------------------------------------
   Registration
   --------------------------------------------------------------------------- *)

let register_protocol_independent () =
  (* Key generation works with any protocol; signing requires V4 (alpha). *)
  test_slot_starts_at_zero Protocol.all ;
  test_slot_increments_on_each_sign [Protocol.Alpha] ;
  test_slot_persists_across_process_restarts [Protocol.Alpha] ;
  test_missing_slot_entry_refuses_to_sign [Protocol.Alpha] ;
  test_signer_high_watermark_claims_slots [Protocol.Alpha]
