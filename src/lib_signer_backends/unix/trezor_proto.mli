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
