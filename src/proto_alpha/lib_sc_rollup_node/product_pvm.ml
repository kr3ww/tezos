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

module Proof_format =
  Irmin_context.Proof
    (struct
      include Sc_rollup.State_hash

      let of_context_hash = Sc_rollup.State_hash.context_hash_to_state_hash
    end)
    (struct
      let proof_encoding =
        Tezos_context_merkle_proof_encoding.Merkle_proof_encoding.V2.Tree2
        .tree_proof_encoding
    end)

module Product_WASM_pvm = struct
  module PVM = Alpha_context.Sc_rollup.Product_WASM_PVM.Make (Proof_format)
  include PVM

  type tree = Irmin_context.tree

  type repo = Irmin_context.repo

  let kind = Sc_rollup.Kind.Product_wasm

  let eval_many ?check_invalid_kernel:_ ~reveal_builtins:_ ~write_debug:_
      ~is_reveal_enabled:_ ?stop_at_snapshot:_ ~max_steps:_ state =
    Lwt.return (state, 1L)

  let string_of_status () = "Running product..."

  module Ctxt_wrapper = Context_wrapper.Irmin

  let new_dissection = Game_helpers.default_new_dissection

  module Mutable_state :
    Pvm_sig.MUTABLE_STATE_S
      with type hash = hash
       and type t = Ctxt_wrapper.mut_state = struct
    type t = tree ref

    type hash = Sc_rollup.State_hash.t

    let get_tick state = get_tick !state

    let state_hash state = state_hash !state

    let is_input_state ~is_reveal_enabled state =
      is_input_state ~is_reveal_enabled !state

    let set_input input state =
      let open Lwt_syntax in
      let* imm_state = set_input input !state in
      state := imm_state ;
      return_unit

    let eval_many ?check_invalid_kernel ~reveal_builtins ~write_debug
        ~is_reveal_enabled ?stop_at_snapshot ~max_steps mut_state =
      let open Lwt_syntax in
      let* imm_state, steps =
        eval_many
          ?check_invalid_kernel
          ~reveal_builtins
          ~write_debug
          ~is_reveal_enabled
          ?stop_at_snapshot
          ~max_steps
          !mut_state
      in
      mut_state := imm_state ;
      return steps

    module Internal_for_tests = struct
      let insert_failure state =
        let open Lwt_syntax in
        let* imm_state = Internal_for_tests.insert_failure !state in
        state := imm_state ;
        return_unit
    end
  end

  (** WASM PVM Mutable API works by holding a reference to an immutable state 
      and wrapping all immutable functionality around the reference *)
  module State = Irmin_context.PVMState

  type unsafe_patch =
    | Increase_max_nb_ticks of int64
    | Patch_durable_storage of {key : string; value : string}

  module Inspect_durable_state = struct
    let lookup state keys = State.lookup state keys
  end

  module Unsafe_patches = struct
    type t = unsafe_patch

    let of_patch (p : Pvm_patches.unsafe_patch) =
      match p with
      | Increase_max_nb_ticks max_nb_ticks ->
          Ok (Increase_max_nb_ticks max_nb_ticks)
      | Patch_durable_storage {key; value} ->
          Ok (Patch_durable_storage {key; value})

    let apply state _unsafe_patch = Lwt.return state
  end
end

include Product_WASM_pvm

module type Product_State = module type of State
