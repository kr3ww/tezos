(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2022 Trili Tech, <contact@trili.tech>                       *)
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

module type PVM = sig
  include Sc_rollup_PVM_sig.S

  val parse_boot_sector : string -> string option

  val pp_boot_sector : Format.formatter -> string -> unit

  (* Required by L2 node: *)

  (** [get_tick state] gets the total tick counter for the given PVM state. *)
  val get_tick : state -> Sc_rollup_tick_repr.t Lwt.t

  (** PVM status *)
  type status = unit

  (** [get_status ~is_reveal_enabled state] gives you the current execution status for the PVM. *)
  val get_status :
    is_reveal_enabled:Sc_rollup_PVM_sig.is_reveal_enabled ->
    state ->
    status Lwt.t

  (** [get_outbox outbox_level state] returns the outbox in [state]
     for a given [outbox_level]. *)
  val get_outbox :
    Raw_level_repr.t -> state -> Sc_rollup_PVM_sig.output list Lwt.t
end

(** Build a WebAssembly PVM using the given proof-supporting context. *)
module Make (Context : Sc_rollup_PVM_sig.Generic_pvm_context_sig) :
  PVM
    with type context = Context.Tree.t
     and type state = Context.tree
     and type proof = Context.proof

(** This PVM is used for verification in the Protocol. [produce_proof] always returns [None]. *)
module Protocol_implementation :
  PVM
    with type context = Context.t
     and type state = Context.tree
     and type proof = Context.Proof.tree Context.Proof.t
