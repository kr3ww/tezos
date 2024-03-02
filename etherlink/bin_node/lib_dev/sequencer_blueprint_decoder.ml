(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(*
    Blueprint creation (timestamp, txs, dtxs, parent)
    - List of delayed hashes
    - List of delayed transactions
    -

    - [parent; delayed hashes; messages; timestamp ]
    - messages: list of encoded raw transactions
*)

let decode_transaction rlp =
  let open Result_syntax in
  let open Rlp in
  match rlp with
  | List [Value hash; List [Value tag; Value raw]] ->
      if String.of_bytes tag = "\001" then
        return (Bytes.to_string hash, Bytes.to_string raw)
      else Stdlib.failwith "Bad tag"
  | List [Value hash; List [Value tag; rlp]] ->
      if String.of_bytes tag = "\002" then
        return (Bytes.to_string hash, encode rlp |> String.of_bytes)
      else Stdlib.failwith "Bad delayed tag"
  | _ -> Stdlib.failwith "Bad encoding"

let decode_delayed_hash rlp =
  let open Result_syntax in
  let open Rlp in
  match rlp with
  | List _ -> Stdlib.failwith "Bad encoding for delayed hash"
  | Value hash -> return @@ Bytes.to_string hash

let decode_publishable_blueprint bl =
  let open Result_syntax in
  let open Rlp in
  let* rlp = decode bl in
  match rlp with
  | List [Value parent; List delayed_hashes; List messages; Value timestamp] ->
      let parent = Bytes.to_string parent in
      let* delayed_hashes = List.map_e decode_delayed_hash delayed_hashes in
      let* messages = List.map_e decode_transaction messages in
      let timestamp = Ethereum_types.timestamp_of_bytes timestamp in
      return (parent, delayed_hashes, messages, timestamp)
  | _ -> Stdlib.failwith "Bad encoding for publishable blueprints"

let remove_prefix c =
  let open Result_syntax in
  let prefix_size = 1 + Transaction_format.smart_rollup_address_size + 1 in

  (* Format.printf "Prefix size: %d, bytes: %d \n%!" prefix_size @@ Bytes.length c ; *)
  if Bytes.length c < prefix_size then Stdlib.failwith "Bad chunk size"
  else return @@ Bytes.sub c prefix_size (Bytes.length c - prefix_size)

let decode_blueprint_from_chunks chunks =
  let open Result_syntax in
  let open Rlp in
  let decode_chunk c =
    (* Format.printf "Chunk: %S\n%!" @@ Bytes.to_string c ; *)
    let* c = remove_prefix c in
    (* Format.printf "Size of chunk without prefix: %d\n%!" @@ Bytes.length c ; *)
    let* chunk = decode c in
    (* Format.printf "RLP: %a\n%!" pp chunk ; *)
    match chunk with
    | List
        [
          Value chunk;
          Value u256_le_number;
          Value u16_le_nb_chunks;
          Value u16_le_chunk_index;
          Value signature_bytes;
        ] ->
        let number =
          u256_le_number |> Bytes.to_string |> Z.of_bits
          |> Ethereum_types.quantity_of_z
        in
        let nb_chunk =
          u16_le_nb_chunks |> Bytes.to_string |> Z.of_bits
          |> Ethereum_types.quantity_of_z
        in
        let chunk_index =
          u16_le_chunk_index |> Bytes.to_string |> Z.of_bits
          |> Ethereum_types.quantity_of_z
        in
        return (chunk, number, nb_chunk, chunk_index, signature_bytes)
    | _ -> Stdlib.failwith "Bad chunk encoding"
  in
  let* decoded_chunks = List.map_e decode_chunk chunks in
  let sorted_chunks =
    List.sort
      (fun (_, _, index, _, _) (_, _, index', _, _) -> compare index index')
      decoded_chunks
  in
  let blueprint_bytes =
    Bytes.concat Bytes.empty
    @@ List.map (fun (chunk, _, _, _, _) -> chunk) sorted_chunks
  in
  let* parent, delayed_hashes, messages, timestamp =
    decode_publishable_blueprint blueprint_bytes
  in
  return (parent, delayed_hashes, messages, timestamp)

let decode_blueprint_from_payload payload =
  let chunks =
    List.map (fun (`External chunk) -> Bytes.of_string chunk) payload
  in
  decode_blueprint_from_chunks chunks
