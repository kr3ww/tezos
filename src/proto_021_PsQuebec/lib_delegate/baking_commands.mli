(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2020 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

type baking_mode = Local of {local_data_dir_path : string} | Remote

val run_baker :
  pidfile:string option ->
  node_version_check_bypass:bool ->
  node_version_allowed:string option ->
  minimal_fees:Tezos_raw_protocol_021_PsQuebec.Alpha_context.Tez.t ->
  minimal_nanotez_per_gas_unit:Q.t ->
  minimal_nanotez_per_byte:Q.t ->
  force_apply_from_round:int option ->
  keep_alive:bool ->
  liquidity_baking_vote:
    Tezos_raw_protocol_021_PsQuebec.Per_block_votes_repr.per_block_vote option ->
  adaptive_issuance_vote:
    Tezos_raw_protocol_021_PsQuebec.Per_block_votes_repr.per_block_vote option ->
  per_block_vote_file:string option ->
  extra_operations:Baking_configuration.Operations_source.t option ->
  dal_node_endpoint:Uri.t option ->
  without_dal:bool ->
  state_recorder:Baking_configuration.state_recorder_config ->
  pre_emptive_forge_time:Q.t option ->
  remote_calls_timeout:Q.t option ->
  baking_mode:baking_mode ->
  sources:Environment.Signature.public_key_hash list ->
  Protocol_client_context.full ->
  unit Error_monad.tzresult Lwt.t

val delegate_commands :
  unit -> Protocol_client_context.full Tezos_clic.command list

val baker_commands :
  unit -> Protocol_client_context.full Tezos_clic.command list

val accuser_commands :
  unit -> Protocol_client_context.full Tezos_clic.command list
