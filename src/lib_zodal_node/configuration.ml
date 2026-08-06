(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type publish_slots_regularly = {
  frequency : int;
  slot_index : int;
  secret_key : Signature.Secret_key.t;
}

type profile = Bootstrap | Controller of Controller_profiles.t

type t = {
  data_dir : string;
  rpc_addr : string;
  endpoint : string;
  listen_addr : P2p_point.Id.t;
  public_addr : P2p_point.Id.t;
  peers : string list;
  expected_pow : float;
  metrics_addr : P2p_point.Id.t option;
  publish_slots_regularly : publish_slots_regularly option;
  profile : profile;
}

let default_data_dir = Filename.concat (Sys.getenv "HOME") ".octez-dal-node"

let default_listen_addr =
  P2p_point.Id.of_string_exn ~default_port:11732 "127.0.0.1"

let default =
  {
    data_dir = default_data_dir;
    rpc_addr = "127.0.0.1:10732";
    endpoint = "http://127.0.0.1:8732";
    listen_addr = default_listen_addr;
    public_addr = default_listen_addr;
    peers = [];
    expected_pow = 0.;
    metrics_addr = None;
    publish_slots_regularly = None;
    profile = Controller Controller_profiles.empty;
  }

let profile_of_lists ~attesters ~operators ~observers =
  Controller_profiles.make ~attesters ~operators ~observers ()

let is_bootstrap config =
  match config.profile with Bootstrap -> true | Controller _ -> false

let controller_profile config =
  match config.profile with
  | Bootstrap -> Controller_profiles.empty
  | Controller profile -> profile

(* Mirrors {!Tezos_dal_node_services.Types.profile_encoding} so the persisted
   ZODA config is shaped like the KZG one. *)
let profile_encoding =
  let open Data_encoding in
  union
    [
      case
        ~title:"Bootstrap node"
        (Tag 1)
        (obj1 (req "kind" (constant "bootstrap")))
        (function Bootstrap -> Some () | _ -> None)
        (function () -> Bootstrap);
      case
        ~title:"Controller"
        (Tag 2)
        (obj2
           (req "kind" (constant "controller"))
           (req "controller_profiles" Controller_profiles.encoding))
        (function
          | Controller controller_profiles -> Some ((), controller_profiles)
          | _ -> None)
        (function (), controller_profiles -> Controller controller_profiles);
    ]

let publish_slots_regularly_encoding =
  let open Data_encoding in
  conv
    (fun {frequency; slot_index; secret_key} ->
      (frequency, slot_index, secret_key))
    (fun (frequency, slot_index, secret_key) ->
      {frequency; slot_index; secret_key})
    (obj3
       (req "frequency" uint16)
       (req "slot_index" uint16)
       (req "secret_key" Signature.Secret_key.encoding))

let encoding =
  let open Data_encoding in
  conv
    (fun {
           data_dir;
           rpc_addr;
           endpoint;
           listen_addr;
           public_addr;
           peers;
           expected_pow;
           metrics_addr;
           publish_slots_regularly;
           profile;
         }
       ->
      ( data_dir,
        rpc_addr,
        endpoint,
        listen_addr,
        public_addr,
        peers,
        expected_pow,
        metrics_addr,
        publish_slots_regularly,
        profile ))
    (fun ( data_dir,
           rpc_addr,
           endpoint,
           listen_addr,
           public_addr,
           peers,
           expected_pow,
           metrics_addr,
           publish_slots_regularly,
           profile )
       ->
      {
        data_dir;
        rpc_addr;
        endpoint;
        listen_addr;
        public_addr;
        peers;
        expected_pow;
        metrics_addr;
        publish_slots_regularly;
        profile;
      })
    (obj10
       (req "data_dir" string)
       (dft "rpc_addr" string default.rpc_addr)
       (dft "endpoint" string default.endpoint)
       (dft "listen_addr" P2p_point.Id.encoding default.listen_addr)
       (dft "public_addr" P2p_point.Id.encoding default.public_addr)
       (dft "peers" (list string) default.peers)
       (dft "expected_pow" float default.expected_pow)
       (opt "metrics_addr" P2p_point.Id.encoding)
       (opt "publish_slots_regularly" publish_slots_regularly_encoding)
       (dft "profile" profile_encoding default.profile))

let config_file ~data_dir = Filename.concat data_dir "config.json"

let identity_file config = Filename.concat config.data_dir "identity.json"

let peers_file config = Filename.concat config.data_dir "peers.json"

let save ~allow_overwrite config =
  let open Lwt_result_syntax in
  let file = config_file ~data_dir:config.data_dir in
  let* () =
    fail_when
      ((not allow_overwrite) && Sys.file_exists file)
      (error_of_fmt "Configuration file %s already exists" file)
  in
  let*! () = Lwt_utils_unix.create_dir config.data_dir in
  let json = Data_encoding.Json.construct encoding config in
  Lwt_utils_unix.Json.write_file file json

let load ~data_dir =
  let open Lwt_result_syntax in
  let file = config_file ~data_dir in
  let* json = Lwt_utils_unix.Json.read_file file in
  return (Data_encoding.Json.destruct encoding json)
