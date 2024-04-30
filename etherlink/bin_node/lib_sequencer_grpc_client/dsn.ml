(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech    <contact@trili.tech>                      *)
(*                                                                           *)
(*****************************************************************************)

type t = H2_lwt_unix.Client.t

let make address port = Tezos_grpc.Client.make address port

let submit_transactions_rpc =
  Tezos_grpc.Client.Rpc.make
    Narwhal.Narwhal.Transactions.submitTransaction
    ~service:"narwhal.Transactions"
    ~method_:"SubmitTransaction"

let monitor_preblocks_rpc =
  Tezos_grpc.Client.Rpc.make
    Exporter.Exporter.Exporter.export
    ~service:"exporter.Exporter"
    ~method_:"Export"

let submit_transaction ?timeout client tx_data =
  Tezos_grpc.Client.call ?timeout ~rpc:submit_transactions_rpc client tx_data

let monitor_preblocks client ~since =
  let open Lwt_result_syntax in
  let* Tezos_grpc.Client.{stream; _} =
    Tezos_grpc.Client.streamed_call client ~rpc:monitor_preblocks_rpc since
  in
  return
  @@ Lwt_stream.map
       (fun subdag ->
         Result.map
           (fun Exporter.Exporter.SubDag.{payloads; _} ->
             let rev_txs =
               List.fold_left
                 (fun txs batches -> List.append (List.concat batches) txs)
                 []
                 payloads
             in
             List.rev rev_txs)
           subdag)
       stream
