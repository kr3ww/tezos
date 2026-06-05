(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022-2024 TriliTech <contact@trili.tech>                    *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

open Protocol
open Alpha_context

(** Mutable API for the PVM.
    - PVM functions which update the state in-place instead of returning a new
    state.

    This API helps the RISC-V PVM avoid unnecessary state copying. *)
module type MUTABLE_STATE_S = sig
  type t

  type repo

  type hash

  type status

  (** [empty ()] is the empty state.  *)
  val empty : unit -> t

  (** [find context] returns the PVM state stored in the [context], if any. *)
  val find : ('a, repo, t) Context_sigs.t -> t option Lwt.t

  (** [lookup state path] returns the data stored for the path [path] in the
      PVM state [state].  *)
  val lookup : t -> string list -> bytes option Lwt.t

  (** [set context state] saves the PVM state [state] in the context and
      returns the updated context. Note: [set] does not perform any write on
      disk, this information must be committed using {!val:Context.commit}. *)
  val set : ('a, repo, t) Context_sigs.t -> t -> unit Lwt.t

  val get_tick : t -> Sc_rollup.Tick.t Lwt.t

  val get_current_level : t -> int32 option Lwt.t

  val get_outbox : int32 -> t -> Sc_rollup.output list Lwt.t

  val get_status :
    is_reveal_enabled:Sc_rollup.is_reveal_enabled -> t -> status Lwt.t

  val state_hash : t -> hash Lwt.t

  val set_initial_state : empty:t -> unit Lwt.t

  val install_boot_sector : t -> string -> unit Lwt.t

  val is_input_state :
    is_reveal_enabled:Sc_rollup.is_reveal_enabled ->
    t ->
    Sc_rollup.input_request Environment.Lwt.t

  val set_input : Sc_rollup.input -> t -> unit Lwt.t

  val eval_many :
    ?check_invalid_kernel:bool ->
    ?fallback_to_slow_vm:bool ->
    reveal_builtins:Tezos_scoru_wasm.Builtins.reveals ->
    write_debug:Tezos_scoru_wasm.Builtins.write_debug ->
    is_reveal_enabled:Sc_rollup.is_reveal_enabled ->
    ?stop_at_snapshot:bool ->
    max_steps:int64 ->
    t ->
    int64 Lwt.t

  module Inspect_durable_state : sig
    val lookup : t -> string list -> bytes option Lwt.t
  end

  module Internal_for_tests : sig
    val insert_failure : t -> unit Lwt.t
  end
end

(** Node-supplied inputs for refutation proof production.

    This is exactly what the protocol's
    {!Sc_rollup.Proof.PVM_with_context_and_state} requires *except* the
    protocol PVM module itself, the evaluation [state] and the [context]
    (which the plugin owns).  Passing these as a separate module lets the
    plugin keep [state] and the protocol PVM module private:
    they never escape to the L2 node. *)
module type REFUTATION_INPUT = sig
  val reveal : Sc_rollup_reveal_hash.t -> string option Lwt.t

  module Inbox_with_history : sig
    val inbox : Sc_rollup.Inbox.history_proof

    val get_history :
      Sc_rollup.Inbox.Hash.t -> Sc_rollup.Inbox.history_proof option Lwt.t

    val get_payloads_history :
      Sc_rollup.Inbox_merkelized_payload_hashes.Hash.t ->
      Sc_rollup.Inbox_merkelized_payload_hashes.History.t Lwt.t
  end

  module Dal_with_history : sig
    val confirmed_slots_history : Dal.Slots_history.t

    val get_history : Dal.Slots_history.hash -> Dal.Slots_history.t option Lwt.t

    val page_info : (Dal.Page.content * Dal.Page.proof) option

    val dal_activation_level : Raw_level.t option

    val dal_attested_slots_validity_lag : int
  end
end

(** Desired module type of a PVM from the L2 node's perspective.

    The protocol evaluation state is kept plugin-internal and never
    escapes to the node: only the context-persisted state
    ([Ctxt_wrapper.state]) and the items below are exposed. *)
module type S = sig
  type repo

  module Ctxt_wrapper : Context.Wrapper.S with type repo = repo

  (** State hashes of the PVM. *)
  type hash = Sc_rollup.State_hash.t

  (** Read/write index on the PVM's context backend. *)
  type context = ([`Read | `Write], repo) Context_sigs.raw_index

  (** The PVM's outbox proof.  Kept abstract: the L2 node only threads it
      between {!output_proof_encoding} and {!output_info_of_output_proof}
      (e.g. to decode an outbox proof carried by an L1 operation). *)
  type output_proof

  val output_proof_encoding : output_proof Data_encoding.t

  val output_info_of_output_proof : output_proof -> Sc_rollup.output_info

  (** [parse_boot_sector s] parses [s] as a boot sector for this PVM,
      returning [None] if [s] is not a valid boot sector. *)
  val parse_boot_sector : string -> string option

  (** Kind of the PVM. *)
  val kind : Sc_rollup.Kind.t

  (** PVM status *)
  type status

  (** [string_of_status status] returns a string representation of [status]. *)
  val string_of_status : status -> string

  val new_dissection :
    default_number_of_sections:int ->
    start_chunk:Sc_rollup.Dissection_chunk.t ->
    our_stop_chunk:Sc_rollup.Dissection_chunk.t ->
    Sc_rollup.Tick.t list

  (** Mutable state API which allows updating the PVM state in-place.

      [t] is intentionally not constrained to [Ctxt_wrapper.mut_state],
      so a PVM whose mutable evaluation state is richer than the
      context-persisted state can still satisfy this signature. *)
  module Mutable_state :
    MUTABLE_STATE_S
      with type repo = repo
       and type hash = hash
       and type status = status

  (** [mut_state_of_ctxt_mut_state s] promotes a persisted
      [Ctxt_wrapper.mut_state] to the plugin's [Mutable_state.t].  Plugins
      whose [Mutable_state.t] equals [Ctxt_wrapper.mut_state] return [s]
      unchanged. *)
  val mut_state_of_ctxt_mut_state :
    Ctxt_wrapper.mut_state -> Mutable_state.t Lwt.t

  (** [produce_serialized_output_proof context state output] produces the
      outbox proof witnessing that [output] belongs to [state]'s outbox and
      returns it serialized.  The promotion of the persisted
      [state] is performed internally so the immutable PVM [state] does not
      escape the plugin. *)
  val produce_serialized_output_proof :
    context ->
    Ctxt_wrapper.mut_state ->
    Sc_rollup.output ->
    string tzresult Lwt.t

  (** [produce_refutation_proof context state ~metadata ~find_dal_parameters
      ~is_reveal_enabled ~inbox_level input] produces the refutation proof for
      the execution step starting at the (persisted) [state] and returns it
      serialized.  The promotion of [state] and every use of
      the protocol PVM module (proof production, [pvm_step] deserialization and
      the self-validation check) are performed internally, so neither the
      immutable PVM [state] nor the protocol PVM module escape the plugin. *)
  val produce_refutation_proof :
    context ->
    Ctxt_wrapper.mut_state ->
    metadata:Sc_rollup.Metadata.t ->
    find_dal_parameters:
      (Raw_level.t ->
      Constants.Parametric.dal Environment.Error_monad.tzresult Lwt.t) ->
    is_reveal_enabled:Sc_rollup.is_reveal_enabled ->
    inbox_level:Raw_level.t ->
    (module REFUTATION_INPUT) ->
    string tzresult Lwt.t

  (** Expose unsafe state patching functions for manual intervention.
      At the moment this feature is only used to increase the maximum number of
      ticks of the WASM PVM in a non refutable setting.  *)
  module Unsafe_patches : sig
    type t

    (** [of_patch p] returns the PVM patch if it has a corresponding one. *)
    val of_patch : Pvm_patches.unsafe_patch -> t tzresult

    val apply_mutable : Mutable_state.t -> t -> unit Lwt.t
  end
end
