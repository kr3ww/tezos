(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2020 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Tests CORS
   Invocation:   dune exec tezt/tests/main.exe -- --file node_cors.ml
   Subject:      Tests the node's [--cors-origin]  flag
*)

let rpc ~verb ~headers uri =
  let* t, _ =
    Cohttp_lwt_unix.Client.call
      ~headers:(Cohttp.Header.of_list headers)
      verb
      uri
  in
  let* response, response_body = t in
  Log.debug
    ~prefix:"RPC"
    "RPC response: %s"
    (Cohttp.Code.string_of_status response.status) ;
  return (response, response_body)

let check_header ~__LOC__ (response : Cohttp.Response.t) header expected_value =
  Check.(
    (Cohttp.Header.get response.headers header = expected_value)
      (option string)
      ~__LOC__
      ~error_msg:("Expected header " ^ header ^ " to have value %R, got %L"))

let nodes_args = Node.[Cors_origin "*"]

let test_preflight =
  Protocol.register_test ~__FILE__ ~title:"CORS preflight" ~tags:["cors"]
  @@ fun protocol ->
  let* node, _client =
    Client.init_with_protocol ~nodes_args `Client ~protocol ()
  in
  let origin = Constant.default_host in
  let port = Node.rpc_port node in
  let headers =
    [
      ("Origin", origin);
      ("Access-Control-Request-Method", "GET");
      ("Access-Control-Request-Headers", "Content-Type");
    ]
  in
  let uri =
    Uri.make
      ~scheme:"http"
      ~host:origin
      ~port
      ~path:"/chains/main/blocks/head/header/shell"
      ()
  in
  let* response, _response_body = rpc ~verb:`OPTIONS ~headers uri in
  check_header ~__LOC__ response "access-control-allow-origin" (Some "*") ;
  check_header ~__LOC__ response "access-control-allow-methods" (Some "GET") ;
  check_header
    ~__LOC__
    response
    "access-control-allow-headers"
    (Some "Content-Type") ;
  unit

let test_request =
  Protocol.register_test ~__FILE__ ~title:"CORS request" ~tags:["cors"]
  @@ fun protocol ->
  let* node, _client =
    Client.init_with_protocol ~nodes_args `Client ~protocol ()
  in
  let origin = Constant.default_host in
  let port = Node.rpc_port node in
  let headers = [("Origin", origin); ("Content-Type", "application/json")] in
  let uri =
    Uri.make
      ~scheme:"http"
      ~host:origin
      ~port
      ~path:"/chains/main/blocks/head/header/shell"
      ()
  in
  let* response, _response_body = rpc ~verb:`OPTIONS ~headers uri in
  check_header ~__LOC__ response "access-control-allow-origin" (Some "*") ;
  unit

let register ~protocols =
  test_preflight protocols ;
  test_request protocols
