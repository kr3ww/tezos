(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Manifest
open Externals
open Product_cohttp

let product_source = ["websocket/"]

include Product (struct
  let name = "octez"

  let source = product_source
end)

let conflicts =
  [external_lib "websocket" V.True; external_lib "websocket-lwt-unix" V.True]

let websocket =
  public_lib
    "octez-libs.websocket"
    ~internal_name:"websocket"
    ~path:"websocket/core"
    ~deps:[astring; base64; ocplib_endian; conduit; cohttp; mirage_crypto_rng]
    ~conflicts

let websocket_cohttp_lwt =
  public_lib
    "octez-libs.websocket_cohttp_lwt"
    ~internal_name:"websocket_cohttp_lwt"
    ~path:"websocket/lwt"
    ~modules:["websocket_cohttp_lwt"]
    ~deps:[cohttp_lwt_unix; websocket]
    ~conflicts
