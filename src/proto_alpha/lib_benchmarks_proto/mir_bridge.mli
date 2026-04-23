(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Bridge between OCaml Michelson typed stacks and the MIR interpreter. *)

(** [push_stack ctxt parser mir_stack stack_ty stack_val] walks the typed
    stack [stack_val] described by [stack_ty] and pushes each element onto
    [mir_stack] via the MIR FFI.

    The [ctxt] is used for gas accounting during unparsing. Elements are
    pushed bottom-up so the MIR stack has the correct ordering. *)
val push_stack :
  Alpha_context.t ->
  Octez_mir.Mir_gen.parser_handle ->
  Octez_mir.Mir_gen.stack_handle ->
  ('a, 'b) Script_typed_ir.stack_ty ->
  'a * 'b ->
  unit tzresult Lwt.t

(** Convert a Micheline node (with prim encoding) to its
    human-readable text representation. *)
val node_to_string : Alpha_context.Script.node -> string
