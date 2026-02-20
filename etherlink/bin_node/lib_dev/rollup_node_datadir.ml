(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Ethereum_types

let decode_u16_le bytes = Bytes.get_uint16_le bytes 0

let init ~rollup_node_data_dir =
  let open Octez_smart_rollup_node_store in
  Store.init Read_only ~data_dir:rollup_node_data_dir

let close store =
  let open Octez_smart_rollup_node_store in
  Store.close store

let open_irmin_context ~rollup_node_data_dir =
  let context_dir = Filename.concat rollup_node_data_dir "context" in
  Pvm.Context.load
    (module Pvm.Irmin_context)
    ~cache_size:100_000
    Read_only
    context_dir

let fetch_l2_block_info store level =
  let open Lwt_result_syntax in
  let open Octez_smart_rollup_node_store in
  let* l2_block = Store.L2_blocks.find_by_level store level in
  match l2_block with
  | None -> return_none
  | Some block ->
      let context_hash = block.header.context in
      let* messages_opt =
        Store.Messages.find store block.header.inbox_witness
      in
      let messages = Option.value ~default:[] messages_opt in
      return_some (context_hash, messages)

(** {2 Blueprint chunk parsing helpers}

    The following helpers are used to parse External blueprint chunk
    messages from raw inbox messages. They are used by the Sequencer mode
    support in {!Rollup_datadir_follower_mode}. *)

(** The binary encoding of [Sc_rollup_inbox_message_repr.t] uses a
    union tag: byte 0x00 = Internal, byte 0x01 = External. For External
    messages, the payload starts at byte 1. *)
let external_message_tag = '\001'

(** A blueprint chunk external message has the framing:
    - 1 byte: framing protocol tag (\000)
    - 20 bytes: smart rollup address
    - 1 byte: message kind tag (\003 = Blueprint_chunk)
    - remaining: RLP-encoded signed chunk data *)
let blueprint_chunk_tag = '\003'

let framing_offset =
  Message_format.framing_protocol_tag_size
  + Message_format.smart_rollup_address_size

(** [is_blueprint_chunk msg] checks whether [msg] (a raw serialized inbox
    message) is an External message containing a blueprint chunk. *)
let is_blueprint_chunk msg =
  let len = String.length msg in
  (* Need at least: 1 (external tag) + 1 (framing) + 20 (address) + 1 (kind) *)
  len > 1 + framing_offset
  && Char.equal (String.get msg 0) external_message_tag
  && Char.equal (String.get msg (1 + framing_offset)) blueprint_chunk_tag

(** [extract_external_content msg] strips the 1-byte inbox message tag,
    returning the raw external message content. *)
let extract_external_content msg = String.sub msg 1 (String.length msg - 1)

(** [parse_chunk_metadata external_content] extracts the blueprint number,
    nb_chunks and chunk_index from the RLP-encoded chunk data
    (after the message framing header).

    The signed chunk RLP is:
    [value, number(U256 LE), nb_chunks(U16 LE), chunk_index(U16 LE), signature]
*)
let parse_chunk_metadata external_content =
  let header_size = Message_format.header_size in
  let len = String.length external_content in
  if len <= header_size then None
  else
    let chunk_bytes =
      String.sub external_content header_size (len - header_size)
    in
    match Rlp.decode (Bytes.unsafe_of_string chunk_bytes) with
    | Ok
        Rlp.(
          List
            [
              Value _value;
              Value number_bytes;
              Value nb_chunks_bytes;
              Value chunk_index_bytes;
              Value _signature;
            ]) ->
        let (Qty number) = decode_number_le number_bytes in
        let nb_chunks = decode_u16_le nb_chunks_bytes in
        let chunk_index = decode_u16_le chunk_index_bytes in
        Some (number, nb_chunks, chunk_index)
    | _ -> None

(** [extract_timestamp_from_chunks externals] concatenates the unsigned
    chunk values from grouped blueprint chunks and decodes the kernel
    blueprint RLP to extract the timestamp.

    Kernel blueprint RLP (V1):
      [version, parent_hash, delayed_transactions, transactions, timestamp]
    Kernel blueprint RLP (Legacy):
      [parent_hash, delayed_transactions, transactions, timestamp]
*)
let extract_timestamp_from_chunks (externals : string list) =
  let header_size = Message_format.header_size in
  let values =
    List.filter_map
      (fun ext ->
        let len = String.length ext in
        if len <= header_size then None
        else
          let chunk_bytes = String.sub ext header_size (len - header_size) in
          match Rlp.decode (Bytes.unsafe_of_string chunk_bytes) with
          | Ok Rlp.(List (Value value :: _)) -> Some value
          | _ -> None)
      externals
  in
  let concatenated =
    List.fold_left (fun acc v -> Bytes.cat acc v) Bytes.empty values
  in
  match Rlp.decode concatenated with
  (* V1: [version, parent_hash, delayed_txs, txs, timestamp] *)
  | Ok
      Rlp.(
        List [_version; _parent_hash; _delayed_txs; _txs; Value timestamp_bytes])
    ->
      let (Qty z) = decode_number_le timestamp_bytes in
      Time.Protocol.of_seconds (Z.to_int64 z)
  (* Legacy: [parent_hash, delayed_txs, txs, timestamp] *)
  | Ok Rlp.(List [_parent_hash; _delayed_txs; _txs; Value timestamp_bytes]) ->
      let (Qty z) = decode_number_le timestamp_bytes in
      Time.Protocol.of_seconds (Z.to_int64 z)
  | _ -> Time.Protocol.epoch

let parse_and_group_blueprint_chunks messages =
  (* Filter for blueprint chunk external messages *)
  let blueprint_externals =
    List.filter_map
      (fun msg ->
        if is_blueprint_chunk msg then Some (extract_external_content msg)
        else None)
      messages
  in
  if blueprint_externals = [] then []
  else
    (* Group by blueprint number *)
    let grouped =
      List.filter_map
        (fun ext ->
          match parse_chunk_metadata ext with
          | Some (number, nb_chunks, chunk_index) ->
              Some (number, nb_chunks, chunk_index, ext)
          | None -> None)
        blueprint_externals
    in
    (* Group by blueprint number using a map *)
    let by_number =
      List.fold_left
        (fun acc (number, nb_chunks, chunk_index, ext) ->
          let existing =
            match List.assoc ~equal:Z.equal number acc with
            | Some l -> l
            | None -> []
          in
          let updated = (nb_chunks, chunk_index, ext) :: existing in
          (* Replace in assoc list *)
          let filtered =
            List.filter (fun (n, _) -> not (Z.equal n number)) acc
          in
          (number, updated) :: filtered)
        []
        grouped
    in
    (* Sort each group by chunk_index, build unsigned chunked blueprints,
       sorted by blueprint number *)
    let with_numbers =
      List.filter_map
        (fun (number, chunks) ->
          let sorted =
            List.sort
              (fun (_, idx1, _) (_, idx2, _) -> Compare.Int.compare idx1 idx2)
              chunks
          in
          match sorted with
          | [] -> None
          | (expected_nb_chunks, _, _) :: _ ->
              if List.length sorted <> expected_nb_chunks then None
              else
                let externals_sorted =
                  List.map (fun (_, _, ext) -> ext) sorted
                in
                let timestamp =
                  extract_timestamp_from_chunks externals_sorted
                in
                let payload : Blueprint_types.payload =
                  List.map (fun ext -> `External ext) externals_sorted
                in
                Some (number, (timestamp, payload)))
        by_number
    in
    let sorted =
      List.sort (fun (n1, _) (n2, _) -> Z.compare n1 n2) with_numbers
    in
    List.map snd sorted

let fetch_blueprints_at_level store level =
  let open Lwt_result_syntax in
  let* info = fetch_l2_block_info store level in
  match info with
  | None -> return_nil
  | Some (_context_hash, messages) ->
      return (parse_and_group_blueprint_chunks messages)
