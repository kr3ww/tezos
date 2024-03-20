(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)
module Previous_helpers = Tezos_018_Proxford_test_helpers
module Previous_proto = Tezos_protocol_018_Proxford.Protocol

let test_migration_default () =
  let open Lwt_result_wrap_syntax in
  let open Previous_helpers in
  let open Previous_proto in
  let* blck, _delegates = Context.init_n 5 () in
  let*? level = Context.get_level (Context.B blck) in
  let level = Previous_proto.Alpha_context.Raw_level.to_int32 level in
  let context = blck.context in
  let chain_id = Chain_id.zero in
  let open Protocol in
  let open Tezos_alpha_test_helpers in
  let open Tezos_protocol_alpha.Protocol in
  let*@ {context; _} = Protocol.Main.init chain_id context blck.header.shell in
  (* TODO : just expose raw_context.get_constants and use it stupid ! *)
  let*@ raw_context =
    Raw_context.prepare
      ~level
      ~predecessor_timestamp:blck.header.shell.timestamp
      ~timestamp:blck.header.shell.timestamp
      ~adaptive_issuance_enable:true
      context
  in
  let constants : Alpha_context.Constants.Parametric.t =
    Obj.magic
      (Raw_context.constants raw_context
        : Tezos_raw_protocol_alpha.Constants_parametric_repr.t)
  in
  let ({
         hash;
         header = {shell; protocol_data : Previous_proto.block_header_data};
         operations;
         context;
         constants;
       }
        : Previous_helpers.Block.t) =
    blck
  in
  return
    ({
       hash;
       header = {shell; protocol_data};
       operations;
       context : Tezos_protocol_environment.Context.t;
       constants;
     }
      : Block.t)
