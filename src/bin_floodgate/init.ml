(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Lwt.Syntax

let init endpoint index =
  let half_balances = ref Constants.bootstrap_balance in

  let accounts = Array.to_list Bootstrap_accounts.bootstrap_accounts in
  let initial_accounts =
    accounts
    |> List.filteri (fun i _ -> i mod Constants.number_of_indices = index)
    |> List.map (fun account ->
           let sk = account.Bootstrap_accounts.private_key in
           Account.from_string sk)
  in

  let accounts = ref initial_accounts in
  let sends = ref [] in
  let more_accounts =
    Bootstrap_accounts.more_accounts |> Array.to_seqi
    |> Seq.filter_map (fun (i, a) ->
           if i mod Constants.number_of_indices = index then Some a else None)
    |> Array.of_seq
  in
  (*****)
  let cpt = ref 0 in

  let round = ref 0 in
  while !cpt < Array.length more_accounts do
    incr round ;
    Format.eprintf
      "### Airdrop round %d, cpt:%d, extra accounts num: %d@."
      !round
      !cpt
      (Array.length more_accounts) ;
    half_balances := Z.div !half_balances (Z.of_int 2) ;
    let to_send = ref [] in
    try
      let new_accounts =
        List.mapi
          (fun i from ->
            Format.eprintf "### cpt: %d, i: %d@." !cpt i ;
            let into = more_accounts.(!cpt + i) in
            let addr = String.sub into.Bootstrap_accounts.address 2 40 in
            let into_addr = Efunc.Eth.a addr in
            let sk = into.Bootstrap_accounts.private_key in
            let op = Craft.craft ~value:!half_balances ~from ~to_:into_addr in
            to_send := op :: !to_send ;
            Account.from_string sk)
          !accounts
      in
      accounts := List.rev_append new_accounts !accounts ;
      cpt := !cpt + List.length new_accounts ;
      sends := !to_send :: !sends
      (*if !cpt / List.length initial_accounts > 128 then raise Exit*)
    with
    | Exit -> cpt := Array.length more_accounts + 1
    | Invalid_argument s ->
        Format.eprintf "# Invalid argument: %s@." s ;
        cpt := Array.length more_accounts + 1
  done ;

  (*****)
  Format.eprintf "### Try to have %d initial accounts@." (List.length !accounts) ;

  let sends = List.rev !sends in
  let* res =
    Lwt_list.fold_left_s
      (fun res sends ->
        match res with
        | Error _ -> Lwt.return res
        | Ok () ->
            let () = Format.eprintf "### Make %d TXS@." (List.length sends) in
            Rpc.send_transaction_batch ~sends ~endpoint)
      (Ok ())
      sends
  in

  let desired_number_of_accounts = Constants.desired_number_of_accounts in
  (*****)
  Format.eprintf
    "### Desired number of accounts: %d@."
    desired_number_of_accounts ;

  (*****)
  let accounts =
    !accounts |> List.rev
    |> List.mapi (fun i e ->
           if i < desired_number_of_accounts then Some e else None)
    |> List.filter_map Fun.id
  in

  match res with
  | Ok () -> Lwt.return_ok accounts
  | Error _ as res -> Lwt.return res
