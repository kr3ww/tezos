(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module type S = sig
  val replay :
    l2_chains:L2_chain_id.t list ->
    ?log_file:string ->
    ?profile:bool ->
    ?alter_evm_state:(Irmin_context.tree -> Irmin_context.tree tzresult Lwt.t) ->
    Ethereum_types.quantity ->
    Evm_state.apply_result tzresult Lwt.t

  val execute :
    l2_chain_id:L2_chain_id.t ->
    ?alter_evm_state:(Irmin_context.tree -> Irmin_context.tree tzresult Lwt.t) ->
    Simulation.Encodings.simulate_input ->
    Ethereum_types.Block_parameter.extended ->
    Irmin_context.tree tzresult Lwt.t
end

module No_execution : S = struct
  let replay ~l2_chains:_ ?log_file:_ ?profile:_ ?alter_evm_state:_ _ =
    Lwt_result_syntax.tzfail Tracer_types.Not_supported

  let execute ~l2_chain_id:_ ?alter_evm_state:_ _ _ =
    Lwt_result_syntax.tzfail Tracer_types.Not_supported
end
