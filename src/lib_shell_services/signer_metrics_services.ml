(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let path : unit Tezos_rpc.Path.context =
  Tezos_rpc.Path.(open_root / "signer_metrics")

module Signature = struct
  let path = Tezos_rpc.Path.(path / "signature")

  let update_duration =
    Tezos_rpc.Service.post_service
      ~description:"Update signature buckets with a new signature duration"
      ~query:Tezos_rpc.Query.empty
      ~input:Data_encoding.float
      ~output:Data_encoding.empty
      Tezos_rpc.Path.(path / "update_duration")
end

let update_duration ctxt =
  Tezos_rpc.Context.make_call Signature.update_duration ctxt ()
