(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type t = string

let size = 20

let of_binary_string s = if String.length s == 20 then Some s else None

let to_binary_string s = s

let of_hex_string s =
  let stripped =
    (* The hex string contains the 0x prefix. *)
    if String.length s == (size * 2) + 2 then Some (String.sub s 2 40)
      (* The hex is precisely 20 bytes. *)
    else if String.length s == size * 2 then Some s (* Invalid size *)
    else None
  in
  let stripped_lowered = Option.map String.lowercase_ascii stripped in
  Option.join
  @@ Option.map (fun hex -> `Hex hex |> Hex.to_string) stripped_lowered

let to_hex_string s = Hex.of_string s |> Hex.show

let rpc_encoding : t Data_encoding.t =
  let open Data_encoding in
  conv_with_guard
    to_hex_string
    (fun s ->
      match of_hex_string s with
      | Some t -> Ok t
      | None -> Error "H160 is not valid hexadecimal value")
    string
