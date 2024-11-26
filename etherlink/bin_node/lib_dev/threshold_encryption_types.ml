(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** Ocaml definitions and encoding of the datatypes used for threshold
   encryption. They mirror the Rust definition from
   `etherlink/bin_dsn_node/crates/core/src/types.rs`.
   Compatibility of the encodings between the Ocaml and Rust types
   is enforced only for (de)serialization in json format.
*)

module Transaction = struct
  type t = string

  let of_string tx = tx

  let to_string tx = tx

  let encoding = Data_encoding.(string' Hex)
end

type unsigned_proposal = {
  transactions : Transaction.t list;
  delayed_transaction_hashes : Ethereum_types.hash list;
  previous_block_hash : Ethereum_types.block_hash;
  timestamp : Time.Protocol.t;
  (* TODO: Encoding is not consistent with the rust counterpart. *)
  current_blueprint_number : Ethereum_types.quantity; (* TODO add signature *)
}

let unsigned_proposal_to_rlp
    {
      transactions;
      delayed_transaction_hashes;
      previous_block_hash;
      timestamp;
      current_blueprint_number;
    } =
  Rlp.(
    List
      [
        List (List.map (fun x -> Value (Bytes.of_string x)) transactions);
        List
          (List.map
             (fun x ->
               Value (Ethereum_types.hash_to_bytes x |> Bytes.of_string))
             delayed_transaction_hashes);
        Value
          (Bytes.of_string
          @@ Ethereum_types.block_hash_to_bytes previous_block_hash);
        (* TODO check can overflow? *)
        Value
          (Ethereum_types.encode_u64_le @@ Ethereum_types.quantity_of_z
         @@ Z.of_int64
          @@ Time.Protocol.to_seconds timestamp);
        Value (Ethereum_types.encode_u64_le current_blueprint_number);
      ])

type proposal = {
  transactions : Transaction.t list;
  delayed_transaction_hashes : Ethereum_types.hash list;
  previous_block_hash : Ethereum_types.block_hash;
  timestamp : Time.Protocol.t;
  (* TODO: Encoding is not consistent with the rust counterpart. *)
  current_blueprint_number : Ethereum_types.quantity; (* TODO add signature *)
  signature : string;
}

let proposal_encoding =
  let open Data_encoding in
  conv
    (fun {
           transactions;
           delayed_transaction_hashes;
           previous_block_hash;
           timestamp;
           current_blueprint_number;
           signature;
         } ->
      ( transactions,
        delayed_transaction_hashes,
        previous_block_hash,
        timestamp,
        current_blueprint_number,
        signature ))
    (fun ( transactions,
           delayed_transaction_hashes,
           previous_block_hash,
           timestamp,
           current_blueprint_number,
           signature ) ->
      {
        transactions;
        delayed_transaction_hashes;
        previous_block_hash;
        timestamp;
        current_blueprint_number;
        signature;
      })
    (obj6
       (req "transactions" @@ list Transaction.encoding)
       (req "delayed_transaction_hashes" @@ list Ethereum_types.hash_encoding)
       (req "previous_block_hash" Ethereum_types.block_hash_encoding)
       (req "timestamp" Time.Protocol.rfc_encoding)
       (req "current_blueprint_number" Ethereum_types.quantity_encoding)
       (req "signature" (string' Hex)))

type decryption_share = {authority : Ethereum_types.quantity; share : bytes}

let decryption_share_encoding =
  let open Data_encoding in
  conv
    (fun {authority; share} -> (authority, share))
    (fun (authority, share) -> {authority; share})
    (obj2
       (req "authority" Ethereum_types.quantity_encoding)
       (req "share" bytes))

(* TODO better types *)
type attested_blueprint = {
  blueprint_index : Ethereum_types.quantity;
  decryption_key_shares : decryption_share list;
  signature : bytes;
}

let attested_blueprint_encoding =
  let open Data_encoding in
  conv
    (fun {blueprint_index; decryption_key_shares; signature} ->
      (blueprint_index, decryption_key_shares, signature))
    (fun (blueprint_index, decryption_key_shares, signature) ->
      {blueprint_index; decryption_key_shares; signature})
    (obj3
       (req "blueprint_index" Ethereum_types.quantity_encoding)
       (req "decryption_key_shares" @@ list decryption_share_encoding)
       (req "signature" bytes))

(* https://gitlab.com/tezos/tezos/-/issues/7246
   Distinguish between proposal request and preblock timestamps. *)
type preblock = {
  transactions : Transaction.t list;
  delayed_transaction_hashes : Ethereum_types.hash list;
  previous_block_hash : Ethereum_types.block_hash;
  timestamp : Time.Protocol.t;
  (* TODO: Encoding is not consistent with the rust counterpart. *)
  current_blueprint_number : Ethereum_types.quantity;
  decrypted_transactions : Transaction.t option list;
  attested_blueprints : string list;
  signature : string;
}

let preblock_encoding =
  let open Data_encoding in
  conv
    (fun {
           transactions;
           delayed_transaction_hashes;
           previous_block_hash;
           timestamp;
           current_blueprint_number;
           decrypted_transactions;
           attested_blueprints;
           signature;
         } ->
      ( transactions,
        delayed_transaction_hashes,
        previous_block_hash,
        timestamp,
        current_blueprint_number,
        decrypted_transactions,
        attested_blueprints,
        signature ))
    (fun ( transactions,
           delayed_transaction_hashes,
           previous_block_hash,
           timestamp,
           current_blueprint_number,
           decrypted_transactions,
           attested_blueprints,
           signature ) ->
      {
        transactions;
        delayed_transaction_hashes;
        previous_block_hash;
        timestamp;
        current_blueprint_number;
        decrypted_transactions;
        attested_blueprints;
        signature;
      })
    (obj8
       (req "transactions" @@ list Transaction.encoding)
       (req "delayed_transaction_hashes" @@ list Ethereum_types.hash_encoding)
       (req "previous_block_hash" Ethereum_types.block_hash_encoding)
       (req "timestamp" Time.Protocol.rfc_encoding)
       (req "current_blueprint_number" Ethereum_types.quantity_encoding)
       (req "decrypted_transactions" @@ list @@ option Transaction.encoding)
       (req "attestations" @@ list (string' Hex))
       (req "signature" @@ string' Hex))

type proposal_submission_outcome =
  | Tx_pool_is_locked
  | Proposal_is_early
  | Proposal_submitted
