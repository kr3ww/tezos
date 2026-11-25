(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(* Instantiation of the generic {!Octez_injector} library for the DAL node.

   The DAL node uses it to publish slot commitments robustly: operations are
   re-injected until they are included (so a broadcast lost to a network hiccup
   is retried instead of leaving the account's counter wedged for a mempool
   TTL), and consecutive publications are batched with consecutive counters so
   that one un-included operation does not block the following ones.

   The protocol-specific part (forging, simulating and signing the
   [Dal_publish_commitment] manager operation) is provided by protocol clients
   registered through {!Injector.register_proto_client}; see the
   [dal_injector_plugin.ml] modules in [proto_*/lib_dal]. *)

open Injector_sigs

(* State accessible to the protocol clients registered in the injector. *)
type state = {
  cctxt : Client_context.full;
  fee_parameter : Injector_common.fee_parameter;
  minimal_block_delay : int64;
  delay_increment_per_round : int64;
}

let registry = Prometheus.CollectorRegistry.create ()

module Tag = struct
  type t = Publish_dal

  let compare = Stdlib.compare

  let equal = Stdlib.( = )

  let hash = Hashtbl.hash

  let pp ppf Publish_dal = Format.pp_print_string ppf "publish_dal"

  (* Encoded as a single byte (rather than a zero-sized constant) so that it can
     safely appear inside the injector's list encodings. *)
  let encoding =
    Data_encoding.conv
      (fun Publish_dal -> 0)
      (fun (_ : int) -> Publish_dal)
      Data_encoding.uint8
end

module Operation = struct
  type t = {
    slot_index : int;
    commitment : Tezos_crypto_dal.Cryptobox.commitment;
    commitment_proof : Tezos_crypto_dal.Cryptobox.commitment_proof;
  }

  let encoding =
    let open Data_encoding in
    conv
      (fun {slot_index; commitment; commitment_proof} ->
        (slot_index, commitment, commitment_proof))
      (fun (slot_index, commitment, commitment_proof) ->
        {slot_index; commitment; commitment_proof})
      (obj3
         (req "slot_index" int31)
         (req "commitment" Tezos_crypto_dal.Cryptobox.Commitment.encoding)
         (req
            "commitment_proof"
            Tezos_crypto_dal.Cryptobox.Commitment_proof.encoding))

  let pp ppf {slot_index; _} =
    Format.fprintf ppf "publish DAL commitment for slot index %d" slot_index

  (* Distinct publications (e.g. for different levels) must all be kept in the
     queue, so operations are never deduplicated. *)
  let unique _ = false

  let compare op1 op2 =
    let c = Int.compare op1.slot_index op2.slot_index in
    if c <> 0 then c
    else
      Tezos_crypto_dal.Cryptobox.Commitment.compare
        op1.commitment
        op2.commitment
end

module Parameters :
  PARAMETERS
    with type state = state
     and type Tag.t = Tag.t
     and type Operation.t = Operation.t = struct
  type nonrec state = state

  let events_section = ["dal"; "injector"]

  module Tag = Tag
  module Operation = Operation

  let table_estimated_size : Tag.t -> int = function Publish_dal -> 1

  let operation_tag : Operation.t -> Tag.t = fun _ -> Publish_dal

  let fee_parameter state (_ : Operation.t) = state.fee_parameter

  let safety_guard (_ : Operation.t) = None

  let max_batch_length _state = None

  (* Publications are ephemeral: on restart we do not want to re-publish slots
     from a previous run, so nothing is persisted to disk. *)
  let persist_operation (_ : Operation.t) = false

  let retry_unsuccessful_operation _state (_ : Operation.t) ?reason:_ status =
    let open Lwt_syntax in
    match status with
    | Other_branch | Backtracked | Skipped | Never_included ->
        (* Re-queue for re-injection. In particular, an operation that was
           accepted locally but never included (its broadcast may have been
           lost) is re-broadcast rather than left stuck in the mempool until its
           TTL. *)
        return Retry
    | Failed error -> (
        match classify_trace error with
        | Permanent | Outdated -> return Forget
        | Branch | Temporary -> return Retry)

  let metrics_registry = registry
end

include Injector_functor.Make (Parameters)

(* Default fee parameter for publications. The minimal values match the default
   mempool thresholds so that publications are propagated; fees and gas are then
   estimated by simulation (see the protocol client's [simulate_operations]). *)
let default_fee_parameter : Injector_common.fee_parameter =
  {
    minimal_fees = {mutez = 100L};
    minimal_nanotez_per_byte = Q.of_int 1000;
    minimal_nanotez_per_gas_unit = Q.of_int 100;
    force_low_fee = false;
    fee_cap = {mutez = 1_000_000L};
    burn_cap = {mutez = 0L};
  }

let start ~data_dir ~endpoint ~secret_key ~minimal_block_delay
    ~delay_increment_per_round =
  let open Lwt_result_syntax in
  (* The injector signs publications through [Client_keys]; register the
     unencrypted signer backend so that the [unencrypted:] key scheme (used for
     the configured secret key) can be resolved. *)
  Client_keys.register_signer (module Tezos_signer_backends.Unencrypted) ;
  (* Own wallet/persistence directory for the injector, so that it does not
     interfere with the rest of the DAL node's data. *)
  let base_dir = Filename.concat data_dir "injector" in
  let*! () = Tezos_stdlib_unix.Lwt_utils_unix.create_dir base_dir in
  let rpc_config =
    Tezos_rpc_http_client_unix.RPC_client_unix.{default_config with endpoint}
  in
  let cctxt =
    new Client_context_unix.unix_full
      ~base_dir
      ~chain:`Main
      ~block:(`Head 0)
      ~confirmations:None
      ~password_filename:None
      ~rpc_config
      ~verbose_rpc_error_diagnostics:false
  in
  (* The injector monitors L1 heads on its own connection, independent of the
     DAL node's crawler. *)
  let*! l1_ctxt =
    Octez_crawler.Layer_1.start
      ~name:"dal_injector"
      ~chain:`Main
      ~reconnection_delay:2.0
      (cctxt :> Tezos_rpc.Context.generic)
  in
  let pk = Signature.Secret_key.to_public_key secret_key in
  let pkh = Signature.Public_key.hash pk in
  let*? sk_uri = Tezos_signer_backends.Unencrypted.make_sk secret_key in
  let*? pk_uri = Tezos_signer_backends.Unencrypted.make_pk pk in
  let* () =
    Client_keys.register_key
      cctxt
      ~force:true
      (pkh, pk_uri, sk_uri)
      ~public_key:pk
      "dal_publisher"
  in
  let state =
    {
      cctxt :> Client_context.full;
      fee_parameter = default_fee_parameter;
      minimal_block_delay;
      delay_increment_per_round;
    }
  in
  init
    (cctxt :> Client_context.full)
    l1_ctxt
    state
    ~data_dir:base_dir
    ~injection_ttl:5
    ~signers:[([pkh], `Each_block, [Tag.Publish_dal])]
