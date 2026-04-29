(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bridge between OCaml Michelson typed stacks and the MIR interpreter.

    Converts OCaml-side typed values to canonical Micheline binary, then
    pushes them onto a MIR stack handle via the FFI binding
    [Octez_mir.Mir_gen.mir_stack_push_value_bin]. *)

(** Convert a Micheline node (with prim encoding) to its human-readable text
    representation. Used by callers that still need to feed text to the MIR
    parser (e.g. for instruction parsing). *)
let node_to_string (node : Alpha_context.Script.node) : string =
  let string_node =
    Micheline.map_node
      (fun _loc -> {Micheline_printer.comment = None})
      Michelson_v1_primitives.string_of_prim
      node
  in
  Format.asprintf "%a" Micheline_printer.print_expr string_node

(** [push_stack ctxt mir_stack stack_ty stack_val] walks the typed stack
    described by [stack_ty] and [stack_val], encodes each element to
    canonical Micheline binary, and pushes them onto [mir_stack].

    Elements are pushed bottom-up so the MIR stack ends up with the correct
    ordering (the last element pushed is the top of the stack). *)
let rec push_stack : type a b.
    Alpha_context.t ->
    Octez_mir.Mir_gen.stack_handle ->
    (a, b) Script_typed_ir.stack_ty ->
    a * b ->
    unit tzresult Lwt.t =
 fun ctxt mir_stack stack_ty (top, rest) ->
  let open Lwt_result_syntax in
  match stack_ty with
  | Script_typed_ir.Bot_t -> return_unit
  | Script_typed_ir.Item_t (ty, rest_ty) -> (
      (* Push rest first (bottom-up) so top ends up on top of the MIR stack. *)
      let* () = push_stack ctxt mir_stack rest_ty rest in
      let*? ty_node, _ctxt =
        Environment.wrap_tzresult (Script_ir_unparser.unparse_ty ~loc:0 ctxt ty)
      in
      let ty_bytes =
        Data_encoding.Binary.to_bytes_exn
          Alpha_context.Script.expr_encoding
          (Micheline.strip_locations ty_node)
      in
      let* val_expr, _ctxt =
        Lwt.map
          Environment.wrap_tzresult
          (Script_ir_translator.unparse_data
             ctxt
             Script_ir_unparser.Readable
             ty
             top)
      in
      let val_bytes =
        Data_encoding.Binary.to_bytes_exn
          Alpha_context.Script.expr_encoding
          val_expr
      in
      match
        Octez_mir.Mir_gen.mir_stack_push_value_bin mir_stack ty_bytes val_bytes
      with
      | Ok () -> return_unit
      | Error msg -> failwith "mir_stack_push_value_bin: %s" msg)
