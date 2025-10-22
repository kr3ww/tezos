(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context
open Script_native_types
open Script_typed_ir

module Helpers = struct
  open Micheline

  (* Node describing a type in its typed and untyped version, that serves as
     combinator to define native contract types. *)
  type 'a ty_node = {untyped : Script.node; typed : 'a ty_ex_c}

  let prim ?(loc = dummy_location) ?(annot = []) ?named prim args =
    let annot = match named with Some name -> name :: annot | None -> annot in
    Prim (loc, prim, args, annot)

  let int_ty ?loc () =
    {untyped = prim ?loc Script.T_int []; typed = Ty_ex_c int_t}

  let unit_ty ?loc () =
    {untyped = prim ?loc Script.T_unit []; typed = Ty_ex_c unit_t}

  let pair_ty (type a b) ?(loc = dummy_location)
      ({untyped = unty1; typed = Ty_ex_c ty1; _} : a ty_node)
      ({untyped = unty2; typed = Ty_ex_c ty2; _} : b ty_node) :
      (a * b) ty_node tzresult =
    let open Result_syntax in
    let+ pair_t = Script_typed_ir.pair_t loc ty1 ty2 in
    {untyped = prim ~loc Script.T_pair [unty1; unty2]; typed = pair_t}

  let or_ty (type l r) ?(loc = dummy_location)
      ({untyped = untyl; typed = Ty_ex_c tyl; _} : l ty_node)
      ({untyped = untyr; typed = Ty_ex_c tyr; _} : r ty_node) :
      (l, r) or_ ty_node tzresult =
    let open Result_syntax in
    let+ typed = Script_typed_ir.or_t loc tyl tyr in
    {untyped = prim ~loc Script.T_or [untyl; untyr]; typed}

  let make_entrypoint_leaf (type t) ?(loc = dummy_location) name
      ({untyped; typed} : t ty_node) =
    let open Result_syntax in
    let untyped =
      match untyped with
      | Prim (loc, prim, args, annot) -> Prim (loc, prim, args, name :: annot)
      | untyped -> untyped
    in
    let* name = Entrypoint.of_string_strict ~loc name in
    let at_node = Some {name; original_type_expr = untyped} in
    return ({typed; untyped}, {at_node; nested = Entrypoints_None})

  let make_entrypoint_node (type left right) ?loc
      ((left_ty, left_etp) : left ty_node * left entrypoints_node)
      ((right_ty, right_etp) : right ty_node * right entrypoints_node) =
    let open Result_syntax in
    let* node_ty = or_ty ?loc left_ty right_ty in
    let entrypoints = Entrypoints_Or {left = left_etp; right = right_etp} in
    return (node_ty, {at_node = None; nested = entrypoints})

  let finalize_entrypoint (type t)
      ((ty, entrypoint) : t ty_node * t entrypoints_node) =
    (ty, {root = entrypoint; original_type_expr = ty.untyped})
end

