(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Sqlite
include Lwt_result_syntax

let use_with_transaction store k =
  use store @@ fun conn ->
  with_transaction conn @@ fun conn -> k conn
