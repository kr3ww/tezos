(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

(** Minimal hand-coded Protocol Buffer encoder/decoder for the subset of
    Trezor messages needed to implement the Tezos signer backend.

    Only wire types 0 (varint) and 2 (length-delimited) are supported.
    Wire type 5 (32-bit fixed) fields are skipped during decoding. *)

type field_value = Varint of int | Bytes of bytes

(** [parse_fields data] decodes all fields from a protobuf-encoded message
    body, returning [(field_number, value)] pairs in wire order. *)
val parse_fields : bytes -> (int * field_value) list

(** [find_varint fields n] returns the first varint value for field [n]. *)
val find_varint : (int * field_value) list -> int -> int option

(** [find_string fields n] returns the first length-delimited field [n]
    decoded as a UTF-8 string. *)
val find_string : (int * field_value) list -> int -> string option

(** [find_bytes fields n] returns the raw bytes of the first
    length-delimited field [n]. *)
val find_bytes : (int * field_value) list -> int -> bytes option

(** Encode a [TezosGetPublicKey] message body.
    [address_n] is the full BIP-32 derivation path (including the Tezos
    root [44'/1729']).  [curve] is 0=Ed25519, 1=Secp256k1, 2=Secp256r1. *)
val encode_tezos_get_public_key :
  address_n:int32 list -> show_display:bool -> curve:int -> bytes

(** Encode a [PinMatrixAck] message body. *)
val encode_pin_matrix_ack : pin:string -> bytes

(** Encode a [PassphraseAck] message body. *)
val encode_passphrase_ack : passphrase:string -> bytes

(** [decode_varint data pos] decodes a protobuf/zarith varint from [data]
    starting at [pos], returning [(value, next_pos)]. *)
val decode_varint : bytes -> int -> int * int

(** [write_nested_field buf field_num data] writes a length-delimited
    (wire type 2) field embedding raw [data] bytes. *)
val write_nested_field : Buffer.t -> int -> bytes -> unit

(** Encode a [TezosContractID] nested message.
    [tag]: 0 = Implicit, 1 = Originated.
    [hash]: 21 bytes for Implicit (curve_byte ++ 20-byte pkh);
            20 bytes for Originated. *)
val encode_contract_id : tag:int -> hash:bytes -> bytes

(** Encode a [TezosRevealOp] nested message body.
    [source]: 21-byte implicit key hash (curve_byte ++ 20-byte pkh), field 7. *)
val encode_reveal_op :
  source:bytes ->
  fee:int ->
  counter:int ->
  gas_limit:int ->
  storage_limit:int ->
  public_key:bytes ->
  bytes

(** Encode a [TezosTransactionOp] nested message body (plain tez transfer;
    transactions with contract parameters are not supported).
    [source]: 21-byte implicit key hash, field 9.
    [destination]: TezosContractID at field 7. *)
val encode_transaction_op :
  source:bytes ->
  fee:int ->
  counter:int ->
  gas_limit:int ->
  storage_limit:int ->
  amount:int ->
  dest_tag:int ->
  dest_hash:bytes ->
  bytes

(** Encode a [TezosDelegationOp] nested message body.
    [source]: 21-byte implicit key hash, field 7.
    [delegate]: [None] removes the delegation; [Some bytes] sets it to the
    21-byte implicit key hash at field 6. *)
val encode_delegation_op :
  source:bytes ->
  fee:int ->
  counter:int ->
  gas_limit:int ->
  storage_limit:int ->
  delegate:bytes option ->
  bytes

(** Encode the [TezosSignTx] message body (Trezor message type 152).
    At most one of [transaction_op] or [delegation_op] should be [Some]. *)
val encode_tezos_sign_tx :
  address_n:int32 list ->
  branch:bytes ->
  reveal_op:bytes option ->
  transaction_op:bytes option ->
  delegation_op:bytes option ->
  bytes
