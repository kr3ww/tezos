(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let rec any_value_from_json (j : Ezjsonm.value) :
    Opentelemetry.Proto.Common.any_value option =
  match j with
  | `Null -> None
  | `Bool b -> Some (Bool_value b)
  | `Float f ->
      let i = Int64.of_float f in
      Some (if Int64.to_float i = f then Int_value i else Double_value f)
  | `String s -> Some (String_value s)
  | `O kv ->
      Some
        (Kvlist_value
           {
             values =
               List.map
                 (fun (key, j) ->
                   Opentelemetry.Proto.Common.
                     {key; value = any_value_from_json j})
                 kv;
           })
  | `A l -> Some (Array_value {values = List.filter_map any_value_from_json l})

let encode_any_value encoding value =
  let (`O [(_, json)] | json) = Data_encoding.Json.construct encoding value in
  any_value_from_json json

let ellipse str = function
  | None -> str
  | Some max when String.length str < max -> str
  | Some max -> Format.sprintf "%s[...]" (String.sub str 0 max)

let values_from_json ?string_max_length =
  let rec aux ~path = function
    | `Null -> []
    | `Bool b -> [(String.concat "." path, `Bool b)]
    | `Float f -> [(String.concat "." path, `Float f)]
    | `String s ->
        [(String.concat "." path, `String (ellipse s string_max_length))]
    | `O kv -> List.concat_map (fun (k, v) -> aux ~path:(path @ [k]) v) kv
    | `A l ->
        List.mapi (fun i v -> aux ~path:(path @ [Int.to_string i]) v) l
        |> List.concat
  in
  aux

let encode_key_values ?string_max_length ~prefix encoding value =
  let (`O [(_, json)] | json) = Data_encoding.Json.construct encoding value in
  values_from_json ?string_max_length ~path:[prefix] json
