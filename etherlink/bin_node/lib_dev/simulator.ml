(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module type SimulationBackend = sig
  val simulate_and_read :
    input:Simulation.Encodings.simulate_input ->
    Simulation.simulation_result tzresult Lwt.t
end

module Make (SimulationBackend : SimulationBackend) = struct
  let call_simulation ~log_file ~input_encoder ~input =
    let open Lwt_result_syntax in
    let*? messages = input_encoder input in
    let insight_requests =
      [Simulation.Encodings.Durable_storage_key ["evm"; "simulation_result"]]
    in
    SimulationBackend.simulate_and_read
      ~input:
        {
          messages;
          reveal_pages = None;
          insight_requests;
          log_kernel_debug_file = Some log_file;
        }

  let simulate_call call =
    call_simulation
      ~log_file:"simulate_call"
      ~input_encoder:Simulation.encode
      ~input:call

  let estimate_gas call =
    call_simulation
      ~log_file:"estimate_gas"
      ~input_encoder:Simulation.encode
      ~input:call

  let is_tx_valid tx_raw =
    call_simulation
      ~log_file:"tx_validity"
      ~input_encoder:Simulation.encode_tx
      ~input:tx_raw
end
