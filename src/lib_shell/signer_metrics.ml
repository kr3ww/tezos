(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let namespace = "signer"

module Signature = struct
  let subsystem = "signature"

  module B : sig
    val spec : Prometheus.Histogram_spec.t
  end = struct
    (* adjust buckets start/interval if needed *)
    let spec = Prometheus.Histogram_spec.of_linear 0.0001 0.0001 10
  end

  module H = Prometheus.Histogram (B)

  let duration =
    H.v ~help:"Average time in seconds" ~namespace ~subsystem "duration"

  let update_duration v =
    let open Lwt_result_syntax in
    let () = H.observe duration v in
    return_unit
end

let build_rpc_directory () =
  let dir = Tezos_rpc.Directory.empty in
  Tezos_rpc.Directory.register
    dir
    (Tezos_rpc.Service.subst0 Signer_metrics_services.Signature.update_duration)
    (fun () () -> Signature.update_duration)
