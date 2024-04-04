(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type call_tracer = {
  type_ : string;
  from : string;
  to_ : string option;
  value : Z.t;
  gas : Z.t;
  gasUsed : Z.t;
  input : string;
  output : string;
  error : string option;
  revert_reason : string option;
  calls : call_tracer list;
}

let rec call_tracer_of_json json =
  let open JSON in
  {
    type_ = json |-> "type" |> as_string;
    from = json |-> "from" |> as_string;
    to_ = json |-> "to" |> as_string_opt;
    value = json |-> "value" |> as_string |> Z.of_string;
    gas = json |-> "gas" |> as_string |> Z.of_string;
    gasUsed = json |-> "gasUsed" |> as_string |> Z.of_string;
    input = json |-> "input" |> as_string;
    output = json |-> "output" |> as_string;
    error = json |-> "error" |> as_string_opt;
    revert_reason = json |-> "revertReason" |> as_string_opt;
    calls = json |-> "calls" |> as_list |> List.map call_tracer_of_json;
  }

type prestate_tracer_elem = {
  balance : Z.t;
  nonce : Z.t;
  code : string;
  storage : (string * string) list;
}

let prestate_tracer_elem_of_json json =
  let open JSON in
  {
    balance = json |-> "balance" |> as_string |> Z.of_string;
    nonce = json |-> "nonce" |> as_string |> Z.of_string;
    code = json |-> "code" |> as_string;
    storage =
      json |-> "storage" |> as_object
      |> List.map (fun (a, b) -> (a, as_string b));
  }

type prestate_tracer = (string * prestate_tracer_elem) list

let prestate_tracer_of_json obj =
  List.map (fun (slot, value) -> (slot, prestate_tracer_elem_of_json value)) obj

type debug_trace_return = Prestate of prestate_tracer | CallT of call_tracer

let debug_trace_return_of_json json =
  let open JSON in
  let obj = as_object json in
  try Prestate (prestate_tracer_of_json obj)
  with _ -> CallT (call_tracer_of_json json)
