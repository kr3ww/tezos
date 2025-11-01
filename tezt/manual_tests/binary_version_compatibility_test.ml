(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Baker / Binary compatibility
   Invocation:   sudo dune exec tezt/manual_tests/main.exe -- --file binary_version_compatibility_test.ml
   Subject:      Ensure the current branch cooperates with the v23.2 static release
*)

open Tezt_tezos

let ( let* ) = Lwt.bind

let legacy_version = "23.2"

let legacy_tag = "v23_2"

let legacy_cache_key = "octez-v23.2-linux-x86_64"

let legacy_url =
  "https://gitlab.com/tezos/tezos/-/package_files/226917854/download"

let has_substring ~sub s =
  let len_s = String.length s in
  let len_sub = String.length sub in
  let rec aux i =
    if i + len_sub > len_s then false
    else if String.sub s i len_sub = sub then true
    else aux (i + 1)
  in
  aux 0

let delegates ?(start = 1) ?(stop = 1) () =
  let rec loop acc idx =
    if idx < start then acc
    else loop (("bootstrap" ^ string_of_int idx) :: acc) (idx - 1)
  in
  loop [] stop

let import_key client Account.{alias; secret_key; _} =
  Client.import_secret_key client ~alias secret_key

let import_keys client keys = Lwt_list.iter_s (import_key client) keys

let register () =
  Test.register
    ~__FILE__
    ~title:"Manual: Mixed baking with v23.2 static binaries"
    ~tags:["manual"; "compatibility"; "binary"; legacy_tag]
  @@ fun () ->
  let head_source = Binary_source.of_local_dir Tezt_wrapper.Base.project_root in
  Log.info "Fetching legacy bundle %s from %s" legacy_version legacy_url ;
  let* legacy_source =
    Binary_source.from_url
      ~cache_key:legacy_cache_key
      ~url:legacy_url
      ~label:legacy_version
      ()
  in
  Log.info
    "Legacy binaries available under %s"
    (Binary_source.root legacy_source) ;
  let head_net_port = Port.fresh () in
  let legacy_net_port = Port.fresh () in
  let head_point = Format.sprintf "%s:%d" Constant.default_host head_net_port in
  let legacy_point =
    Format.sprintf "%s:%d" Constant.default_host legacy_net_port
  in
  let head_node_args =
    Node.[Synchronisation_threshold 0; Connections 1; Peer legacy_point]
  in
  let legacy_node_args =
    Node.[Synchronisation_threshold 0; Connections 1; Peer head_point]
  in
  Log.info "Initialising head node" ;
  let* node_head =
    Node.init
      ~binary_source:head_source
      ~net_addr:Constant.default_host
      ~net_port:head_net_port
      head_node_args
  in
  Log.info "Initialising legacy node (%s)" legacy_version ;
  let* node_legacy =
    Node.init
      ~binary_source:legacy_source
      ~net_addr:Constant.default_host
      ~net_port:legacy_net_port
      legacy_node_args
  in
  let client_head =
    Client.create ~binary_source:head_source ~endpoint:(Node node_head) ()
  in
  let client_legacy =
    Client.create ~binary_source:legacy_source ~endpoint:(Node node_legacy) ()
  in
  let* () = import_key client_head Constant.activator in
  let* () =
    import_keys
      client_head
      [Constant.bootstrap1; Constant.bootstrap2; Constant.bootstrap3]
  in
  let* () =
    import_keys client_legacy [Constant.bootstrap4; Constant.bootstrap5]
  in
  Log.info
    "Linking nodes together (head at %s, legacy at %s)"
    head_point
    legacy_point ;
  Log.info
    "Activating protocol %s with head binaries"
    (Protocol.name Protocol.S023) ;
  let* () =
    Client.activate_protocol_and_wait
      ~timestamp:Now
      ~protocol:Protocol.S023
      client_head
  in
  let* _ = Node.wait_for_level node_head 1 in
  let* _ = Node.wait_for_level node_legacy 1 in
  Log.info "Both nodes reached level 1 -- They are connected" ;
  Log.info "Launching head baker (bootstrap1-3)" ;
  let* baker_head =
    Agnostic_baker.init
      ~binary_source:head_source
      ~delegates:(delegates ~start:1 ~stop:3 ())
      node_head
      client_head
  in
  Log.info "Launching legacy baker (bootstrap4-5)" ;
  let* baker_legacy =
    Agnostic_baker.init
      ~binary_source:legacy_source
      ~delegates:(delegates ~start:4 ~stop:5 ())
      node_legacy
      client_legacy
  in
  let target_level = 16 in
  Log.info "Waiting until both nodes reach level %d" target_level ;
  let wait_for node =
    let* _ = Node.wait_for_level node target_level in
    unit
  in
  let* () = Lwt.join [wait_for node_head; wait_for node_legacy] in
  Log.info "Both nodes reached level %d" target_level ;
  let* version_head = Node.get_version node_head in
  let* version_legacy = Node.get_version node_legacy in
  Log.info "Head node version: %s" version_head ;
  Log.info "Legacy node version: %s" version_legacy ;
  if has_substring ~sub:legacy_version version_head then
    Test.fail
      "Head node unexpectedly reports version %s containing %s"
      version_head
      legacy_version ;
  if not (has_substring ~sub:legacy_version version_legacy) then
    Test.fail
      "Legacy node version '%s' does not contain expected substring %s"
      version_legacy
      legacy_version ;
  Log.info "Shutting down bakers and nodes" ;
  let* () = Agnostic_baker.terminate baker_head in
  let* () = Agnostic_baker.terminate baker_legacy in
  let* () = Node.terminate node_head in
  let* () = Node.terminate node_legacy in
  unit
