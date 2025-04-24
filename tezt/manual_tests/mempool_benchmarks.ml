(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Benchmarks the mempool components
   Invocation:   dune exec tezt/manual_tests/main.exe -- --file
                 mempool_benchmarks.ml
   Subject:      Mempool component benchmark
*)

(** Bakes with an empty mempool to force synchronisation between nodes. *)
let bake_empty_block ?endpoint ?protocol client =
  let mempool = Client.empty_mempool_file () in
  Client.bake_for_and_wait
    ?protocol
    ?endpoint
    ~mempool
    ~ignore_node_mempool:true
    client

let wait_for_flush node =
  let filter json =
    match JSON.(json |-> "view" |-> "request" |> as_string_opt) with
    | Some s when s = "flush" -> Some s
    | Some _ | None -> None
  in
  let* _ = Node.wait_for node "request_completed_info.v0" filter in
  return ()

(** [bake_empty_block_and_wait_for_flush client node] bakes for [client]
    with an empty mempool, then waits for a [flush] event on [node] (which
    will usually be the node corresponding to [client], but could be any
    node with a connection path to it). *)
let bake_empty_block_and_wait_for_flush ~protocol ?(log = false) client node =
  let waiter = wait_for_flush node in
  let* () = bake_empty_block ~protocol client in
  if log then
    Log.info "Baked for %s with an empty mempool." (Client.name client) ;
  waiter

(* [synchronize_mempool client node] calls the [request_operations] RPC from
   the [client] to retrieve mempool from its peers and waits for a [notify]
   event on the [node] (debug events must be enabled). *)
let synchronize_mempool client node =
  let mempool_notify_waiter = Node.wait_for_request ~request:`Notify node in
  let* _ =
    Client.RPC.call client @@ RPC.post_chain_mempool_request_operations ()
  in
  mempool_notify_waiter

(* Wait for [node] to log the event [operation_classified oph].
   Debug events must be enabled. *)
let wait_for_classified oph node =
  let filter json = if JSON.as_string json = oph then Some () else None in
  Node.wait_for node "operation_classified.v0" filter

let test_classification () =
  Test.register
    ~__FILE__
    ~title:"Mempool benchmark"
    ~tags:["mempool"; "benchmark"]
  @@ fun () ->
  let protocol = Protocol.Alpha in
  let nb_additional_bootstrap_accounts = 50 in
  let* node = Node.init [Connections 1; Synchronisation_threshold 0] in
  let* client = Client.init ~endpoint:(Node node) () in
  let bootstrap_accounts = Account.Bootstrap.keys |> Array.length in
  let* additional_bootstrap_accounts =
    Lwt_list.map_s
      (fun i ->
        let alias = Account.Bootstrap.alias i in
        let* key = Client.gen_and_show_keys ~alias client in
        return (key, None, true))
      (range
         (1 + bootstrap_accounts)
         (bootstrap_accounts + nb_additional_bootstrap_accounts))
  in
  let* parameter_file =
    Protocol.write_parameter_file
      ~additional_bootstrap_accounts
      ~base:(Either.right (protocol, None))
      []
  in
  let* () =
    Client.activate_protocol_and_wait ~parameter_file ~protocol client
  in

  let* _ =
    Tezos_base__TzPervasives.List.iter_s
      (fun ((key : Account.key), _, _) ->
        Client.transfer
          ~amount:(Tez.of_int 1)
          ~giver:key.alias
          ~receiver:Constant.bootstrap1.alias
          client)
      additional_bootstrap_accounts
  in

  let* mempool = Mempool.get_mempool client in
  let error_msg =
    "some operations not classified as 'validated: expected length %R, got %L"
  in
  Check.(
    (List.length mempool.validated = nb_additional_bootstrap_accounts)
      int
      ~error_msg) ;

  let* node2 =
    Node.init
      ~event_sections_levels:[("prevalidator", `Debug)]
      Node.[Connections 1; Synchronisation_threshold 0]
  in
  let* client2 = Client.init ~endpoint:(Node node2) () in
  let* () = Client.Admin.connect_address ~peer:node2 client in

  let* () = synchronize_mempool client2 node2 in

  let* () = Lwt_unix.sleep 20. in

  let* mempool2 = Mempool.get_mempool client2 in
  let error_msg =
    "some operations not classified as 'validated: expected length %R, got %L"
  in
  Check.(
    (List.length mempool2.validated = nb_additional_bootstrap_accounts)
      int
      ~error_msg) ;

  let* () = bake_empty_block_and_wait_for_flush ~protocol client node in

  (* let* mempool' = Mempool.get_mempool client in *)
  (* let error_msg = *)
  (*   "some operations not classified as 'validated: expected length %R, got %L" *)
  (* in *)
  (* Check.( *)
  (*   (List.length mempool'.validated = nb_additional_bootstrap_accounts) *)
  (*     int *)
  (*     ~error_msg) ; *)

  (* let* mempool2' = Mempool.get_mempool client2 in *)
  (* let error_msg = *)
  (*   "some operations not classified as 'validated: expected length %R, got %L" *)
  (* in *)
  (* Check.( *)
  (*   (List.length mempool2'.validated = nb_additional_bootstrap_accounts) *)
  (*     int *)
  (*     ~error_msg) ; *)
  unit

let register () = test_classification ()
