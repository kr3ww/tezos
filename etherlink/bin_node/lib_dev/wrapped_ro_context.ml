(* Inspired from memory context *)

module type S = Tezos_context_sigs.Context.TEZOS_CONTEXT

module Tezlink_context = struct
  include Tezos_context.Context

  let set_protocol = add_protocol
end

open Tezos_protocol_environment

type t = Tezlink_context.t

include Register (Tezlink_context)

let impl_name = "tezlink_ro_context"

let project : Context.t -> t =
 fun (Context.Context t) ->
  match t.kind with
  | Context -> t.ctxt
  | _ -> err_implementation_mismatch ~expected:impl_name ~got:t.impl_name

let inject : t -> Context.t =
 fun ctxt -> Context.make ~ops ~ctxt ~kind:Context ~equality_witness ~impl_name
(*
let empty = inject (Tezlink_context.empty ())

let encoding : Context.t Data_encoding.t =
  let open Data_encoding in
  conv project inject Tezlink_context.encoding

let wrap_memory_context = inject

let unwrap_memory_context = project
 *)
