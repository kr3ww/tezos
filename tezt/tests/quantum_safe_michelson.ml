(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Protocol (Michelson, quantum resistance)
   Invocation:   dune exec tezt/tests/main.exe -- --file quantum_safe_michelson.ml
   Subject:      When the [quantum_resistance_enable] feature flag is on, the
                 protocol rejects origination of contracts using
                 non-quantum-resistant Michelson operations (BLS12-381 pairings
                 and arithmetic, Sapling, timelock) and non-quantum-resistant
                 signature-algorithm literals; when off, behaviour is unchanged.
*)

let team = Tag.layer1

(* [quantum_resistance_enable] only exists in Alpha; restrict in [register]. *)
let register_test = Protocol.register_test

(* Contracts exercising each non-quantum-resistant operation/type. *)
let pairing_check_contract =
  "parameter (list (pair bls12_381_g1 bls12_381_g2)); storage bool; code { \
   CAR; PAIRING_CHECK; NIL operation; PAIR }"

let bls_add_contract =
  "parameter (pair bls12_381_g1 bls12_381_g1); storage bls12_381_g1; code { \
   CAR; UNPAIR; ADD; NIL operation; PAIR }"

let sapling_contract =
  "parameter unit; storage (sapling_state 8); code { CDR; NIL operation; PAIR }"

let timelock_contract =
  "parameter unit; storage chest; code { CDR; NIL operation; PAIR }"

let non_qr_key_contract =
  (* A non-quantum-resistant (tz1/Ed25519) public-key literal. *)
  Printf.sprintf
    "parameter unit; storage unit; code { DROP; PUSH key %S; DROP; UNIT; NIL \
     operation; PAIR }"
    Constant.bootstrap1.public_key

(* Retained: CHECK_SIGNATURE and the key/signature types stay usable. *)
let check_signature_contract =
  "parameter (pair key (pair signature bytes)); storage bool; code { CAR; \
   UNPAIR; DIP { UNPAIR }; CHECK_SIGNATURE; NIL operation; PAIR }"

let plain_contract =
  "parameter unit; storage unit; code { CDR; NIL operation; PAIR }"

let init_client ~quantum_resistance_enable protocol =
  let* parameter_file =
    (* Sandbox constants so a single bootstrap can bake (consensus threshold 0). *)
    Protocol.write_parameter_file
      ~base:(Either.Right (protocol, Some Constants_sandbox))
      [(["quantum_resistance_enable"], `Bool quantum_resistance_enable)]
  in
  Client.init_with_protocol ~parameter_file `Client ~protocol ()

let expect_origination_rejected client ~alias ~init ?msg prg =
  let process =
    Client.spawn_originate_contract
      ~alias
      ~amount:Tez.zero
      ~src:Constant.bootstrap1.alias
      ~prg
      ~init
      ~burn_cap:(Tez.of_int 10)
      client
  in
  Process.check_error ~exit_code:1 ?msg process

let originate_ok client ~alias ~init prg =
  let* _addr =
    Client.originate_contract
      ~alias
      ~amount:Tez.zero
      ~src:Constant.bootstrap1.alias
      ~prg
      ~init
      ~burn_cap:(Tez.of_int 10)
      client
  in
  (* Bake so the injected manager operation leaves the mempool before the next
     origination from the same source (only one manager op per mempool). *)
  Client.bake_for_and_wait client

(* With the flag enabled, every quantum-vulnerable origination is refused,
   while retained operations (hashing, CHECK_SIGNATURE, plain code) still
   originate. *)
let test_enabled_rejects =
  register_test
    ~__FILE__
    ~title:"quantum resistance: vulnerable operations rejected when enabled"
    ~tags:[team; "michelson"; "quantum"; "quantum_resistance"]
    ~uses:(fun _ -> [Constant.octez_node])
  @@ fun protocol ->
  let* _node, client = init_client ~quantum_resistance_enable:true protocol in
  let* () =
    expect_origination_rejected
      client
      ~alias:"qr_pairing"
      ~init:"False"
      pairing_check_contract
  in
  let* () =
    expect_origination_rejected
      client
      ~alias:"qr_bls_add"
      ~init:"Unit"
      bls_add_contract
  in
  let* () =
    expect_origination_rejected
      client
      ~alias:"qr_sapling"
      ~init:"{}"
      sapling_contract
  in
  let* () =
    expect_origination_rejected
      client
      ~alias:"qr_timelock"
      ~init:"Unit"
      timelock_contract
  in
  let* () =
    expect_origination_rejected
      client
      ~alias:"qr_key_literal"
      ~init:"Unit"
      ~msg:(rex "[Qq]uantum")
      non_qr_key_contract
  in
  (* Retained operations still originate. *)
  let* () = originate_ok client ~alias:"qr_plain" ~init:"Unit" plain_contract in
  let* () =
    originate_ok
      client
      ~alias:"qr_check_sig"
      ~init:"False"
      check_signature_contract
  in
  unit

(* With the flag disabled (default), the same contracts originate as today. *)
let test_disabled_unchanged =
  register_test
    ~__FILE__
    ~title:"quantum resistance: behaviour unchanged when disabled"
    ~tags:[team; "michelson"; "quantum"; "quantum_resistance"]
    ~uses:(fun _ -> [Constant.octez_node])
  @@ fun protocol ->
  let* _node, client = init_client ~quantum_resistance_enable:false protocol in
  let* () =
    originate_ok
      client
      ~alias:"noqr_pairing"
      ~init:"False"
      pairing_check_contract
  in
  let* () =
    originate_ok client ~alias:"noqr_sapling" ~init:"{}" sapling_contract
  in
  unit

let register ~protocols =
  let protocols = List.filter (fun p -> p = Protocol.Alpha) protocols in
  test_enabled_rejects protocols ;
  test_disabled_unchanged protocols
