(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Protocol
   Invocation:   dune exec tezt/tests/main.exe -- --file client_bls.ml
   Subject:      Test BLS client commands.
*)

let team = Tag.layer1

let sign_with_keys client op_json keys =
  let* op_hex =
    let* op_hex =
      Client.RPC.call client
      @@ RPC.post_chain_block_helpers_forge_operations ~data:(Data op_json) ()
    in
    return (`Hex (JSON.as_string op_hex))
  in
  return
  @@ List.map
       (fun signer ->
         Account.sign_bytes
           ~watermark:Generic_operation
           ~signer
           (Hex.to_bytes op_hex)
         |> Tezos_crypto.Signature.to_b58check)
       keys

let forge_signed_operation op_json signature client =
  let signed_op_json =
    match op_json with
    | `O l -> `O (l @ [("signature", `String signature)])
    | _ -> assert false
  in
  Client.RPC.call client
  @@ RPC.post_chain_block_helpers_forge_signed_operations
       ~data:(Data signed_op_json)
       ()
  |> Lwt.map JSON.as_string

let inject_operation_with_keys aggregate_bls_signatures client op_json keys =
  let* signatures = sign_with_keys client op_json keys in
  let* aggregated_signature = aggregate_bls_signatures client signatures in
  let* signed_op = forge_signed_operation op_json aggregated_signature client in
  let* _ =
    Client.RPC.call client
    @@ RPC.post_injection_operation (Data (`String signed_op))
  in
  unit

let test_bls_multisig_stake ~kind aggregate_bls_public_keys
    aggregate_bls_signatures =
  Protocol.register_test
    ~__FILE__
    ~title:(sf "Multisig a stake operation using BLS (%s)" kind)
    ~tags:[team; kind; "bls"; "aggregate"; "stake"]
    ~supports:Protocol.(From_protocol 23)
  @@ fun protocol ->
  let* _node, client =
    let nodes_args =
      Node.
        [Synchronisation_threshold 0; History_mode Archive; No_bootstrap_peers]
    in
    Client.init_with_protocol `Client ~protocol ~nodes_args ()
  in
  (* Create 3 keys and the group's public key. *)
  let* key1 = Client.gen_and_show_keys ~sig_alg:"bls" client in
  let* key2 = Client.gen_and_show_keys ~sig_alg:"bls" client in
  let* key3 = Client.gen_and_show_keys ~sig_alg:"bls" client in
  let keys = [key1; key2; key3] in
  let* group_pk =
    aggregate_bls_public_keys
      client
      [key1.public_key; key2.public_key; key3.public_key]
  in
  (* Craft an operation where the source is the group's public key. *)
  let staker_pk =
    Tezos_crypto.Signature.Bls.Public_key.of_b58check_exn group_pk
  in
  let staker_pkh =
    Tezos_crypto.Signature.Bls.Public_key.hash staker_pk
    |> Tezos_crypto.Signature.Bls.Public_key_hash.to_b58check
  in
  let staker_pk : Tezos_crypto.Signature.public_key =
    Tezos_crypto.Signature.Bls staker_pk
  in
  (* We build a fake {!Account} just to use the helpers defined by
     {!Operation.Manager}. *)
  let fake_staker_account =
    Account.
      {
        alias = "";
        public_key_hash = staker_pkh;
        public_key = Tezos_crypto.Signature.Public_key.to_b58check staker_pk;
        secret_key = Encrypted "";
      }
  in
  (* Transfer funds to the group's public key to inject transactions. *)
  let* () =
    Client.transfer
      ~burn_cap:Tez.one
      ~amount:(Tez.of_int 5)
      ~giver:Constant.bootstrap1.alias
      ~receiver:fake_staker_account.public_key_hash
      client
  in
  let* () = Client.bake_for_and_wait client in
  (* Reveal the group's public key. *)
  let* reveal =
    let open Operation in
    let* counter =
      let* json_counter =
        Client.RPC.call client
        @@ RPC.get_chain_block_context_contract_counter
             ~id:fake_staker_account.public_key_hash
             ()
      in
      return (JSON.as_int json_counter)
    in
    let* branch = Manager.get_branch client in
    let* operation =
      Manager.(
        operation
          ~branch
          [
            make
              ~source:fake_staker_account
              ~counter:(counter + 1)
              ~fee:2000
              ~gas_limit:3000
            @@ reveal fake_staker_account;
          ]
          client)
    in
    return (json operation)
  in
  let* () =
    inject_operation_with_keys aggregate_bls_signatures client reveal keys
  in
  let* () = Client.bake_for_and_wait client in
  (* Set delegate. *)
  let* delegate =
    let open Operation in
    let* counter =
      let* json_counter =
        Client.RPC.call client
        @@ RPC.get_chain_block_context_contract_counter
             ~id:fake_staker_account.public_key_hash
             ()
      in
      return (JSON.as_int json_counter)
    in
    let* branch = Manager.get_branch client in
    let* operation =
      Manager.(
        operation
          ~branch
          [
            make
              ~source:fake_staker_account
              ~counter:(counter + 1)
              ~fee:2000
              ~gas_limit:3000
            @@ delegation ~delegate:fake_staker_account ();
          ]
          client)
    in
    return (json operation)
  in
  let* () =
    inject_operation_with_keys aggregate_bls_signatures client delegate keys
  in
  let* () = Client.bake_for_and_wait client in
  (* Stake. *)
  let* stake =
    let open Operation in
    let* counter =
      let* json_counter =
        Client.RPC.call client
        @@ RPC.get_chain_block_context_contract_counter
             ~id:fake_staker_account.public_key_hash
             ()
      in
      return (JSON.as_int json_counter)
    in
    let* branch = Manager.get_branch client in
    let* operation =
      Manager.(
        operation
          ~branch
          [
            make
              ~source:fake_staker_account
              ~counter:(counter + 1)
              ~fee:2000
              ~gas_limit:3000
            @@ call
                 ~dest:fake_staker_account.public_key_hash
                 ~amount:1
                 ~entrypoint:"stake"
                 ();
          ]
          client)
    in
    return (json operation)
  in
  let* () =
    inject_operation_with_keys aggregate_bls_signatures client stake keys
  in
  let* () = Client.bake_for_and_wait client in
  unit

let test_bls_multisig_via_client =
  test_bls_multisig_stake
    ~kind:"client"
    Client.aggregate_bls_public_keys
    Client.aggregate_bls_signatures

let test_bls_multisig_via_rpc =
  test_bls_multisig_stake
    ~kind:"rpc"
    (fun client pkeys ->
      let* aggregated_pk =
        Client.RPC.call client
        @@ RPC.post_chain_block_helpers_bls_aggregate_public_keys pkeys
      in
      return (JSON.as_string aggregated_pk))
    (fun client sigs ->
      let* aggregated_signature =
        Client.RPC.call client
        @@ RPC.post_chain_block_helpers_bls_aggregate_signatures sigs
      in
      return (JSON.as_string aggregated_signature))

let register ~protocols =
  test_bls_multisig_via_client protocols ;
  test_bls_multisig_via_rpc protocols
