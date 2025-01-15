(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

type t =
  (* A mandatory rule which states that the baking argument [arg] must appear,
      and if it doesn't, it will default to [default_value]. *)
  | Mandatory of {arg : string; default_value : string}
  (* A mandatory rule which states that one of the baking arguments from [args]
      must appear, and if none does, the default is [default_arg]. *)
  | One_of of {args : string list; default_arg : string}

(* This list needs to be updated every time a new protocol is adopted
   and every time a new baking argument rule is created in alpha/beta. *)
module Rules = struct
  let mandatory_liquidity_rule =
    Mandatory {arg = "--liquidity-baking-toggle-vote"; default_value = "pass"}

  let optional_dal_node_rule =
    One_of
      {args = ["--dal-node"; "--without-dal"]; default_arg = "--without-dal"}
end

let warning_msg = function
  | Mandatory {arg; _} -> Printf.sprintf "Missing mandatory argument: %s" arg
  | One_of {args; _} ->
      Printf.sprintf "One of [%s] must be provided" (String.concat "; " args)

let solution_msg = function
  | Mandatory {arg; default_value} ->
      Printf.sprintf
        "Adding mandatory argument `%s %s` to baking command"
        arg
        default_value
  | One_of {args; default_arg} ->
      Printf.sprintf
        "Adding default argument `%s` to baking command. The other options are \
         `%s`."
        default_arg
        (String.concat "; " args)

(** [is_broken_rule ~baker_args rule] checks if [rule] is violated within the
    list of baking command arguments [~baker_args]. *)
let is_broken_rule ~baker_args rule =
  match rule with
  | Mandatory {arg; _} -> not (List.mem ~equal:String.equal arg baker_args)
  | One_of {args; _} ->
      not
        (List.exists
           (fun arg -> List.mem ~equal:String.equal arg baker_args)
           args)

let get_broken_rules ~baker_args rules =
  List.filter (is_broken_rule ~baker_args) rules

let solve_broken_rule ~baker_args rule =
  match rule with
  | Mandatory {arg; default_value} -> baker_args @ [arg; default_value]
  | One_of {default_arg; _} -> baker_args @ [default_arg]
