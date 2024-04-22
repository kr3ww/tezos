(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_protocol_environment
open Context

module C = struct
  include Tezos_context.Context

  let set_protocol = add_protocol
end

type backend = Irmin | Brassaia | Both

let backend =
  match Sys.getenv_opt "TEZOS_CONTEXT_BACKEND" with
  | Some "irmin" -> Irmin
  | Some "brassaia" -> Brassaia
  | Some "both" -> Both
  | _ -> Irmin

let impl_name =
  match backend with
  | Irmin -> "shell-irmin"
  | Brassaia -> "shell-brassaia"
  | Both -> "shell-brassaia-irmin"

(* create a first-class context module depending of the backend *)
(* module type Context = module type of Tezos_context.Context with type index = int

   let context_module =
     match backend with
     | Irmin -> (module Tezos_context.Context : Context)
     | Brassaia ->
         (module Tezos_context_brassaia.Tezos_context.Context : Context
           with type index = Tezos_context_brassaia.Tezos_context.Context.index)
     | Both -> assert false *)

include Register (C)

(* Use TEZOS_CONTEXT_BACKEND environment variable to choose the backend *)
(* let backend =
     match Sys.getenv_opt "TEZOS_CONTEXT_BACKEND" with
     | Some "irmin" -> Irmin
     | Some "brassaia" -> Brassaia
     | Some "both" -> Both
     | _ -> Irmin

   let impl_name =
     match backend with
     | Irmin -> "shell-irmin"
     | Brassaia -> "shell-brassaia"
     | Both -> "shell-brassaia-irmin" *)

let checkout index context_hash =
  let open Lwt_syntax in
  match backend with
  | Irmin ->
      let+ oc = Tezos_context.Context.checkout index context_hash in
      Option.map
        (fun ctxt ->
          Context.make ~ops ~ctxt ~kind:Context ~equality_witness ~impl_name)
        oc
  | Brassaia ->
      let+ oc =
        Tezos_context_brassaia.Tezos_context.Context.checkout
          (Obj.magic index)
          context_hash
      in
      Option.map
        (fun ctxt ->
          Context.make ~ops ~ctxt ~kind:Context ~equality_witness ~impl_name)
        (Obj.magic oc)
  | Both -> assert false

let checkout_exn index context_hash =
  let open Lwt_syntax in
  match backend with
  | Irmin ->
      let+ ctxt = Tezos_context.Context.checkout_exn index context_hash in
      Context.make ~ops ~ctxt ~kind:Context ~equality_witness ~impl_name
  | Brassaia ->
      let+ ctxt =
        Obj.magic
        @@ Tezos_context_brassaia.Tezos_context.Context.checkout_exn
             (Obj.magic index)
             context_hash
      in
      Context.make ~ops ~ctxt ~kind:Context ~equality_witness ~impl_name
  | Both -> assert false

let wrap_disk_context ctxt =
  Context.make ~ops ~ctxt ~kind:Context ~equality_witness ~impl_name

let unwrap_disk_context : t -> Tezos_context.Context.t = function
  | Context.Context {ctxt; kind = Context; _} -> ctxt
  | Context.Context t ->
      err_implementation_mismatch ~expected:impl_name ~got:t.impl_name
