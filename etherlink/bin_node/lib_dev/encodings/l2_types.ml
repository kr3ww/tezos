(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2023 Marigold <contact@marigold.dev>                        *)
(* Copyright (c) 2024-2025 Functori <contact@functori.com>                   *)
(*                                                                           *)
(*****************************************************************************)

type chain_id = Chain_id of Z.t [@@ocaml.unboxed]

module Chain_id = struct
  let of_string_exn s = Chain_id (Z.of_string s)

  let to_string (Chain_id s) = Z.to_string s

  let encoding =
    Data_encoding.conv
      (fun (Chain_id c) -> Helpers.z_to_hexa c)
      of_string_exn
      Data_encoding.string

  let decode_le bytes = Chain_id (Helpers.decode_z_le bytes)

  let decode_be bytes = Chain_id (Helpers.decode_z_be bytes)

  let compare (Chain_id c1) (Chain_id c2) = Z.compare c1 c2

  let pp fmt (Chain_id cid) =
    Format.fprintf fmt "Chain_id (%s)" (Z.to_string cid)
end

type evm_chain_family = Evm_chain_family

type michelson_chain_family = Michelson_chain_family

type _ chain_family =
  | EVM : evm_chain_family chain_family
  | Michelson : michelson_chain_family chain_family

type ex_chain_family = Ex_chain_family : _ chain_family -> ex_chain_family

module Chain_family = struct
  let to_string (type f) : f chain_family -> string = function
    | EVM -> "EVM"
    | Michelson -> "Michelson"

  let of_string_exn s =
    match String.lowercase_ascii s with
    | "evm" -> Ex_chain_family EVM
    | "michelson" -> Ex_chain_family Michelson
    | _ -> invalid_arg "Chain_family.of_string"

  let encoding =
    Data_encoding.string_enum
      [("EVM", Ex_chain_family EVM); ("Michelson", Ex_chain_family Michelson)]

  let pp fmt cf = Format.fprintf fmt "%s" (to_string cf)
end

type tezlink_protocol = S023 | T024

let tezlink_protocol_encoding =
  let open Data_encoding in
  def "tezlink_target_protocol"
  @@ union
       [
         case
           (Tag 23)
           ~title:"PtSeouLo"
           unit
           (function S023 -> Some () | _ -> None)
           (fun () -> S023);
         case
           (Tag 24)
           ~title:"PtTALLiN"
           unit
           (function T024 -> Some () | _ -> None)
           (fun () -> T024);
       ]