type ('arg, 'storage, 'output) view = {
  name : Script_string.t;
  input_ty : 'arg ty_ex_c;
  output_ty : 'output ty_ex_c;
  implementation :
    context * step_constants ->
    'arg ->
    'storage ->
    ('output * context) tzresult Lwt.t;
}

type 'storage ex_view =
  | Ex_view : ('arg, 'storage, 'output) view -> 'storage ex_view

type 'storage view_map = (Script_string.t, 'storage ex_view) map

module Accumulator_contract = struct
  open Helpers
  open Script_native_types.Accumulator_types

  let add_ty_entrypoint = make_entrypoint_leaf "add" (int_ty ())

  let reset_ty_entrypoint = make_entrypoint_leaf "reset" (unit_ty ())

  let arg_type =
    let open Result_syntax in
    let* add_ty_entrypoint in
    let* reset_ty_entrypoint in
    make_entrypoint_node add_ty_entrypoint reset_ty_entrypoint

  let storage_type : storage ty_node tzresult = pair_ty (int_ty ()) (int_ty ())

  let arg_type_and_entrypoints : (arg ty_node * arg entrypoints) tzresult =
    let open Result_syntax in
    let+ arg_type in
    finalize_entrypoint arg_type

  let execute (ctxt, _) (value : arg) (acc, count) =
    match value with
    | L value ->
        Lwt.return_ok
          ((Script_list.empty, Script_int.(add value acc, add one count)), ctxt)
    | R () ->
        Lwt.return_ok
          ((Script_list.empty, Script_int.(zero, add one count)), ctxt)

  let get_accumulator_view =
    let open Result_syntax in
    let* name = Script_string.of_string "accumulator" in
    let {typed = input_ty; _} = unit_ty () in
    let {typed = output_ty; _} = int_ty () in
    let implementation (ctxt, _sc) () (acc, _counter) =
      Lwt.return_ok (acc, ctxt)
    in
    return {name; input_ty; output_ty; implementation}

  let views : 'storage view_map tzresult =
    let open Result_syntax in
    let* ({name = get_accumulator_name; _} as get_accumulator) =
      get_accumulator_view
    in
    return
    @@ Script_map.update
         get_accumulator_name
         (Some (Ex_view get_accumulator))
         (Script_map.empty string_t)
end

module CLST_contract = struct
  open Helpers
  open Script_native_types.CLST_types

  let arg_type : arg ty_node = unit_ty ()

  let arg_type_and_entrypoints : arg ty_node * arg entrypoints = assert false

  let storage_type = unit_ty ()

  let views : storage view_map = Script_map.empty string_t

  let execute (ctxt, _) (_ : arg) () =
    Lwt.return_ok ((Script_list.empty, ()), ctxt)
end

type ex_kind = Ex_kind : ('arg, 'storage) kind -> ex_kind

let get_typed_kind = function
  | Script_native_repr.Accumulator -> Ex_kind Accumulator_kind
  | CLST -> Ex_kind CLST_kind

type ex_kind_and_types =
  | Ex_kind_and_types :
      (('arg, 'storage) kind * ('arg, _, 'storage, _) types)
      -> ex_kind_and_types

let get_typed_kind_and_types =
  let open Result_syntax in
  function
  | Script_native_repr.Accumulator ->
      let* {typed = Ty_ex_c arg_type; _}, entrypoints =
        Accumulator_contract.arg_type_and_entrypoints
      in
      let+ {typed = Ty_ex_c storage_type; _} =
        Accumulator_contract.storage_type
      in
      Ex_kind_and_types (Accumulator_kind, {arg_type; storage_type; entrypoints})
  | Script_native_repr.CLST ->
      let {typed = Ty_ex_c arg_type; _}, entrypoints =
        CLST_contract.arg_type_and_entrypoints
      in
      let {typed = Ty_ex_c storage_type; _} = CLST_contract.storage_type in
      return
        (Ex_kind_and_types (CLST_kind, {arg_type; storage_type; entrypoints}))

let get_views : type arg storage.
    (arg, storage) kind -> storage view_map tzresult = function
  | Accumulator_kind -> Accumulator_contract.views
  | CLST_kind -> Ok CLST_contract.views

let execute (type arg storage) (ctxt, step_constants)
    (kind : (arg, storage) kind) (arg : arg) (storage : storage) :
    ((operation Script_list.t, storage) pair * context, error trace) result
    Lwt.t =
  match kind with
  | Accumulator_kind ->
      Accumulator_contract.execute (ctxt, step_constants) arg storage
  | CLST_kind -> CLST_contract.execute (ctxt, step_constants) arg storage

module Internal_for_tests = struct
  type 'a ty_node = 'a Helpers.ty_node = {
    untyped : Script.node;
    typed : 'a ty_ex_c;
  }

  type ('arg, 'storage) tys = 'arg Helpers.ty_node * 'storage Helpers.ty_node

  type ex_ty_node = Ex : ('arg, 'storage) tys -> ex_ty_node

  let types_of_kind =
    let open Result_syntax in
    function
    | Script_native_repr.Accumulator ->
        let* arg_type, _entrypoints = Accumulator_contract.arg_type in
        let* storage_type = Accumulator_contract.storage_type in
        return (Ex (arg_type, storage_type))
    | Script_native_repr.CLST ->
        let arg_type = CLST_contract.arg_type in
        let storage_type = CLST_contract.storage_type in
        return (Ex (arg_type, storage_type))
end
