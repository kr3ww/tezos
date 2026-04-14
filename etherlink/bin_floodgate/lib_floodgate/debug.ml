(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

let enabled =
  ref
    (match Sys.getenv_opt "FLOODGATE_DEBUG" with
    | Some ("0" | "false" | "no") -> false
    | Some _ -> true
    | None -> false)

let set_enabled v = enabled := v || !enabled

let log fmt =
  if !enabled then
    Format.kasprintf (fun msg -> Format.eprintf "[DEBUG] %s\n%!" msg) fmt
  else Format.ifprintf Format.err_formatter fmt
