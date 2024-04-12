(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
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
   Components: Client > Sponsored operations
   Invocation: dune exec tezt/tests/main.exe -- --file sponsored_operations.ml
   Subject: Tests the sponsor batch client command
*)

(* Originate and return the alias of a manager script *)
let manager client ~protocol =
  let manager = Constant.bootstrap2.public_key_hash in
  let* alias, _address =
    Client.originate_contract_at
      ~init:"0"
      ~amount:(Tez.of_int 0)
      ~src:manager
      ~burn_cap:Tez.one
      client
      ["attic"; "cps_fact"]
      protocol
  in
  return alias

let is_in_block ?block client () =
  let* head = Client.RPC.call client @@ RPC.get_chain_block ?block () in
  let ops = JSON.(head |-> "operations" |=> 3 |> as_list) in
  if List.length ops = 1 then unit else Test.fail "op is not included in block"

(* Test a sponsored batch operation. *)
let test_sponsor_batch =
  Protocol.register_test
    ~__FILE__
    ~title:"Test sponsor batch"
    ~tags:["client"; "sponsor"; "batch"]
    ~uses_node:true
    ~uses_client:true
    ~supports:(From_protocol Protocol.(number Alpha))
  @@ fun protocol ->
  let* parameter_file =
    let base = Either.Right (protocol, None) in
    Protocol.write_parameter_file
      ~base
      [(["sponsored_operations_enable"], `Bool true)]
  in
  let* sandbox_node = Node.init [Synchronisation_threshold 0; Private_mode] in
  let sandbox_endpoint = Client.Node sandbox_node in
  let* client = Client.init ~endpoint:sandbox_endpoint () in
  let* () = Client.activate_protocol ~protocol client ~parameter_file in
  let* manager = manager client ~protocol in
  let* () = Client.bake_for_and_wait ~protocol client in
  let sponsored_batches_json =
    `A
      [
        `O
          [
            ("src", `String Constant.bootstrap2.alias);
            ( "calls",
              `A
                [
                  `O [("dest", `String manager); ("arg", `String "5")];
                  `O [("dest", `String manager); ("arg", `String "2")];
                ] );
          ];
        `O
          [
            ("src", `String Constant.bootstrap3.alias);
            ( "calls",
              `A
                [
                  `O [("dest", `String manager); ("arg", `String "1")];
                  `O [("dest", `String manager); ("arg", `String "2")];
                  `O [("dest", `String manager); ("arg", `String "3")];
                  `O [("dest", `String manager); ("arg", `String "4")];
                  `O [("dest", `String manager); ("arg", `String "5")];
                ] );
          ];
      ]
    |> JSON.encode_u
  in
  let*! () =
    Client.sponsor_batch
      ~burn_cap:Tez.one
      ~host:Constant.bootstrap1.alias
      ~sponsored_batches_json
      client
  in
  let* mempool = Mempool.get_mempool client in
  let () =
    if List.length mempool.validated = 1 then ()
    else Test.fail "sponsor batch not in mempool"
  in
  let* () = Client.bake_for_and_wait ~protocol client in
  let* () = is_in_block client () in
  unit

let register ~protocols = test_sponsor_batch protocols
