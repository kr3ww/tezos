(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Functori, <contact@functori.com>             *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

module Simple = struct
  include Internal_event.Simple

  let section = [Protocol.name; "smart_rollup_node"; "daemon_helpers"]

  let refutation_game_lost =
    declare_2
      ~section
      ~name:"refutation_game_lost"
      ~msg:"Operator {operator} lost the game ({result})"
      ~level:Notice
      ("operator", Tezos_crypto.Signature.Public_key_hash.encoding)
      ("result", Rollup_node_errors.lost_result_encoding)
end

let refutation_game_lost operator result =
  Simple.(emit refutation_game_lost (operator, result))
