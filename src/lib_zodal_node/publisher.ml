(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* Fee (mutez), gas and storage limits for the operation. Unlike the KZG node —
   which runs the protocol's fee/gas estimator through its plugin — the decoupled
   ZODA node cannot simulate the operation, so it over-provisions with fixed
   limits sized for the worst case across every signer kind (tz1-tz6). A manager
   [dal_publish_commitment] consumes ~2837 gas with a 64-byte-signature key; the
   priciest post-quantum signature check (XMSS/tz6) adds ~1400 gas, and the
   largest signature (ML-DSA/tz5, 2420 bytes) makes the operation ~2.6 kB. The fee
   must clear the baker's size- and gas-based minimum ([minimal_fees] 100 µtz +
   1 µtz/byte + 0.1 µtz/gas) for such an operation — ~3.3 mutez — so [fee_in_mutez]
   carries a margin over that. Over-payment on the smaller signer kinds is
   deliberate and acceptable for a producer's own operation.

   Permissive default (see [dal-pq-notes/zoda-agents.md] §2): a size/kind-aware
   estimate would remove the over-provisioning. *)
let fee_in_mutez = 5000

let gas_limit = 6000

let storage_limit = 100

(* The unsigned [{branch; contents:[dal_publish_commitment]}] JSON the L1
   [helpers/forge/operations] RPC ([L1_tracker.forge_operation]) consumes.
   Staying decoupled from [proto_alpha] (as {!L1_tracker}'s reads and
   {!Accuser}'s denunciations do), the node describes the operation as JSON and
   lets L1 do the binary encoding rather than replicating it field for field.
   The content mirrors, in JSON:
   - the manager fields [Operation_repr.Encoding.manager_encoding] — [source],
     [fee], [counter], [gas_limit] and [storage_limit], all JSON strings;
   - the DAL case [dal_publish_commitment], whose payload
     ([Dal_operations_repr.Publish_commitment.encoding]) is nested under
     [slot_header] as [slot_index] (a number) and [publication_commitment].
   [publication_commitment] is serialised with
   [Cryptobox.publication_commitment_encoding] — the very encoding the protocol's
   [Zodal_slot_repr.Publication_commitment] bottoms out in — the symmetric writer
   of [L1_tracker.publication_commitment_of_json]. The publish e2e tezt guards
   this JSON against drift. *)
let build_publish_json ~branch ~source ~counter ~slot_index
    ~publication_commitment =
  let commitment_json =
    Data_encoding.Json.construct
      Cryptobox.publication_commitment_encoding
      publication_commitment
  in
  let content =
    `O
      [
        ("kind", `String "dal_publish_commitment");
        ("source", `String (Signature.Public_key_hash.to_b58check source));
        ("fee", `String (string_of_int fee_in_mutez));
        ("counter", `String (Z.to_string counter));
        ("gas_limit", `String (string_of_int gas_limit));
        ("storage_limit", `String (string_of_int storage_limit));
        ( "slot_header",
          `O
            [
              ("slot_index", `Float (float_of_int slot_index));
              ("publication_commitment", commitment_json);
            ] );
      ]
  in
  `O [("branch", `String branch); ("contents", `A [content])]

(* [sign ~secret_key unsigned] attaches [secret_key]'s signature to the forged
   [unsigned] operation bytes. proto_alpha stores signatures larger than 64 bytes
   (BLS/tz4, ML-DSA/tz5, XMSS/tz6) in a split layout: a [signature_prefix] element
   — union tag [0xff] appended to the contents list — carries all but the last 64
   bytes, which stay at the end as the suffix (see [Operation_repr]'s
   [protocol_data_binary_encoding]). The forged [unsigned] bytes are exactly
   [branch ++ contents], and an actual content encodes identically in the signed
   contents list, so the signed operation is [unsigned ++ prefix-element ++
   suffix]. For the 64-byte schemes (tz1-tz3) [split_signature] yields an empty
   prefix and this reduces to [unsigned ++ signature], as a plain append would.
   [Signature.split_signature] / [Signature.prefix_encoding] are crypto-agnostic,
   so no key kind is special-cased here. *)
let signature_prefix_tag = '\xff'

let sign ~secret_key unsigned =
  let signature =
    Signature.sign ~watermark:Signature.Generic_operation secret_key unsigned
  in
  let {Signature.prefix; suffix} = Signature.split_signature signature in
  match prefix with
  | None -> Bytes.cat unsigned suffix
  | Some prefix ->
      let prefix_bytes =
        Data_encoding.Binary.to_bytes_exn Signature.prefix_encoding prefix
      in
      Bytes.concat
        Bytes.empty
        [unsigned; Bytes.make 1 signature_prefix_tag; prefix_bytes; suffix]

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
  let op_json =
    build_publish_json
      ~branch:(Block_hash.to_b58check branch)
      ~source
      ~counter
      ~slot_index
      ~publication_commitment
  in
  let* unsigned = L1_tracker.forge_operation cctxt op_json in
  let signed = sign ~secret_key unsigned in
  Shell_services.Injection.operation cctxt ~chain:`Main signed
