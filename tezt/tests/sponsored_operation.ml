(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Marigold <contact@marigold.dev>                        *)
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

(* Testing
   -------
   Component:    Sponsored Operation
   Invocation:   dune exec tezt/tests/main.exe -- --file sponsored_operation.ml
   Subject:      Regression tests for sponsored operatio, where
                  sponsor pays the fees for originating the contract.
*)

let hooks = Tezos_regression.hooks

let setup_node protocol =
  let base = Either.right (protocol, None) in
  let* parameter_file =
    Protocol.write_parameter_file
      ~base
      [(["sponsored_operations_enable"], `Bool true)]
  in
  let nodes_args =
    Node.[Synchronisation_threshold 0; History_mode Archive; No_bootstrap_peers]
  in
  let* node, client =
    Client.init_with_protocol ~parameter_file `Client ~protocol ~nodes_args ()
  in
  return (node, client)

let check_revealed ~__LOC__ client key ~revealed =
  let* res =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_manager_key
         ~id:key.Account.public_key_hash
         ()
  in
  let is_revealed = not (JSON.is_null res) in
  if is_revealed && JSON.as_string res <> key.public_key then
    Test.fail
      ~__LOC__
      "Bad revealed public key: %s but should be %s"
      (JSON.as_string res)
      key.public_key ;
  if is_revealed == revealed then
    Log.info " - Public key is %srevealed." (if is_revealed then "" else "not ")
  else
    Test.fail
      ~__LOC__
      "should_be_revealed = %b but is_revealed = %b"
      revealed
      is_revealed ;
  unit

let test_sponsored_operation =
  Protocol.register_test
    ~__FILE__
    ~title:"Sponsored operation"
    ~tags:["client"; "sponsored_operation"]
    ~uses_node:true
    ~supports:(Protocol.From_protocol 20)
  @@ fun protocol ->
  let* node, client = setup_node protocol in
  let sponsor = Constant.bootstrap1 in
  let* guest = Client.gen_and_show_keys client in
  let* _oph =
    Operation.inject_transfer
      client
      ~source:Constant.bootstrap2
      ~dest:guest
      ~gas_limit:1500
      ~amount:(2 * 1000)
  in
  let* () = Client.bake_for_and_wait ~node client in
  let* smc_add1, address_add1 =
    Client.originate_contract_at
      ~init:"0"
      ~amount:(Tez.of_int 0)
      ~src:Constant.bootstrap4.public_key_hash
      ~burn_cap:Tez.one
      client
      ["attic"; "add1"]
      protocol
  in
  Log.info "smart_contract_add1: %s, address: %s" smc_add1 address_add1 ;
  let* () = Client.bake_for_and_wait ~protocol client in
  let guest_pkh = guest.public_key_hash in
  let* operation =
    let open Operation.Manager in
    let init_host =
      host ~guest:guest_pkh ~guest_signature:Tezos_crypto.Signature.zero
    in
    (* let guest_op = reveal guest in *)
    let parameters = Some {entrypoint = "default"; arg = `String "0"} in
    let guest_op = mk_transfer ~amount:0 ~dest:address_add1 ~parameters in
    let* op =
      sponsor_operation ~protocol ~sponsor ~guest (init_host, guest_op) client
    in
    return op
  in
  (* Code commented out below fails because of "Json_encoding.construct_seq: consequence of bad union" which is weird *)
  let* _run_operation_output =
    let* op_json = Operation.make_run_operation_input operation client in
    Node.RPC.(
      call node (post_chain_block_helpers_scripts_run_operation (Data op_json)))
  in
  let* (`OpHash operation) = Operation.inject operation client in
  let* mempool = Mempool.get_mempool client in
  Log.info
    "Sponsored Operation is_validated: %b,;@ op_hash: %s\n"
    (List.mem operation mempool.validated)
    operation ;
  let* () = Client.bake_for_and_wait ~node client in
  let* mempool = Mempool.get_mempool client in
  Log.info
    "Sponsored Operation is_validated: %b,@op_hash: %s\n"
    (List.mem operation mempool.validated)
    operation ;
  (* fails ???, node is using different mempool ? *)
  check_revealed ~__LOC__ client guest ~revealed:true

let register ~protocols = test_sponsored_operation protocols
