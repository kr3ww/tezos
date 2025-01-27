(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Declaration of tests using tezt cloud. *)

let has_tag tag =
  let open Tezt_core.TSL_AST in
  let rec has_dal_rec expr =
    match expr with
    | True -> false
    | False -> false
    | String_predicate _ -> false
    | Has_tag tag' when tag = tag' -> true
    | Has_tag _ -> false
    | Not expr -> has_dal_rec expr
    | And (l, r) ->
        has_dal_rec l
        || has_dal_rec
             r (* We are looking for a specific DAL, no need to combine *)
    | Or (l, r) -> has_dal_rec l || has_dal_rec r
  in
  has_dal_rec @@ Tezt.Cli.Selecting_tests.tsl_expression ()

let has_tag_dal = has_tag "dal"

let _ = Format.eprintf "%b@." has_tag_dal

let () =
  Tezt_cloud.register
    ?vms:(if has_tag_dal then Some Dal.vms else None)
    ~tags:([Tag.cloud] @ if has_tag_dal then ["dal"] else [])
    () ;
  Basic.register () ;
  Dal.register () ;
  Layer1.register () ;
  Test.run ()
