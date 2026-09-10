(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type 'f signer =
  | Eth_signer : Eth_signer.t -> L2_types.evm_chain_family signer
  | Mich_signer :
      Tezos_crypto.Signature.V3.secret_key
      -> L2_types.michelson_chain_family signer

type 'f address =
  | Eth_address : Ethereum_types.address -> L2_types.evm_chain_family address
  | Mich_address :
      Signature.V3.Public_key_hash.t
      -> L2_types.michelson_chain_family address

type 'f t = {
  mutable nonce : Z.t;
      (** The nonce of the account, as far as Floodgate is concerned. The nonce
          of an account is incremented by the {!Tx_queue} every time a
          transaction it has injected is accepted. *)
  mutable balance : Z.t;
      (** An underapproximation of the balance of an account, based on its
      initial balance minus the fees and the funds it has transfered to
      other addresses. This value is updated by the {!Tx_queue} every time
      a transaction it has injected is accepted. *)
  signer : 'f signer;
  address : 'f address;
  mutable revealed : bool;
      (** Whether the account has been revealed on-chain. Only relevant for
          Michelson accounts. *)
}

type ex_address = Ex_address : 'f address -> ex_address

val address_encoding : ex_address Data_encoding.encoding

val pp_ex_address : Format.formatter -> ex_address -> unit

val ex_address_of_t : 'f t -> ex_address

val fresh : 'f L2_types.chain_family -> 'f t

val increment_nonce : 'f t -> unit

val credit : 'f t -> Z.t -> unit

val debit : 'f t -> Z.t -> unit

val mark_revealed : 'f t -> unit

val address : L2_types.evm_chain_family t -> Efunc_core.Private.address

val address_et : L2_types.evm_chain_family t -> Ethereum_types.address

val pp_pkh : Format.formatter -> 'f t -> unit

val from_eth_signer :
  evm_node_endpoint:Uri.t ->
  Eth_signer.t ->
  L2_types.evm_chain_family t tzresult Lwt.t

val from_mich_signer :
  cctxt:
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .full ->
  Signature.V3.Secret_key.t ->
  L2_types.michelson_chain_family t tzresult Lwt.t

val fetch_counter :
  cctxt:
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .full ->
  Signature.V3.Public_key_hash.t ->
  Z.t tzresult Lwt.t

(** [fetch_balance ~cctxt pkh] is the balance of the implicit account [pkh],
    in mutez. *)
val fetch_balance :
  cctxt:
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .full ->
  Signature.V3.Public_key_hash.t ->
  Z.t tzresult Lwt.t
