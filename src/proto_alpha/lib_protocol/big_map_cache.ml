(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context
open Script_typed_ir
open Script_ir_translator

module Constants = struct
  module S = Saturation_repr

  let cost_compare_script_expr_hash = S.safe_int 10
end

module M =
  Big_map_cache_map.Make
    (struct
      type t = Script_expr_hash.t

      let compare_cost _ = Constants.cost_compare_script_expr_hash
    end)
    (struct
      type context = Alpha_context.t

      let consume = Alpha_context.Gas.consume
    end)

type ('key, 'value) t = ('key, 'value) big_map_cache

type ('k, 'v, 'vc) tid = Big_map.Id.t * 'k comparable_ty * ('v, 'vc) ty

let empty (id, key_type, value_type) =
  Big_map_cache {id; key_type; value_type; map = M.empty}

let set ctxt key value (Big_map_cache ({map; _} as t)) =
  let open Result_syntax in
  let+ map, ctxt =
    M.update ctxt key (fun ctxt _ -> ok (Some value, ctxt)) map
  in
  (Big_map_cache {t with map}, ctxt)

let find_and_cache_by_hash ctxt key
    (Big_map_cache {id; value_type; map; _} as cache) =
  let open Lwt_result_syntax in
  let*? value, ctxt = M.find ctxt key map in
  match value with
  | None -> (
      let* ctxt, script_expr_opt = Alpha_context.Big_map.get_opt ctxt id key in
      match script_expr_opt with
      | None ->
          let*? cache, ctxt = set ctxt key None cache in
          return (None, cache, ctxt)
      | Some script_expr ->
          let* value, ctxt =
            Script_ir_translator.parse_data
              ctxt
              ~elab_conf:Script_ir_translator_config.(make ~legacy:true ())
              ~allow_forged_tickets:true
              ~allow_forged_lazy_storage_id:true
              value_type
              (Micheline.root script_expr)
          in
          let value = Some value in
          let*? cache, ctxt = set ctxt key value cache in
          return (value, cache, ctxt))
  | Some value -> return (value, cache, ctxt)

let tid_eq (type k1 v1 vc1 k2 v2 vc2) ctxt
    ((id1, kty1, vty1) : (k1, v1, vc1) tid)
    ((id2, kty2, vty2) : (k2, v2, vc2) tid) =
  let open Result_syntax in
  if Compare.Int.(Big_map.Id.compare id1 id2 <> 0) then return (None, ctxt)
  else
    let+ eq, ctxt =
      Gas_monad.run ctxt
      @@
      let open Gas_monad.Syntax in
      let* keq = ty_eq ~error_details:Fast kty1 kty2 in
      let+ veq = ty_eq ~error_details:Fast vty1 vty2 in
      (keq, veq)
    in
    match eq with
    | Error Inconsistent_types_fast -> (None, ctxt)
    | Ok (Eq, Eq) -> (Some ((Eq, Eq) : (k1, k2) eq * (v1, v2) eq), ctxt)

module Map = struct
  module M = Big_map_cache_context_map

  type t = big_map_cache_context

  let empty = M.empty

  let find :
      type k v.
      context ->
      (k, v, _) tid ->
      t ->
      ((k, v) big_map_cache option * context) tzresult =
   fun ctxt ((id, _, _) as tid) t ->
    let open Result_syntax in
    match M.find id t with
    | None -> return (None, ctxt)
    | Some
        (Ex_big_map_cache
          (Big_map_cache {id; key_type; value_type; _} as cache)) -> (
        let+ eq, ctxt = tid_eq ctxt (id, key_type, value_type) tid in
        match eq with
        | None ->
            (* INVARIANT: Each cache should be mapped by its typed id *)
            assert false
        | Some (Eq, Eq) -> (Some (cache : (k, v) big_map_cache), ctxt))

  let update :
      type k v.
      context ->
      (k, v, _) tid ->
      (context ->
      (k, v) big_map_cache option ->
      ((k, v) big_map_cache option * context) tzresult) ->
      t ->
      (t * context) tzresult =
   fun ctxt ((id, _, _) as tid) f t ->
    let open Result_syntax in
    let* old_cache_opt, ctxt = find ctxt tid t in
    let+ new_cache_opt, ctxt = f ctxt old_cache_opt in
    match (old_cache_opt, new_cache_opt) with
    | None, None -> (t, ctxt)
    | Some _, None -> (M.remove id t, ctxt)
    | (None | Some _), Some cache -> (M.add id (Ex_big_map_cache cache) t, ctxt)
end

module Context = struct
  type t = Map.t

  let init = Map.empty

  let find_and_cache_by_hash ctxt tid key t =
    let open Lwt_result_syntax in
    let*? cache_opt, ctxt = Map.find ctxt tid t in
    let cache = Option.value cache_opt ~default:(empty tid) in
    let* value, cache, ctxt = find_and_cache_by_hash ctxt key cache in
    let*? t, ctxt =
      Map.update ctxt tid (fun ctxt _ -> ok (Some cache, ctxt)) t
    in
    return (value, t, ctxt)
end
