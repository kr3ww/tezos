(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let loop ~endpoint ~accounts =
  let open Lwt.Syntax in
  let receiver_account_addr = Constants.receiver_account_addr in
  let receiver_account = Efunc.Eth.a (String.sub receiver_account_addr 2 40) in

  let rec loop iteration =
    let () = Format.printf "%d's flood loop" iteration in
    let before = Unix.gettimeofday () in
    let* sends =
      accounts
      |> Lwt_list.map_s (fun from ->
             let op =
               Craft.craft
                 ~value:Constants.flood_transaction_amount
                 ~from
                 ~to_:receiver_account
             in
             Lwt.return op)
    in

    let txs = List.length sends in
    let crafted = Unix.gettimeofday () in

    Format.eprintf "### Make %d TXS@." txs ;
    let* res = Rpc.send_transaction_batch ~sends ~endpoint in
    let () =
      match res with
      | Ok () -> ()
      | Error err ->
          let () =
            Format.eprintf
              "@[Error during loop numner %d:@ %a@]"
              iteration
              Tezos_base.TzPervasives.pp_print_trace
              err
          in
          exit 1
    in

    let injected = Unix.gettimeofday () in

    Format.eprintf
      "End of loop number %d, %d transactions crafted in %f secs, injected in \
       %f secs"
      iteration
      txs
      (crafted -. before)
      (injected -. crafted) ;
    loop (iteration + 1)
  in
  loop 0

let main endpoint index =
  let open Lwt.Syntax in
  let* accounts = Init.init endpoint index in
  match accounts with
  | Error err ->
      let () =
        Format.eprintf
          "@[Error during initialisation:@ %a@]"
          Tezos_base.TzPervasives.pp_print_trace
          err
      in
      exit 1
  | Ok accounts -> loop ~endpoint ~accounts

let () =
  let () =
    if Array.length Sys.argv <> 3 then
      let () = Format.eprintf "Usage: %s <endpoint> <index>@." Sys.argv.(0) in
      exit 1
  in
  let endpoint = Uri.of_string Sys.argv.(1) in
  let index = int_of_string Sys.argv.(2) in
  let () =
    if index < 0 || index >= Constants.number_of_indices then
      let () =
        Format.eprintf
          "Index should be between 0 (inclusive) and %d (exclusive)"
          Constants.number_of_indices
      in
      exit 1
  in
  Lwt_main.run @@ main endpoint index
