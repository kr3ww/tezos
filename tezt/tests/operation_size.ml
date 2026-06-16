(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2020 Nomadic Labs <contact@nomadic-labs.com>                *)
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
   Component:    Operation size
   Invocation:   dune exec tezt/tests/main.exe -- --file operation_size.ml
   Subject:      Tests handling oversized contract call arguments
*)

let team = Tag.layer1

let test_operation_size =
  Protocol.register_test
    ~__FILE__
    ~title:"operation size munch and bytes contract"
    ~tags:[team; "operation"; "script"; "size"; "munch"; "bytes"]
  @@ fun protocol ->
  let repeat_s n s =
    let buf = Buffer.create (n * String.length s) in
    let rec aux n =
      if n <= 0 then ()
      else (
        Buffer.add_string buf s ;
        aux (n - 1))
    in
    aux n ;
    Buffer.contents buf
  in
  let* node, client = Client.init_with_protocol ~protocol `Client () in
  (* The maximum operation size is a protocol constant
     ([max_operation_data_length]) that differs between protocols, so the
     oversized case below is derived from it rather than hard-coded. *)
  let* constants =
    Client.RPC.call client @@ RPC.get_chain_block_context_constants ()
  in
  let max_size = JSON.(constants |-> "max_operation_data_length" |> as_int) in
  let* munch, _contract_address_munch =
    Client.originate_contract_at
      ~burn_cap:Tez.one
      ~amount:Tez.zero
      ~src:"bootstrap1"
      client
      ["opcodes"; "munch"]
      protocol
  in
  let* () = Client.bake_for_and_wait client in
  let* bytes, bytes_address =
    Client.originate_contract_at
      ~burn_cap:Tez.one
      ~amount:Tez.zero
      ~src:"bootstrap1"
      client
      ["opcodes"; "bytes"]
      protocol
  in
  let* () = Client.bake_for_and_wait client in
  let test (receiver, entrypoint, arg, expect_failure_message) =
    let transfer_process =
      Client.spawn_transfer
        ~log_output:false
        ~amount:(Tez.of_int 10)
        ~giver:"bootstrap1"
        ~receiver
        ?entrypoint
        ~arg
        client
    in
    match expect_failure_message with
    | None ->
        let* () = Process.check transfer_process in
        (* Bake to clear the mempool *)
        Client.bake_for_and_wait client
    | Some msg -> Process.check_error transfer_process ~msg:(rex msg)
  in
  let* () =
    Lwt_list.iter_s
      test
      [
        (* Operations that fit *)
        ( bytes,
          None,
          (* 6 KB of data. *)
          "0x" ^ repeat_s (6 * 1024) "00",
          None );
        (* Test that operations between 16KB and 32KB can be injected in the node. *)
        ( bytes,
          None,
          (* 24 KB of data. *)
          "0x" ^ repeat_s (24 * 1024) "00",
          None );
        (* Test that a 32KB operation (the smallest [max_operation_data_length]
         across protocols) can be injected in the node. *)
        ( bytes,
          None,
          (* 32 KB of data. The operation has a fixed overhead of 162 bytes *)
          (let overhead = 162 in
           "0x" ^ repeat_s ((32 * 1024) - overhead) "00"),
          None );
        (* Test that a large operation under 32KB can be injected in the node
         (variant using a big nat). *)
        ( munch,
          Some "nat",
          (* The encoding for nat uses a byte to encode 7 bits of the number so
           the size of 2 ** (7 * n) is about n bytes *)
          (let exp = 7 * 30 * 1024 in
           Z.(pow (of_int 2) exp |> to_string)),
          None );
        (* (variant using a lambda with deep nesting). *)
        ( munch,
          Some "lambda",
          (* Each pair of braces is encoded on 5 bytes so this takes
           5 * 6 * 1024 = 30 KB < 32KB *)
          (let n = 6 * 1024 in
           String.(make n '{' ^ make n '}')),
          None );
        (* (variant using a long list) *)
        ( munch,
          Some "list_nat",
          (* Each element in the list takes 2 bytes so about 30KB in total *)
          (let n = 15 * 1024 in
           "{" ^ repeat_s n "0; " ^ "}"),
          None );
        (* Note: over-sized operations are tested separately below, because for
         recent protocols [max_operation_data_length] (512KB) exceeds the
         operating system's per-argument limit, so the payload cannot be passed
         on [octez-client]'s command line. *)
        (* Syntax error *)
        ( munch,
          Some "list_nat",
          (let n = 15 * 1024 in
           "{" ^ repeat_s n "0; " ^ "'foo;'" ^ "}"),
          Some "transfer simulation failed" );
        (* Ill-typed *)
        ( munch,
          Some "list_nat",
          (let n = 15 * 1024 in
           "{" ^ repeat_s n "0; " ^ "Unit;" ^ "}"),
          Some "transfer simulation failed" );
      ]
  in
  (* Test that an operation larger than [max_size] is rejected by the node.

     The payload exceeds the OS command-line argument limit, so we cannot use
     [octez-client transfer --arg]. Instead we forge and sign the operation
     locally (using the protocol encoding, no RPC), then inject it through the
     node's HTTP RPC, which carries the body in the request rather than on a
     command line. The node rejects the operation while parsing it, before any
     protocol-level validation, with an [Oversized_operation] error. *)
  let* () =
    let data = String.make ((max_size + 1024) * 2) '0' in
    let arg = `O [("bytes", `String data)] in
    let* op =
      Operation.Manager.(
        operation
          ~signer:Constant.bootstrap1
          [make ~source:Constant.bootstrap1 @@ call ~dest:bytes_address ~arg ()])
        client
    in
    let* signature = Operation.sign ~protocol op client in
    let* (`Hex signed_op) = Operation.hex ~protocol ~signature op client in
    let* response =
      Node.RPC.call_raw node
      @@ RPC.post_injection_operation (Data (`String signed_op))
    in
    Check.is_true
      (response.RPC_core.body =~ rex "Oversized operation")
      ~error_msg:
        (sf
           "Expected the injection of an over-sized operation to fail with \
            'Oversized operation', but got: %s"
           response.RPC_core.body) ;
    unit
  in
  unit

let register ~protocols = test_operation_size protocols
