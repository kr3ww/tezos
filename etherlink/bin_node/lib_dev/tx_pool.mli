(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Marigold <contact@marigold.dev>                        *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

type mode =
  | Proxy
  | Sequencer
  | Relay
      (** Relays the transactions when they are valid w.r.t. the local state. *)
  | Forward of {
      injector : string -> (Ethereum_types.hash, string) result tzresult Lwt.t;
    }
      (** Forwards the transactions without checking the
          transaction validity. *)

type parameters = {
  backend : (module Services_backend_sig.S);  (** The backend RPC module. *)
  smart_rollup_address : string;  (** The address of the smart rollup. *)
  mode : mode;
  tx_timeout_limit : int64;  (** TTL of a transaction inside the pool. *)
  tx_pool_addr_limit : int;  (** Maximum allowed addresses inside the pool. *)
  tx_pool_tx_per_addr_limit : int;
      (** Maximum allowed transactions per address inside the pool. *)
  max_number_of_chunks : int option;
      (** Maximum allowed number of chunks to be sent (relevant for the
          sequencer). *)
}

(** [start ~id parameters] starts a tx-pool with id [id] *)
val start : id:L2_chain_id.t -> parameters -> unit tzresult Lwt.t

(** [shutdown ()] stops all the tx-pools, waiting for the ongoing
    request of each pool to be processed. *)
val shutdown : unit -> unit tzresult Lwt.t

(** Watcher that gets notified each time a transaction is added to the
    pending state. *)
val txs_watcher : Ethereum_types.Subscription.output Lwt_watcher.input

(** [add ~id transaction_object raw_tx] adds a eth transaction and its
    raw contents to the tx-pool with id [id].

    The consistency between [transaction_object] and [raw_tx] is assumed by
    [add]. It is the responsibility of the caller to enforce it. *)
val add :
  id:L2_chain_id.t ->
  Ethereum_types.transaction_object ->
  string ->
  (Ethereum_types.hash, string) result tzresult Lwt.t

(** [nonce ~id address] returns the nonce of the user
    Returns the first gap in the tx-pool with id [id], or the nonce
    stored on the rollup if no transactions are in the pool. *)
val nonce :
  id:L2_chain_id.t ->
  Ethereum_types.Address.t ->
  Ethereum_types.quantity tzresult Lwt.t

(** [pop_transactions ~id ~maximum_cumulative_size] pops as much valid
    transactions as possible from the pool with id [id], until their
    cumulative size exceeds [maximum_cumulative_size]. Returns no
    transactions if the pool is locked. *)
val pop_transactions :
  id:L2_chain_id.t ->
  maximum_cumulative_size:int ->
  (string * Ethereum_types.transaction_object) list tzresult Lwt.t

(** [pop_and_inject_transactions id] pops the valid transactions from
    the pool with id [id] using {!pop_transactions} and injects them
    using [inject_raw_transactions] provided by
    {!parameters.backend}. *)
val pop_and_inject_transactions : L2_chain_id.t -> unit tzresult Lwt.t

(** [pop_and_inject_transactions_lazy id] same as
    [pop_and_inject_transactions id] but don't wait for the request to
    complete *)
val pop_and_inject_transactions_lazy : L2_chain_id.t -> unit tzresult Lwt.t

(** [lock_transactions id] locks the transactions in the pool with id
    [id], new transactions can be added but nothing can be retrieved
    with {!pop_transactions}. *)
val lock_transactions : L2_chain_id.t -> unit tzresult Lwt.t

(** [unlock_transactions id] unlocks the transactions if it was locked by
    {!lock_transactions id}. *)
val unlock_transactions : L2_chain_id.t -> unit tzresult Lwt.t

(** [is_locked ()] checks if at least one pool is locked. *)
val is_locked : unit -> bool tzresult Lwt.t

val size_info : L2_chain_id.t -> Metrics.Tx_pool.size_info tzresult Lwt.t

val get_tx_pool_content : L2_chain_id.t -> Ethereum_types.txpool tzresult Lwt.t

(** [find ~id tx_hash] look into the tx pool with id [id] if a
    transaction with hash [tx_hash] exists and returns it's
    corresponding {!Ethereum_types.transaction_object}. *)
val find :
  id:L2_chain_id.t ->
  Ethereum_types.hash ->
  Ethereum_types.transaction_object option tzresult Lwt.t

val clear_popped_transactions : L2_chain_id.t -> unit tzresult Lwt.t
