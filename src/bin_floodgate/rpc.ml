(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Lwt.Syntax
open Tezos_rpc

type tx = Efunc.Private.b

let send_raw_transaction_input_encoding =
  let open Data_encoding in
  conv
    (fun (params : Efunc.Private.b) -> ((), (), (), "0x" ^ (params :> string)))
    (fun ((), (), (), params) ->
      assert (String.sub params 0 2 = "0x") ;
      Efunc.Private.b (String.sub params 2 (String.length params - 2)))
    (obj4
       (req "jsonrpc" (constant "2.0"))
       (req "method" (constant "eth_sendRawTransaction"))
       (req "id" (constant "0"))
       (req "params" (tup1 string)))

let send_raw_transaction_batch_service :
    ([`POST], unit, unit, unit, tx list, unit) Service.t =
  Service.post_service
    ~query:Query.empty
    ~input:(Data_encoding.list send_raw_transaction_input_encoding)
    ~output:Data_encoding.unit
    Path.open_root

let call_send_raw_transaction_batch endpoint tx =
  Tezos_rpc_http_client_unix.RPC_client_unix.call_service
    [Tezos_rpc_http.Media_type.json]
    ~base:endpoint
    send_raw_transaction_batch_service
    ()
    ()
    tx

let split sends =
  let max = Constants.max_batch_length in
  let curr = ref 0 in
  let l, ll =
    List.fold_left
      (fun (l, ll) e ->
        let l, ll =
          if !curr >= max then (
            curr := 0 ;
            ([], List.rev l :: ll))
          else (l, ll)
        in
        incr curr ;
        (e :: l, ll))
      ([], [])
      sends
  in
  let ll = match l with [] -> ll | _ -> List.rev l :: ll in
  List.rev ll

let send_transaction_batch ~(sends : tx list) ~endpoint =
  Lwt_list.fold_left_s
    (fun res sends ->
      match res with
      | Error _ -> Lwt.return res
      | Ok () ->
          let n = List.length sends in
          let () = Format.eprintf "### INJECT %d TXS@." n in
          let* res = call_send_raw_transaction_batch endpoint sends in
          let () = Format.eprintf "### INJECTED %d TXS, sleeping 1.3s@." n in
          let* () = Lwt_unix.sleep 1.3 in
          let () = Format.eprintf "### SLEPT@." in
          Lwt.return res)
    (Ok ())
    (split sends)