module Tezos_block = struct
  type version = V0 | V1

  let version_encoding =
    let open Data_encoding in
    def "tezlink_block_version"
    @@ union
         [
           case
             (Tag 0)
             ~title:"V0"
             unit
             (function V0 -> Some () | _ -> None)
             (fun () -> V0);
           case
             (Tag 1)
             ~title:"V1"
             unit
             (function V1 -> Some () | _ -> None)
             (fun () -> V1);
         ]

  type protocol_info = {
    protocol : tezlink_protocol;
    next_protocol : tezlink_protocol;
  }

  let default_protocol_info = {protocol = S023; next_protocol = S023}

  let protocol_info_encoding : protocol_info Data_encoding.t =
    let open Data_encoding in
    conv
      (fun ({protocol; next_protocol} : protocol_info) ->
        (protocol, next_protocol))
      (fun (protocol, next_protocol) -> {protocol; next_protocol})
      (obj2
         (dft
            "protocol"
            tezlink_protocol_encoding
            default_protocol_info.protocol)
         (dft
            "next_protocol"
            tezlink_protocol_encoding
            default_protocol_info.next_protocol))

  type legacy = {
    hash : Ethereum_types.block_hash;
    level : int32;
    timestamp : Time.Protocol.t;
    parent_hash : Ethereum_types.block_hash;
        (* Deserialization of operation and receipts is delayed to
           avoid introducing a dependency from this lib_encodings to
           the protocol. *)
    operations : bytes;
  }

  let block_hash_encoding =
    let open Ethereum_types in
    let open Data_encoding in
    conv
      (fun (Block_hash (Hex s)) -> Hex.to_bytes_exn (`Hex s))
      (fun b ->
        let (`Hex s) = Hex.of_bytes b in
        Block_hash (Hex s))
      (Fixed.bytes 32)

  let legacy_block_encoding : legacy Data_encoding.t =
    let open Data_encoding in
    let timestamp_encoding = Time.Protocol.encoding in
    def "legacy_tezlink_block"
    @@ conv
         (fun {hash; level; parent_hash; timestamp; operations} ->
           (hash, level, parent_hash, timestamp, operations))
         (fun (hash, level, parent_hash, timestamp, operations) ->
           {hash; level; parent_hash; timestamp; operations})
         (obj5
            (req "hash" block_hash_encoding)
            (req "level" int32)
            (req "parent_hash" block_hash_encoding)
            (req "timestamp" timestamp_encoding)
            (req "operations" bytes))

  type t = {
    version : version;
    protocol : tezlink_protocol;
    next_protocol : tezlink_protocol;
    hash : Ethereum_types.block_hash;
    level : int32;
    timestamp : Time.Protocol.t;
    parent_hash : Ethereum_types.block_hash;
        (* Deserialization of operation and receipts is delayed to
           avoid introducing a dependency from this lib_encodings to
           the protocol. *)
    operations : bytes;
  }

  let decode_block_hash = Ethereum_types.decode_block_hash

  let genesis_parent_hash =
    (* This Hex comes from this b58 hash 'BLockGenesisGenesisGenesisGenesisGenesis1db77eJNeJ9' *)
    (* That is the ghostnet genesis hash according to 'devtools/get_contracts/config.ml' *)
    Ethereum_types.Block_hash
      (Hex "8fcf233671b6a04fcf679d2a381c2544ea6c1ea29ba6157776ed8423e7c02934")

  let block_json_encoding : t Data_encoding.t =
    let open Data_encoding in
    def "tezlink_block_json"
    @@ conv
         (fun {
                version;
                protocol;
                next_protocol;
                hash;
                level;
                parent_hash;
                timestamp;
                operations;
              }
            ->
           ( {hash; level; parent_hash; timestamp; operations},
             (version, {protocol; next_protocol}) ))
         (fun ( {hash; level; parent_hash; timestamp; operations},
                (version, {protocol; next_protocol}) )
            ->
           {
             version;
             protocol;
             next_protocol;
             hash;
             level;
             parent_hash;
             timestamp;
             operations;
           })
    @@ merge_objs
         legacy_block_encoding
         (merge_objs version_encoding protocol_info_encoding)

  let serialize_block b =
    Data_encoding.Binary.to_string_exn block_json_encoding b

  let deserialize_block s =
    let open Result_syntax in
    let offset = 0 in
    let len = String.length s in
    let map_err e =
      Result.map_error
        (Format.asprintf "%a" Data_encoding.Binary.pp_read_error)
        e
    in
    let* offset, {hash; level; parent_hash; timestamp; operations} =
      Data_encoding.Binary.read legacy_block_encoding s offset len |> map_err
    in
    let* version, offset, {protocol; next_protocol} =
      if offset >= len then return (V0, len, default_protocol_info)
      else
        let* offset, version =
          Data_encoding.Binary.read version_encoding s offset (len - offset)
          |> map_err
        in
        match version with
        | V1 ->
            let* offset, protocol_info =
              Data_encoding.Binary.read
                protocol_info_encoding
                s
                offset
                (len - offset)
              |> map_err
            in
            return (version, offset, protocol_info)
        | V0 -> (* unreacable case *) return (V0, len, default_protocol_info)
    in
    if offset <> len then
      Format.ksprintf
        fail
        "%d unexpected extra bytes in serialized Tezlink block"
        (len - offset)
    else
      return
        {
          version;
          hash;
          level;
          parent_hash;
          timestamp;
          operations;
          protocol;
          next_protocol;
        }

  let block_binary_encoding =
    Data_encoding.conv_with_guard
      serialize_block
      deserialize_block
      (Data_encoding.Variable.string' Hex)

  let block_encoding =
    Data_encoding.(
      def "tezlink_block"
      @@ splitted ~json:block_json_encoding ~binary:block_binary_encoding)

  let () = Data_encoding.Registration.register block_encoding

  (* This function may be replaced in the future by an already existing function *)
  (* When Tezos block will be complete *)
  let block_from_binary bytes =
    Data_encoding.Binary.of_bytes_exn block_encoding bytes

  let encode_block (block : t) : (string, string) result =
    Ok (Data_encoding.Binary.to_string_exn block_encoding block)

  let decode_block (b : string) : (t, string) result =
    let b = Bytes.of_string b in
    try Ok (block_from_binary b) with e -> Error (Printexc.to_string e)
end

type 'a block = Eth of 'a Ethereum_types.block | Tez of Tezos_block.t

let block_hash block =
  match block with Eth block -> block.hash | Tez block -> block.hash

let block_number block =
  match block with
  | Eth block -> block.number
  | Tez block -> Ethereum_types.Qty (Z.of_int32 block.level)

let block_number_of_transactions block =
  match block with
  | Eth block ->
      let number_of_transactions =
        match block.transactions with
        | TxHash l -> List.length l
        | TxFull l -> List.length l
      in
      number_of_transactions
  | Tez _ -> 0

let block_parent block =
  match block with Eth block -> block.parent | Tez block -> block.parent_hash

let decode_block_hash (type f) ~(chain_family : f chain_family) bytes =
  match chain_family with
  | EVM -> Ethereum_types.decode_block_hash bytes
  | Michelson -> Tezos_block.decode_block_hash bytes

let genesis_parent_hash (type f) ~(chain_family : f chain_family) =
  match chain_family with
  | EVM -> Ethereum_types.genesis_parent_hash
  | Michelson -> Tezos_block.genesis_parent_hash

let block_from_bytes (type f) ~(chain_family : f chain_family) bytes =
  match chain_family with
  | EVM ->
      let eth_block = Ethereum_types.block_from_rlp bytes in
      Eth eth_block
  | Michelson ->
      let tez_block = Tezos_block.block_from_binary bytes in
      Tez tez_block
