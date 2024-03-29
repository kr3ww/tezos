(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Functori, <contact@functori.com>                       *)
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

module type S = sig
  module Parameters : Injector_sigs.PARAMETERS

  include Injector_sigs.TYPES with module Parameters := Parameters

  type simple_kind = Internal_process | External_process

  type kind =
    | Internal of {cctxt : Client_context.full; l1_ctxt : Layer_1.t}
    | External of {base_dir : string; endpoint : Uri.t; process_path : string}

  val init :
    data_dir:string ->
    ?retention_period:int ->
    ?allowed_attempts:int ->
    ?injection_ttl:int ->
    signers:
      (Signature.public_key_hash list
      * Injector_sigs.injection_strategy
      * Parameters.Tag.t list)
      list ->
    Parameters.state ->
    kind ->
    unit tzresult Lwt.t

  val kind : unit -> simple_kind

  val add_pending_operation :
    Parameters.Operation.t -> Inj_operation.id tzresult Lwt.t

  val inject : ?tags:Parameters.Tag.t list -> unit -> unit tzresult Lwt.t

  val operation_status : Inj_operation.Id.t -> status option tzresult Lwt.t

  val shutdown : unit -> unit Lwt.t
end

module Make (I : Injector_sigs.S) :
  S
    with module Parameters := I.Parameters
     and module Inj_operation = I.Inj_operation
