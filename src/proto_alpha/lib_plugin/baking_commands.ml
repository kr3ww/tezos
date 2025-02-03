(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

let baker_commands () :
    Protocol_client_context_services.full Tezos_clic.command list =
  (* let open Tezos_clic in *)
  let _group =
    {
      Tezos_clic.name = "delegate.baker";
      title = "Commands related to the baker daemon.";
    }
  in
  [ (* TODO: add commands list *) ]
