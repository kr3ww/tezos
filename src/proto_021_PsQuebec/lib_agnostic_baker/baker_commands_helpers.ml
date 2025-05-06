(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let run_baker _ = assert false

let run_vdf_daemon ~cctxt ~keep_alive =
  let cctxt = new Protocol_client_context.wrap_full cctxt in
  Client_daemon.VDF.run
    ~recommend_agnostic_baker:false
    cctxt
    ~chain:cctxt#chain
    ~keep_alive
