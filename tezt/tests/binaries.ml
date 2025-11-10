(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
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
   Component:    Released and Experimental binaries
   Invocation:   dune exec tezt/tests/main.exe -- --file binaries.ml
   Subject:      Perform global coherence tests across released and experimental binaries.
*)

(* Executables which use the version of octez-evm-node instead of octez-node.
   If one day one adds script-inputs/octez-etherlink-executables or something,
   it would be better to read this list from this file. *)
let evm_executables = ["octez-evm-node"; "etherlink-governance-observer"]

open Tezt_tezos

(* TODO: tezos/tezos#4769

   We should be able to get the Version flag string from the Node
   module, e.g. by exporting make_argument. *)
let version_flag = "--version"

let version_rex = rex "^[a-f0-9]+ \\([^()]*\\) \\([^()]*\\)\n$"

(* TODO: tezos/tezos#4804
   Should we implement this via Component.run commands when possible?
*)
let get_and_check_version executable =
  let* version =
    Process.run_and_read_stdout ("./" ^ Uses.path executable) [version_flag]
  in
  Check.(version =~ version_rex) ~error_msg:"expected version =~ %R, got %L" ;
  return (String.trim version)

let lookup_or_fail path =
  match Uses.lookup path with
  | None ->
      (* We are hoping that [Uses.make] was already called for all executables.
         For instance, since the [Constant] module is linked before this test,
         it should be the case for all paths declared in [Constant]. *)
      failwith
        ("tezt/tests/binaries.ml: lookup_or_fail: executable " ^ path
       ^ " has no corresponding Uses.t. Try to add it to Constant.Unused.")
  | Some uses -> uses

(* We remove octez-node as it will be checked separately. It is the
   binary whose version we assume to be canonical. *)
let read_executable_list path =
  read_file path |> String.split_on_char '\n'
  |> ( List.filter @@ fun str ->
       (not (String.equal str String.empty))
       && not (String.equal str "octez-node") )
  |> List.map lookup_or_fail

(* Test that all released and experimental executables support the --version flag,
   and that they report the same version as the main node of the release
   (Octez node or Octez EVM node). *)
let register_protocol_independent () =
  let released_executables =
    read_executable_list Constant.released_executables
  in
  let experimental_executables =
    read_executable_list Constant.experimental_executables
  in
  let executables = released_executables @ experimental_executables in
  Fun.flip List.iter executables @@ fun executable ->
  let executable_name = Filename.basename (Uses.path executable) in
  let compare_with_executable =
    if List.mem executable_name evm_executables then Constant.octez_evm_node
    else Constant.octez_node
  in
  Test.register
    ~__FILE__
    ~title:(executable_name ^ " --version")
    ~tags:["version"]
    ~uses:[executable; compare_with_executable]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let* expected_version = get_and_check_version compare_with_executable in
  Log.info
    "Check that %s supports %s as version flag, and returns version %s."
    executable_name
    version_flag
    expected_version ;
  let* version = get_and_check_version executable in
  let error_msg = executable_name ^ ": expected version %R, got %L" in
  Check.((version = expected_version) ~__LOC__ string ~error_msg) ;
  unit

let legacy_version = "23.2"

let legacy_tag = "v23_2"

let legacy_cache_key = "octez-v23.2-linux-x86_64"

let legacy_url =
  "https://gitlab.com/tezos/tezos/-/package_files/226917854/download"

let import_key client Account.{alias; secret_key; _} =
  Client.import_secret_key client secret_key ~alias

let storage_upgrade_from_legacy =
  Protocol.register_test
    ~__FILE__
    ~title:"Storage upgrade from v23.2 static bundle"
    ~tags:[Tag.layer1; "binary"; "upgrade"; legacy_tag; "manual"]
    ~uses:(fun _ -> [Constant.octez_node; Constant.octez_client])
  @@ fun protocol ->
  let head_source =
    Binary_source.of_local_dir Tezt_wrapper.Base.project_root
  in
  Log.info "Fetching legacy bundle %s" legacy_version ;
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
  let node_arguments =
    [
      Node.Synchronisation_threshold 0;
      Node.Private_mode;
      Node.Connections 0;
    ]
  in
  Log.info "Bootstrapping sandbox with legacy binaries" ;
  let* legacy_node =
    Node.init
      ~binary_source:legacy_source
      ~name:"legacy-node"
      ~net_addr:Constant.default_host
      node_arguments
  in
  let legacy_client =
    Client.create
      ~binary_source:legacy_source
      ~endpoint:(Client.Node legacy_node)
      ()
  in
  let* () = import_key legacy_client Constant.activator in
  let* () = import_key legacy_client Constant.bootstrap1 in
  Log.info
    "Activating protocol %s with legacy binaries"
    (Protocol.name protocol) ;
  let* () =
    Client.activate_protocol_and_wait
      ~protocol
      legacy_client
  in
  let* _ = Node.wait_for_level legacy_node 1 in
  let target_level = 5 in
  Log.info "Baking until level %d with legacy binaries" target_level ;
  let rec bake_until level =
    if level >= target_level then Lwt.return_unit
    else (
  Log.info "Legacy bake request from level %d" level ;
      let* new_level =
        Client.bake_for_and_wait_level
          ~keys:[Constant.bootstrap1.alias]
          ~minimal_timestamp:true
          ~node:legacy_node
          legacy_client
      in
  Log.info "Legacy bake advanced from level %d to %d" level new_level ;
      if new_level <= level then
        Test.fail "Bake did not progress: expected > %d, got %d" level new_level ;
      bake_until new_level)
  in
  let* () = bake_until 1 in
  Log.info "Legacy node reached level %d" target_level ;
  let data_dir = Node.data_dir legacy_node in
  Log.info "Legacy node data dir: %s" data_dir ;
  let net_port = Node.net_port legacy_node in
  let rpc_port = Node.rpc_port legacy_node in
  let* () = Node.terminate legacy_node in
  Log.info "Running storage upgrade with head binaries" ;
  let upgraded_node =
    Node.create
      ~binary_source:head_source
      ~name:"upgraded-node"
      ~data_dir
      ~net_addr:Constant.default_host
      ~net_port
      ~rpc_port
      node_arguments
  in
  let* () = Node.upgrade_storage upgraded_node in
  let* () = Node.run upgraded_node node_arguments in
  let* () = Node.wait_for_ready upgraded_node in
  let head_client =
    Client.create
      ~binary_source:head_source
      ~endpoint:(Client.Node upgraded_node)
      ()
  in
  let* () = import_key head_client Constant.bootstrap1 in
  let* current_level = Client.level head_client in
  Check.
    ( (current_level = target_level)
    ~__LOC__
    ~error_msg:"expected level %R, got %L"
    int ) ;
  Log.info "Baking once with head binaries" ;
  let* final_level =
    Client.bake_for_and_wait_level
      ~keys:[Constant.bootstrap1.alias]
      ~minimal_timestamp:true
      ~node:upgraded_node
      head_client
  in
  Check.
    ( (final_level = target_level + 1)
    ~__LOC__
    ~error_msg:"expected level %R, got %L"
    int ) ;
  Log.info "Migration succeeded, new level is %d" final_level ;
  let* () = Node.terminate upgraded_node in
  unit

let register ~protocols =
  let selected =
    List.filter (fun protocol -> Protocol.(protocol = S023)) protocols
  in
  storage_upgrade_from_legacy selected
