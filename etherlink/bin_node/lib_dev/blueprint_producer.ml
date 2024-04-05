(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@tirli.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

module type Client = sig
  (** The type of the blueprint forger. *)
  type t

  type parameters

  (** [C.init parameters] initialises a value of type [C.t] using [parameters]. *)
  val init : parameters -> t tzresult Lwt.t

  (** [shutdown t] closes the the blueprint forger client.*)
  val shutdown : t -> unit tzresult Lwt.t

  (** [add_pending_transaction t raw_tx] sends the transaction [raw_tx] to the
      blueprint producer for inclusion in a blueprint. *)
  val add_pending_transaction :
    t -> string -> (Ethereum_types.hash, string) result tzresult Lwt.t

  val lock_tx_pool : t -> unit tzresult Lwt.t

  val unlock_tx_pool : t -> unit tzresult Lwt.t

  val make_blueprint :
    ?timestamp:Time.Protocol.t ->
    force:bool ->
    t ->
    (Blueprint_types.t * Ethereum_types.hash list * int) option tzresult Lwt.t
end

type local_client_parameters = {
  rollup_node : (module Services_backend_sig.S);
  smart_rollup_address : string;
  sequencer_sk : Client_keys.sk_uri;
  cctxt : Client_context.wallet;
  maximum_number_of_chunks : int;
  maximum_delayed_transaction_size : int;
}

module Local_client : Client with type parameters = local_client_parameters =
struct
  type t = {
    sequencer_sk : Client_keys.sk_uri;
    cctxt : Client_context.wallet;
    smart_rollup_address : string;
    maximum_number_of_chunks : int;
    maximum_delayed_transaction_size : int;
  }

  type parameters = local_client_parameters

  let get_hashes ~transactions ~delayed_transactions =
    let open Result_syntax in
    let hashes =
      List.map
        (fun transaction ->
          let tx_hash_str = Ethereum_types.hash_raw_tx transaction in
          Ethereum_types.(
            Hash Hex.(of_string tx_hash_str |> show |> hex_of_string)))
        transactions
    in
    return (delayed_transactions @ hashes)

  let take_delayed_transactions ~maximum_number_of_chunks
      ~maximum_delayed_transaction_size =
    let open Lwt_result_syntax in
    let maximum_cumulative_size =
      Sequencer_blueprint.maximum_usable_space_in_blueprint
        maximum_number_of_chunks
    in
    let maximum_delayed_transactions =
      maximum_cumulative_size / maximum_delayed_transaction_size
    in
    let* delayed_transactions = Evm_context.delayed_inbox_hashes () in
    let delayed_transactions =
      List.take_n maximum_delayed_transactions delayed_transactions
    in
    let remaining_cumulative_size =
      maximum_cumulative_size - (List.length delayed_transactions * 4096)
    in
    return (delayed_transactions, remaining_cumulative_size)

  let minimum_ethereum_transaction_size =
    Rlp.(
      List
        [
          Value Bytes.empty;
          Value Bytes.empty;
          Value Bytes.empty;
          Value (Bytes.make 20 '\000');
          Value Bytes.empty;
          Value Bytes.empty;
          Value Bytes.empty;
          Value (Bytes.make 32 '\000');
          Value (Bytes.make 32 '\000');
        ]
      |> encode |> Bytes.length)

  let forge_blueprint ~force sequencer_key cctxt timestamp
      ~maximum_number_of_chunks ~maximum_delayed_transaction_size
      smart_rollup_address =
    let open Lwt_result_syntax in
    let* is_locked = Tx_pool.is_locked () in
    if is_locked then
      let*! () = Block_producer_events.production_locked () in
      return None
    else
      let* delayed_transactions, remaining_cumulative_size =
        take_delayed_transactions
          ~maximum_number_of_chunks
          ~maximum_delayed_transaction_size
      in
      let* transactions =
        (* Low key optimization to avoid even checking the txpool if there is not
           enough space for the smallest transaction. *)
        if remaining_cumulative_size <= minimum_ethereum_transaction_size then
          return []
        else
          Tx_pool.pop_transactions
            ~maximum_cumulative_size:remaining_cumulative_size
      in
      let*? hashes = get_hashes ~transactions ~delayed_transactions in
      let n = List.length transactions + List.length delayed_transactions in
      if force || n > 0 then
        let*! head_info = Evm_context.head_info () in
        Helpers.with_timing
          (Blueprint_events.blueprint_production
             head_info.next_blueprint_number)
        @@ fun () ->
        let* payload =
          Helpers.with_timing
            (Blueprint_events.blueprint_proposal
               head_info.next_blueprint_number)
          @@ fun () ->
          Sequencer_blueprint.create
            ~sequencer_key
            ~cctxt
            ~timestamp
            ~smart_rollup_address
            ~transactions
            ~delayed_transactions
            ~parent_hash:head_info.current_block_hash
            ~number:head_info.next_blueprint_number
        in
        let*! () =
          List.iter_p
            (fun hash -> Block_producer_events.transaction_selected ~hash)
            hashes
        in
        let blueprint =
          Blueprint_types.
            {payload; timestamp; number = head_info.next_blueprint_number}
        in
        return @@ Some (blueprint, delayed_transactions, n)
      else return None

  let init
      {
        rollup_node;
        smart_rollup_address;
        sequencer_sk;
        cctxt;
        maximum_number_of_chunks;
        maximum_delayed_transaction_size;
      } =
    let parameters =
      Tx_pool.{rollup_node; smart_rollup_address; mode = Sequencer}
    in
    let open Lwt_result_syntax in
    let* () = Tx_pool.start parameters in
    return
      {
        sequencer_sk;
        cctxt;
        smart_rollup_address;
        maximum_number_of_chunks;
        maximum_delayed_transaction_size;
      }

  let add_pending_transaction _state tx = Tx_pool.add tx

  (* TODO: Remove stopper, no longer necessary. *)

  let shutdown _t = Tx_pool.shutdown ()

  let lock_tx_pool _client = Tx_pool.lock_transactions ()

  let unlock_tx_pool _client = Tx_pool.unlock_transactions ()

  let make_blueprint ?timestamp ~force
      {
        sequencer_sk;
        cctxt;
        smart_rollup_address;
        maximum_number_of_chunks;
        maximum_delayed_transaction_size;
      } =
    let timestamp = Option.value timestamp ~default:(Helpers.now ()) in
    forge_blueprint
      ~force
      sequencer_sk
      cctxt
      timestamp
      smart_rollup_address
      ~maximum_number_of_chunks
      ~maximum_delayed_transaction_size
end
