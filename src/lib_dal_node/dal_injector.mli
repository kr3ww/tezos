(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Instantiation of the {!Octez_injector} library used by the DAL node to
    publish slot commitments robustly (re-injection until inclusion and
    batching of consecutive publications).

    Protocol-specific forging/simulation/signing is provided by protocol clients
    registered through {!register_proto_client} (see the [dal_injector_plugin.ml]
    modules in [proto_*/lib_dal]). *)

(** State made available to the registered protocol clients. *)
type state = {
  cctxt : Client_context.full;
  fee_parameter : Injector_common.fee_parameter;
  minimal_block_delay : int64;
  delay_increment_per_round : int64;
}

(** The single tag handled by this injector. *)
module Tag : sig
  type t = Publish_dal
end

(** The single operation kind handled by this injector: publishing a DAL slot
    commitment. *)
module Operation : sig
  type t = {
    slot_index : int;
    commitment : Tezos_crypto_dal.Cryptobox.commitment;
    commitment_proof : Tezos_crypto_dal.Cryptobox.commitment_proof;
  }
end

include
  Injector_sigs.S
    with type state := state
     and type tag := Tag.t
     and type operation := Operation.t

(** [start ~data_dir ~endpoint ~secret_key ~minimal_block_delay
    ~delay_increment_per_round] initializes and starts the injector worker that
    signs publications with [secret_key], injecting through the L1 node at
    [endpoint] and tracking their inclusion (on a dedicated L1 connection). It
    builds a dedicated wallet under [data_dir] holding [secret_key]. Must be
    called once, at node start-up. *)
val start :
  data_dir:string ->
  endpoint:Uri.t ->
  secret_key:Signature.secret_key ->
  minimal_block_delay:int64 ->
  delay_increment_per_round:int64 ->
  unit tzresult Lwt.t
