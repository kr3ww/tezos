(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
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
   Component:    Deposits Limit
   Invocation:   dune exec tezt/tests/main.exe -- --file deposits_limit.ml
   Subject:      Tests for setting and unsetting deposits limits.
*)

let test_set_deposits_limit =
  Protocol.register_regression_test
    ~__FILE__
    ~title:"set deposits limit"
    ~tags:["deposits_limit"]
  @@ fun protocol ->
  let* _, client = Client.init_with_protocol ~protocol `Client () in
  let src = Constant.bootstrap1.alias in
  let* result = Client.set_deposits_limit ~src ~limit:"1000" client in
  Regression.capture result ;
  unit

let test_unset_deposits_limit =
  Protocol.register_regression_test
    ~__FILE__
    ~title:"unset deposits limit"
    ~tags:["deposits_limit"]
  @@ fun protocol ->
  let* _, client = Client.init_with_protocol ~protocol `Client () in
  let src = Constant.bootstrap1.alias in
  let* result = Client.unset_deposits_limit ~src client in
  Regression.capture result ;
  unit

(** Test proper deactivation with set-deposit-limit = 0
*)
let test_deactivation =
  Protocol.register_test
    ~__FILE__
    ~title:"Proper deactivation with deposit-limit set to 0"
    ~tags:["protocol"; "deposits_limit"; "deactivation"]
    ~supports:Protocol.(From_protocol (number Oxford))
  @@ fun protocol ->
  let blocks_per_cycle = 4 in
  Log.info "blocks_per_cycle=%d" blocks_per_cycle ;
  Log.info "Start node and client." ;
  let* node = Node.init [Synchronisation_threshold 0; Private_mode] in
  let client_endpoint = Client.Node node in
  let* client = Client.init ~endpoint:client_endpoint () in

  Log.info "Activate protocol %s." (Protocol.name protocol) ;
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Left (Protocol.parameter_file protocol))
      [
        (["blocks_per_cycle"], `Int blocks_per_cycle);
        ( (if Protocol.(protocol = Oxford) then ["preserved_cycles"]
          else ["consensus_rights_delay"]),
          `Int 5 );
        (* The nonce revelation threshold must be strictly smaller
           than blocks_per_cycle and strictly positive. *)
        (["nonce_revelation_threshold"], `Int (blocks_per_cycle / 2));
      ]
  in
  let* () = Client.activate_protocol ~protocol client ~parameter_file in

  let* grace_period =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate_grace_period
         Constant.bootstrap1.public_key_hash
  in

  Log.info
    "Bootstrap1 Grace period at startup: %d."
    (grace_period |> JSON.as_int) ;

  let keys =
    List.map (fun b -> b.Account.alias) (Array.to_list Account.Bootstrap.keys)
  in
  Log.info
    "Bake for accounts %a."
    Format.pp_print_string
    (String.concat ", " keys) ;

  let bake () = Client.bake_for_and_wait ~keys client in
  let* () = bake () in
  let* _ =
    Client.set_deposits_limit ~src:Constant.bootstrap1.alias ~limit:"0" client
  in
  let* current_cycle =
    let* current_level =
      Client.RPC.call client (RPC.get_chain_block_helper_current_level ())
    in
    return current_level.RPC.cycle
  in
  let target_cycle = current_cycle + 7 + 9 in
  let* () = Client.bake_until_cycle_end ~target_cycle ~keys ~node client in
  let* () = bake () in
  let* bu = Operation_receipt.get_block_metadata client in
  Log.info "Block metadata: %s" (JSON.encode bu) ;

  Log.info "Check bootstrap 1 balance." ;
  Log.info "Check bootstrap1 is deactivated." ;
  let* info =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate Constant.bootstrap1.public_key_hash
  in
  (* todo cheack this is empty *)
  let* unstake_request =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_unstake_requests
         Constant.bootstrap1.public_key_hash
  in
  let* unstake_finalizable_balance =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_unstaked_finalizable_balance
         Constant.bootstrap1.public_key_hash
  in
  let* unstake_unfinalizable_balance =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_unstaked_frozen_balance
         Constant.bootstrap1.public_key_hash
  in
  Log.info
    "bootstrap1 unstake requests: final %d, non-final %d, unstake %s"
    unstake_finalizable_balance
    unstake_unfinalizable_balance
    (JSON.encode unstake_request) ;
  Log.info "bootstrap1 info: %s" (JSON.encode info) ;
  let* is_deactivated =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate_deactivated
         Constant.bootstrap1.public_key_hash
  in

  Log.info "bootstrap1 is deactivated: %s" (JSON.encode is_deactivated) ;
  assert (is_deactivated |> JSON.as_bool) ;
  unit

let register ~protocols =
  test_set_deposits_limit protocols ;
  test_unset_deposits_limit protocols ;
  test_deactivation protocols
