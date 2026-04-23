(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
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
   Component:    Client authenticator (alpha)
   Invocation:   dune exec tezt/tests/main.exe -- --file authenticator.ml
   Subject:      Multiple-keys authenticator, [--key-name], and empty key list.
*)

let team = Tag.layer1

let test_multiple_keys_authenticator =
  Protocol.register_test
    ~__FILE__
    ~title:"Client multiple-keys authenticator and transfer --key-name"
    ~tags:[team; "client"; "authenticator"]
  @@ fun protocol ->
  let parameter_file =
    Protocol.parameter_file ~constants:Constants_test protocol
  in
  Log.info
    "Starting node and client, activating protocol %s"
    (Protocol.name protocol) ;
  let* _node, client =
    Client.init_with_protocol ~parameter_file `Client ~protocol ()
  in
  let src = Constant.bootstrap1.alias in
  Log.info
    "Checking that 'set multiple keys for %s to' with no keys and --fee 1 \
     fails client-side"
    src ;
  let* () =
    let* err =
      Client.spawn_set_multiple_keys_for
        ~fee:Tez.one
        client
        ~source:src
        ~named_keys:[]
      |> Process.check_and_read_stderr ~expect_failure:true
    in
    Check.(
      (err
      =~ rex
           "Cannot set authenticator to an empty list of keys, as this would \
            leave the account unusable")
        ~error_msg:"Expected empty-keys authenticator error in stderr, got %L") ;
    unit
  in
  let burn_cap = Tez.parse_floating "0.1" in
  let transfer_fee = Tez.parse_floating "0.0006" in
  let auth_update_fee = Tez.parse_floating "0.01" in
  let amount_one = Tez.one in
  Log.info
    "Transfer %s from %s to %s (single-key authenticator, burn-cap only)"
    (Tez.to_string amount_one)
    src
    Constant.bootstrap2.alias ;
  let* () =
    Client.transfer
      ~amount:amount_one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      client
  in
  Log.info "Bake to include the transfer in a block" ;
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Set multiple keys for %s (key2 -> %s, key3 -> %s, default -> %s)"
    src
    Constant.bootstrap2.alias
    Constant.bootstrap3.alias
    Constant.bootstrap4.alias ;
  let* () =
    Client.set_multiple_keys_for
      ~fee:auth_update_fee
      client
      ~source:src
      ~named_keys:
        [
          ("key2", Constant.bootstrap2.alias);
          ("key3", Constant.bootstrap3.alias);
          ("default", Constant.bootstrap4.alias);
        ]
  in
  Log.info "Bake to include update_authenticator (multiple keys)" ;
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Transfer from %s with multiple-keys auth, no --key-name (expect signing \
     with key named default)"
    src ;
  let* () =
    Client.transfer
      ~amount:amount_one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  Log.info "Bake to include transfer (default signing key)" ;
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer from %s with --key-name key2" src ;
  let* () =
    Client.transfer
      ~amount:amount_one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"key2"
      client
  in
  Log.info "Bake to include transfer (key2)" ;
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer from %s with --key-name key3" src ;
  Client.transfer
    ~amount:amount_one
    ~giver:src
    ~receiver:Constant.bootstrap2.alias
    ~burn_cap
    ~fee:transfer_fee
    ~key_name:"key3"
    client

let register ~protocols =
  let protocols = List.filter (fun p -> p = Protocol.Alpha) protocols in
  if protocols = [] then () else test_multiple_keys_authenticator protocols
