(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)
open Evm_node_lib_dev_tezlink.Tezlink_imports
open Evm_node_lib_dev_tezlink.Tezos_types

type transfer = {
  src : L2_types.michelson_chain_family Account.t;
  dst : Signature.V3.Public_key_hash.t;
  amount : Tez.t;
  fee : Tez.t;
  gas_limit : Alpha_context.Gas.Arith.integral;
  storage_limit : Z.t;
  fresh_dst : bool;
}

(** Craft a transaction from [from] to [to_] with amount [value]. The
    returned value is a signed transaction ready to be injected with
    [Rpc.send_transaction_batch]. *)
val eth_transfer :
  ?nonce:Z.t ->
  ?to_:Efunc_core.Eth.address ->
  ?data:Efunc_core.Private.b ->
  value:Z.t ->
  gas_limit:Z.t ->
  infos:Network_info.t ->
  from:L2_types.evm_chain_family Account.t ->
  unit ->
  Ethereum_types.hex tzresult Lwt.t

(** Same as {!eth_transfer}, but raises [Failure] instead of returning an
    [Error] when the transaction cannot be crafted. *)
val eth_transfer_exn :
  ?nonce:Z.t ->
  ?to_:Efunc_core.Eth.address ->
  ?data:Efunc_core.Private.b ->
  value:Z.t ->
  gas_limit:Z.t ->
  infos:Network_info.t ->
  from:L2_types.evm_chain_family Account.t ->
  unit ->
  Ethereum_types.hex Lwt.t

(** Same as {!eth_transfer_exn}, but also returns the decoded
  {!Transaction_object.t} corresponding to the signed transaction.
  Returns [Error _] if decoding the raw transaction fails, and may
  raise [Failure] if the transaction cannot be crafted. *)
val eth_transfer_with_obj_exn :
  ?nonce:Z.t ->
  ?to_:Efunc_core.Eth.address ->
  ?data:Efunc_core.Private.b ->
  value:Z.t ->
  gas_limit:Z.t ->
  infos:Network_info.t ->
  from:L2_types.evm_chain_family Account.t ->
  unit ->
  (Ethereum_types.hex * Transaction_object.t) tzresult Lwt.t

(** Gas limit of the reveal that {!micheline_transfer_with_obj_exn} prepends
    and that {!micheline_standalone_reveal_exn} crafts. Callers need it to
    price the fee of the whole operation. *)
val cost_of_manager_operation :
  Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context.Gas.Arith.integral

(** Craft a Michelson transfer operation from [transfer] with [branch].
    The caller supplies [~nonce] for the transaction counter and
    optionally [~reveal_nonce] to prepend a Cons(Reveal, Transfer).
    This function is pure: it does not mutate any account state. *)
val micheline_transfer_with_obj_exn :
  nonce:Z.t ->
  ?reveal_nonce:Z.t ->
  Tezos_crypto.Hashed.Block_hash.t ->
  transfer ->
  (Ethereum_types.hex * Evm_node_lib_dev_tezlink.Tezos_types.Operation.t)
  tzresult
  Lwt.t

(** Craft a standalone Single(Reveal) operation for [src].
    The caller supplies [~nonce] for the reveal counter.
    This function is pure: it does not mutate any account state. *)
val micheline_standalone_reveal_exn :
  nonce:Z.t ->
  Tezos_crypto.Hashed.Block_hash.t ->
  fee:Tez.t ->
  L2_types.michelson_chain_family Account.t ->
  (Ethereum_types.hex * Evm_node_lib_dev_tezlink.Tezos_types.Operation.t)
  tzresult
  Lwt.t
