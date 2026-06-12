(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

(* ---- Encoding ----------------------------------------------------------- *)

let encode_varint buf n =
  let n = ref n in
  while !n >= 0x80 do
    Buffer.add_char buf (Char.chr ((!n land 0x7f) lor 0x80)) ;
    n := !n lsr 7
  done ;
  Buffer.add_char buf (Char.chr !n)

(* Encode a uint32 field value treating [v] as unsigned (for hardened BIP-32
   path components whose MSB is set). Safe on 64-bit OCaml. *)
let encode_uint32 buf (v : int32) =
  let n = ref (Int64.to_int (Int64.logand (Int64.of_int32 v) 0xFFFFFFFFL)) in
  while !n >= 0x80 do
    Buffer.add_char buf (Char.chr ((!n land 0x7f) lor 0x80)) ;
    n := !n lsr 7
  done ;
  Buffer.add_char buf (Char.chr !n)

let write_tag buf field_num wire_type =
  encode_varint buf ((field_num lsl 3) lor wire_type)

let write_bool_field buf field_num b =
  write_tag buf field_num 0 ;
  encode_varint buf (if b then 1 else 0)

let write_enum_field buf field_num v =
  write_tag buf field_num 0 ;
  encode_varint buf v

let write_string_field buf field_num s =
  let data = Bytes.of_string s in
  write_tag buf field_num 2 ;
  encode_varint buf (Bytes.length data) ;
  Buffer.add_bytes buf data

(* Non-packed repeated uint32: one tag-value pair per element. *)
let write_repeated_uint32_field buf field_num values =
  List.iter
    (fun v ->
      write_tag buf field_num 0 ;
      encode_uint32 buf v)
    values

(* ---- Decoding ----------------------------------------------------------- *)

type field_value = Varint of int | Bytes of bytes

let decode_varint bytes pos =
  let n = ref 0 in
  let shift = ref 0 in
  let pos = ref pos in
  let continue_ = ref true in
  while !continue_ do
    let b = Char.code (Bytes.get bytes !pos) in
    incr pos ;
    n := !n lor ((b land 0x7f) lsl !shift) ;
    shift := !shift + 7 ;
    if b < 0x80 then continue_ := false
  done ;
  (!n, !pos)

let parse_fields bytes =
  let len = Bytes.length bytes in
  let pos = ref 0 in
  let fields = ref [] in
  while !pos < len do
    let tag, p = decode_varint bytes !pos in
    pos := p ;
    let field_num = tag lsr 3 in
    let wire_type = tag land 7 in
    let value =
      match wire_type with
      | 0 ->
          let v, p = decode_varint bytes !pos in
          pos := p ;
          Some (Varint v)
      | 2 ->
          let l, p = decode_varint bytes !pos in
          pos := p ;
          let data = Bytes.sub bytes !pos l in
          pos := !pos + l ;
          Some (Bytes data)
      | 5 ->
          (* 32-bit fixed: skip *)
          pos := !pos + 4 ;
          None
      | _ ->
          (* Unknown wire type: skip one byte conservatively *)
          incr pos ;
          None
    in
    match value with
    | None -> ()
    | Some v -> fields := (field_num, v) :: !fields
  done ;
  List.rev !fields

let find_varint fields field_num =
  List.find_map
    (fun (n, v) ->
      if n = field_num then match v with Varint i -> Some i | _ -> None
      else None)
    fields

let find_string fields field_num =
  List.find_map
    (fun (n, v) ->
      if n = field_num then
        match v with Bytes b -> Some (Bytes.to_string b) | _ -> None
      else None)
    fields

let find_bytes fields field_num =
  List.find_map
    (fun (n, v) ->
      if n = field_num then match v with Bytes b -> Some b | _ -> None
      else None)
    fields

(* ---- Message builders --------------------------------------------------- *)

let encode_tezos_get_public_key ~address_n ~show_display ~curve =
  let buf = Buffer.create 32 in
  write_repeated_uint32_field buf 1 address_n ;
  write_bool_field buf 2 show_display ;
  write_enum_field buf 3 curve ;
  Bytes.of_string (Buffer.contents buf)

let encode_pin_matrix_ack ~pin =
  let buf = Buffer.create 16 in
  write_string_field buf 1 pin ;
  Bytes.of_string (Buffer.contents buf)

let encode_passphrase_ack ~passphrase =
  let buf = Buffer.create 16 in
  write_string_field buf 1 passphrase ;
  Bytes.of_string (Buffer.contents buf)
