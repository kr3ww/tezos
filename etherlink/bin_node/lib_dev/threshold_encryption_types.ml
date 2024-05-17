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

type proposal = {
  transactions : Transaction.t list;
  delayed_transaction_hashes : Ethereum_types.hash list;
  previous_block_hash : Ethereum_types.block_hash;
  timestamp : Time.Protocol.t;
  (* TODO: Encoding is not consistent with the rust counterpart. *)
  current_blueprint_number : Ethereum_types.quantity;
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
         } ->
      ( transactions,
        delayed_transaction_hashes,
        previous_block_hash,
        timestamp,
        current_blueprint_number ))
    (fun ( transactions,
           delayed_transaction_hashes,
           previous_block_hash,
           timestamp,
           current_blueprint_number ) ->
      {
        transactions;
        delayed_transaction_hashes;
        previous_block_hash;
        timestamp;
        current_blueprint_number;
      })
    (obj5
       (req "transactions" @@ list Transaction.encoding)
       (req "delayed_transaction_hashes" @@ list Ethereum_types.hash_encoding)
       (req "previous_block_hash" Ethereum_types.block_hash_encoding)
       (req "timestamp" Time.Protocol.rfc_encoding)
       (req "current_blueprint_number" Ethereum_types.quantity_encoding))

(* https://gitlab.com/tezos/tezos/-/issues/7246
   Distinguish between proposal request and preblock timestamps. *)
type preblock = proposal

let preblock_encoding = proposal_encoding

type proposal_submission_outcome =
  | Tx_pool_is_locked
  | Proposal_handler_is_locked
  | Proposal_is_early
  | Proposal_submitted
  | Proposal_submission_failure of tztrace

let proposal_submission_outcome_encoding =
  Data_encoding.(
    union
      [
        case
          ~title:"Tx_pool_is_locked"
          (Tag 0)
          (constant "tx_pool_is_locked")
          (function Tx_pool_is_locked -> Some () | _ -> None)
          (fun () -> Tx_pool_is_locked);
        case
          ~title:"Proposal_handler_is_locked"
          (Tag 1)
          (constant "proposal_handler_is_locked")
          (function Proposal_handler_is_locked -> Some () | _ -> None)
          (fun () -> Proposal_handler_is_locked);
        case
          ~title:"Proposal_is_early"
          (Tag 2)
          (constant "proposal_is_early")
          (function Proposal_is_early -> Some () | _ -> None)
          (fun () -> Proposal_is_early);
        case
          ~title:"Proposal_submitted"
          (Tag 3)
          (constant "proposal_submitted")
          (function Proposal_submitted -> Some () | _ -> None)
          (fun () -> Proposal_submitted);
        case
          ~title:"Proposal_submission_failure"
          (Tag 4)
          (obj2
             (req "reveal_data_kind" (constant "proposal_submission_failure"))
             (req "err_trace" @@ Error_monad.trace_encoding))
          (function
            | Proposal_submission_failure err_trace -> Some ((), err_trace)
            | _ -> None)
          (fun ((), err_trace) -> Proposal_submission_failure err_trace);
      ])

type dsn_node_timeout = {timeout : float; endpoint : Uri.t}

let endpoint_encoding : Uri.t Data_encoding.t =
  let open Data_encoding in
  conv_with_guard
    (fun uri -> Uri.to_string uri)
    (fun str ->
      try Uri.of_string str |> Result.ok
      with exn ->
        Format.asprintf
          "endpoint decoding failed:@.%a@."
          Error_monad.pp_print_trace
          [Exn exn]
        |> Result.error)
    string

let dsn_node_timeout_encoding =
  let open Data_encoding in
  conv
    (fun {timeout; endpoint} -> (timeout, endpoint))
    (fun (timeout, endpoint) -> {timeout; endpoint})
    (obj2 (req "timeout" float) (req "endpoint" endpoint_encoding))
