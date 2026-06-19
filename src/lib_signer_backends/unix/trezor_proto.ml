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
    Buffer.add_char buf (Char.chr (!n land 0x7f lor 0x80)) ;
    n := !n lsr 7
  done ;
  Buffer.add_char buf (Char.chr !n)

(* Encode a uint32 field value treating [v] as unsigned (for hardened BIP-32
   path components whose MSB is set). Safe on 64-bit OCaml. *)
let encode_uint32 buf (v : int32) =
  let n = ref (Int64.to_int (Int64.logand (Int64.of_int32 v) 0xFFFFFFFFL)) in
  while !n >= 0x80 do
    Buffer.add_char buf (Char.chr (!n land 0x7f lor 0x80)) ;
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

(* ---- Sign-tx message encoders ------------------------------------------- *)

(** Write a length-delimited (wire type 2) protobuf field containing [data]. *)
let write_nested_field buf field_num data =
  write_tag buf field_num 2 ;
  encode_varint buf (Bytes.length data) ;
  Buffer.add_bytes buf data

(** Encode a [TezosContractID] nested message.
    [tag]: 0 = Implicit, 1 = Originated.
    [hash]: 21 bytes for Implicit (curve_byte ++ 20-byte pkh);
            20 bytes for Originated. *)
let encode_contract_id ~tag ~hash =
  let buf = Buffer.create 26 in
  write_enum_field buf 1 tag ;
  write_tag buf 2 2 ;
  encode_varint buf (Bytes.length hash) ;
  Buffer.add_bytes buf hash ;
  Bytes.of_string (Buffer.contents buf)

(** Encode a [TezosRevealOp] nested message body.
    [source]: 21-byte implicit key hash (curve_byte ++ 20-byte pkh), field 7.
    [public_key]: tagged public key bytes (curve_byte ++ raw key), field 6. *)
let encode_reveal_op ~source ~fee ~counter ~gas_limit ~storage_limit ~public_key
    =
  let buf = Buffer.create 80 in
  write_enum_field buf 2 fee ;
  write_enum_field buf 3 counter ;
  write_enum_field buf 4 gas_limit ;
  write_enum_field buf 5 storage_limit ;
  write_nested_field buf 6 public_key ;
  write_nested_field buf 7 source ;
  Bytes.of_string (Buffer.contents buf)

(** Encode a [TezosTransactionOp] nested message body (plain transfer only).
    [source]: 21-byte implicit key hash, field 9.
    [destination]: TezosContractID nested message, field 7. *)
let encode_transaction_op ~source ~fee ~counter ~gas_limit ~storage_limit
    ~amount ~dest_tag ~dest_hash =
  let buf = Buffer.create 80 in
  write_enum_field buf 2 fee ;
  write_enum_field buf 3 counter ;
  write_enum_field buf 4 gas_limit ;
  write_enum_field buf 5 storage_limit ;
  write_enum_field buf 6 amount ;
  write_nested_field buf 7 (encode_contract_id ~tag:dest_tag ~hash:dest_hash) ;
  write_nested_field buf 9 source ;
  Bytes.of_string (Buffer.contents buf)

(** Encode a [TezosDelegationOp] nested message body.
    [source]: 21-byte implicit key hash, field 7.
    [delegate]: [None] removes the delegation; [Some bytes] sets it
    to the 21-byte implicit key hash at field 6. *)
let encode_delegation_op ~source ~fee ~counter ~gas_limit ~storage_limit
    ~delegate =
  let buf = Buffer.create 64 in
  write_enum_field buf 2 fee ;
  write_enum_field buf 3 counter ;
  write_enum_field buf 4 gas_limit ;
  write_enum_field buf 5 storage_limit ;
  (match delegate with
  | None -> ()
  | Some del_bytes -> write_nested_field buf 6 del_bytes) ;
  write_nested_field buf 7 source ;
  Bytes.of_string (Buffer.contents buf)

(** Encode the [TezosSignTx] message body (Trezor message type 152).
    At most one of [transaction_op] or [delegation_op] should be [Some]. *)
let encode_tezos_sign_tx ~address_n ~branch ~reveal_op ~transaction_op
    ~delegation_op =
  let buf = Buffer.create 128 in
  write_repeated_uint32_field buf 1 address_n ;
  write_tag buf 2 2 ;
  encode_varint buf (Bytes.length branch) ;
  Buffer.add_bytes buf branch ;
  (match reveal_op with None -> () | Some op -> write_nested_field buf 3 op) ;
  (match transaction_op with
  | None -> ()
  | Some op -> write_nested_field buf 4 op) ;
  (* field 5 = origination op — not implemented *)
  (match delegation_op with
  | None -> ()
  | Some op -> write_nested_field buf 6 op) ;
  Bytes.of_string (Buffer.contents buf)
