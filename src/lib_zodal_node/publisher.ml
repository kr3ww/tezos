(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* The DAL manager-operation tag in proto_alpha's operation-contents union
   ([operation_repr.ml]: [dal_offset = 230], [dal_publish_commitment_tag =
   dal_offset + 0]). *)
let dal_publish_commitment_tag = 230

(* Fee (mutez), gas and storage limits for the operation, copied from the
   protocol's publish helper ([proto_*/lib_dal/dal_plugin_registration.ml]): a
   dry-run of "publish dal commitment" consumes at most ~2837 gas and ~700 mutez
   across tz1-tz4; these are the (margin-included) constants used there. *)
let fee_in_mutez = 750

let gas_limit = 3000

let storage_limit = 100

(* Binary-compatible replica of proto_alpha's unsigned-operation encoding for a
   single [Dal_publish_commitment] manager operation. The node does not link the
   protocol, so — exactly as {!L1_tracker} does for reads — we mirror, field for
   field:
   - [Operation_repr.unsigned_operation_encoding]: the shell header (branch)
     followed by the contents list (a single op, hence no list framing on the
     wire);
   - [Operation_repr.Encoding.manager_encoding]: source, fee, counter, gas_limit
     and storage_limit, all non-negative naturals ([Data_encoding.n]) on the
     wire;
   - [Operation_repr.Encoding.dal_publish_commitment_case]: union tag 230;
   - [Dal_operations_repr.Publish_commitment.encoding]: [slot_index] (uint8) and
     the [publication_commitment].
   The manager-operation object fields and the payload object fields are nested
   under two [merge_objs] in the protocol; on the wire [Data_encoding] objects
   are plain concatenations, so the flat [obj7] below is byte-identical.
   [publication_commitment] reuses [Cryptobox.publication_commitment_encoding] —
   the very encoding the protocol's [Zodal_slot_repr.Publication_commitment]
   bottoms out in (it is what [octez-client publish dal commitment] decodes), so
   the existing publish e2e tezt guards this whole replica against drift. *)
let contents_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag dal_publish_commitment_tag)
        ~title:"Dal_publish_commitment"
        (obj7
           (req "source" Account_hash.encoding)
           (req "fee" n)
           (req "counter" n)
           (req "gas_limit" n)
           (req "storage_limit" n)
           (req "slot_index" uint8)
           (req
              "publication_commitment"
              Cryptobox.publication_commitment_encoding))
        (fun x -> Some x)
        (fun x -> x);
    ]

let unsigned_encoding =
  let open Data_encoding in
  merge_objs
    Tezos_base.Operation.shell_header_encoding
    (obj1 (req "contents" contents_encoding))

let forge ~branch ~source ~counter ~slot_index ~publication_commitment =
  Data_encoding.Binary.to_bytes_exn
    unsigned_encoding
    ( {Tezos_base.Operation.branch},
      ( source,
        Z.of_int fee_in_mutez,
        counter,
        Z.of_int gas_limit,
        Z.of_int storage_limit,
        slot_index,
        publication_commitment ) )

(* Replica of the protocol's contract-counter RPC
   [GET /chains/main/blocks/<block>/context/contracts/<id>/counter]
   ([proto_*/lib_plugin/contract_services.ml]); the output is
   [Manager_counter_repr.encoding_for_RPCs = Data_encoding.n]. *)
let counter_service =
  Tezos_rpc.Service.get_service
    ~description:"The counter of a contract."
    ~query:Tezos_rpc.Query.empty
    ~output:Data_encoding.n
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "contracts" /: Tezos_rpc.Arg.string / "counter")

let get_counter (cctxt : Tezos_rpc.Context.generic) ~source =
  let contract = Signature.Public_key_hash.to_b58check source in
  cctxt#call_service counter_service (((), "head"), contract) () ()

let inject_publish_commitment cctxt ~secret_key ~slot_index
    ~publication_commitment =
  let open Lwt_result_syntax in
  let source =
    Signature.Public_key.hash (Signature.Secret_key.to_public_key secret_key)
  in
  let* branch =
    Shell_services.Blocks.hash cctxt ~chain:`Main ~block:(`Head 0) ()
  in
  (* The injected operation must use the successor of the source's current
     counter. *)
  let* current_counter = get_counter cctxt ~source in
  let counter = Z.succ current_counter in
  let unsigned =
    forge
      ~branch
      ~source:(Account_hash.Forbidden.of_pkh source)
      ~counter
      ~slot_index
      ~publication_commitment
  in
  let signed =
    Signature.append ~watermark:Signature.Generic_operation secret_key unsigned
  in
  Shell_services.Injection.operation cctxt ~chain:`Main signed
