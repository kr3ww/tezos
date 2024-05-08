(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context
open Script_typed_ir

type ('key, 'value) t = ('key, 'value) Script_typed_ir.big_map_cache

type ('k, 'v, 'vc) tid = Big_map.Id.t * 'k comparable_ty * ('v, 'vc) ty

val find_and_cache_by_hash :
  context ->
  Script_expr_hash.t ->
  ('k, 'v) t ->
  ('v option * ('k, 'v) t * context) tzresult Lwt.t

module Context : sig
  type t = Script_typed_ir.big_map_cache_context

  val init : t

  val find_and_cache_by_hash :
    context ->
    ('k, 'v, _) tid ->
    Script_expr_hash.t ->
    t ->
    ('v option * t * context) tzresult Lwt.t
end
