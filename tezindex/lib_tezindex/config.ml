(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type tls_conf = {crt : string; key : string}

type connection = {source : string option; port : int; tls : tls_conf option}

type t = {
  db_uri : string;
  endpoint : connection;
  with_metrics : bool;
  verbosity : Log.level;
}

let tls_conf_encoding =
  let open Data_encoding in
  conv
    (fun {crt; key} -> (crt, key))
    (fun (crt, key) -> {crt; key})
    (obj2 (req "certfile" string) (req "keyfile" string))

let connection_encoding =
  let open Data_encoding in
  conv
    (fun {source; port; tls} -> (source, port, tls))
    (fun (source, port, tls) -> {source; port; tls})
    (obj3
       (opt
          ~description:"network interface address to bind to"
          "address"
          string)
       (req ~description:"tcp port on which listen" "port" int31)
       (opt
          ~description:"serve in https using the given certificate"
          "tls"
          tls_conf_encoding))

let default_endpoint = {source = Some "localhost"; port = 8732; tls = None}

let encoding =
  let open Data_encoding in
  conv
    (fun {db_uri; endpoint; with_metrics; verbosity} ->
      (db_uri, endpoint, with_metrics, verbosity))
    (fun (db_uri, endpoint, with_metrics, verbosity) ->
      {db_uri; endpoint; with_metrics; verbosity})
    (obj4
       (req
          ~description:
            "Uri to reach the database: sqlite3:path or postgresql://host:port"
          "db"
          string)
       (dft "endpoint" connection_encoding default_endpoint)
       (dft "with_metrics" bool false)
       (dft "verbosity" Log.level_encoding ERROR))
