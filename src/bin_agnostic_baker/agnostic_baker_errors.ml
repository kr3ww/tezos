(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type error +=
  | Lost_node_connection
  | Cannot_connect_to_node of string
  | Cannot_decode_node_data of string
  | Missing_current_baker
  | Invalid_config_dir of string
  | Missing_config_dir

let () =
  Error_monad.register_error_kind
    `Permanent
    ~id:"agnostic_baker.lost_node_connection"
    ~title:"Lost node connection"
    ~description:"Connection with node lost."
    ~pp:(fun ppf () -> Format.fprintf ppf "Connection with node was lost")
    Data_encoding.(unit)
    (function Lost_node_connection -> Some () | _ -> None)
    (fun () -> Lost_node_connection) ;
  Error_monad.register_error_kind
    `Permanent
    ~id:"agnostic_baker.cannot_connect_to_node"
    ~title:"Cannot connect to node"
    ~description:"Cannot connect to node."
    ~pp:(fun ppf uri ->
      Format.fprintf
        ppf
        "Cannot connect to node. Connection refused (ECONNREFUSED): %s"
        uri)
    Data_encoding.(obj1 (req "uri" string))
    (function Cannot_connect_to_node uri -> Some uri | _ -> None)
    (fun uri -> Cannot_connect_to_node uri) ;
  Error_monad.register_error_kind
    `Permanent
    ~id:"agnostic_baker.cannot_decode_node_data"
    ~title:"Cannot decode node data"
    ~description:"Cannot decode node data."
    ~pp:(fun ppf err -> Format.fprintf ppf "Cannot decode node data: %s" err)
    Data_encoding.(obj1 (req "err" string))
    (function Cannot_decode_node_data err -> Some err | _ -> None)
    (fun err -> Cannot_decode_node_data err) ;
  Error_monad.register_error_kind
    `Permanent
    ~id:"agnostic_baker.missing_current_baker"
    ~title:"Missing current baker"
    ~description:"The current baker binary is missing."
    ~pp:(fun ppf () -> Format.fprintf ppf "Missing current baker")
    Data_encoding.(unit)
    (function Missing_current_baker -> Some () | _ -> None)
    (fun () -> Missing_current_baker) ;
  Error_monad.register_error_kind
    `Permanent
    ~id:"agnostic_baker.invalid_config_dir"
    ~title:"Invalid configuration directory"
    ~description:
      "Invalid directory for configuration file of the agnostic baker."
    ~pp:(fun ppf config_dir ->
      Format.fprintf ppf "Invalid configuration directory: %s" config_dir)
    Data_encoding.(obj1 (req "config_dir" string))
    (function Invalid_config_dir config_dir -> Some config_dir | _ -> None)
    (fun config_dir -> Invalid_config_dir config_dir) ;
  Error_monad.register_error_kind
    `Permanent
    ~id:"agnostic_baker.missing_config_dir"
    ~title:"Missing configuration directory"
    ~description:"The configuration directory must be specified."
    ~pp:(fun ppf () ->
      Format.fprintf
        ppf
        "The configuration directory must be specified with [--config-dir]. ")
    Data_encoding.(unit)
    (function Missing_config_dir -> Some () | _ -> None)
    (fun () -> Missing_config_dir)
