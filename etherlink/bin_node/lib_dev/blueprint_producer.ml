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

  (** [init parameters] initialises a value of type [C.t] using [parameters]. This
      does not start the client. *)
  val init : parameters -> t

  (** [start t] starts the Blueprint_producer client. *)
  val start : t -> unit tzresult Lwt.t

  (** [shutdown t] closes the the blueprint forger client.*)
  val shutdown : t -> unit tzresult Lwt.t

  (** [add_pending_transaction t raw_tx] sends the transaction [raw_tx] to the
      blueprint producer for inclusion in a blueprint. *)
  val add_pending_transaction :
    t -> string -> (Ethereum_types.hash, string) result tzresult Lwt.t

  (** [lock_tx_pool t] locks the transaction pool of [t]. *)
  val lock_tx_pool : t -> unit tzresult Lwt.t

  (** [unlock_tx_pool t] unlocks the transaction pool of [t]. *)
  val unlock_tx_pool : t -> unit tzresult Lwt.t

  (** [make_blueprint t] pulls the next blueprint from [t]. *)
  val make_blueprint :
    ?timestamp:Time.Protocol.t ->
    force:bool ->
    t ->
    ( (Blueprint_types.t * Ethereum_types.hash trace * int) option,
      tztrace )
    result
    Lwt.t

  (** [monitor_blueprints t] monitors [t] for new blueprints. Blueprints produced by [t]
      are pushed into the stream return by this call. *)
  val monitor_blueprints :
    t ->
    (Blueprint_types.t * Ethereum_types.hash trace * int) Lwt_stream.t
    * Lwt_watcher.stopper
end

type local_client_parameters = {
  rollup_node : (module Services_backend_sig.S);
  smart_rollup_address : string;
  sequencer_sk : Client_keys.sk_uri;
  cctxt : Client_context.wallet;
  maximum_number_of_chunks : int;
  maximum_delayed_transaction_size : int;
  tx_timeout_limit : int64;
  time_between_blocks : Configuration.time_between_blocks;
  min_time_between_blocks : float;
}

module Local_client : Client with type parameters = local_client_parameters =
struct
  type parameters = local_client_parameters

  type t = {
    rollup_node : (module Services_backend_sig.S);
    smart_rollup_address : string;
    sequencer_sk : Client_keys.sk_uri;
    cctxt : Client_context.wallet;
    maximum_number_of_chunks : int;
    maximum_delayed_transaction_size : int;
    tx_timeout_limit : int64;
    blueprint_notifier :
      (Blueprint_types.t * Ethereum_types.hash list * int) Lwt_watcher.input;
    time_between_blocks : Configuration.time_between_blocks;
    min_time_between_blocks : float;
  }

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

  let forge_blueprint ~force
      {
        sequencer_sk;
        cctxt;
        maximum_number_of_chunks;
        maximum_delayed_transaction_size;
        smart_rollup_address;
        _;
      } timestamp =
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
            ~sequencer_key:sequencer_sk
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
      ({
         rollup_node;
         smart_rollup_address;
         sequencer_sk;
         cctxt;
         maximum_number_of_chunks;
         maximum_delayed_transaction_size;
         tx_timeout_limit;
         time_between_blocks;
         min_time_between_blocks;
       } :
        parameters) =
    let blueprint_notifier = Lwt_watcher.create_input () in
    {
      rollup_node;
      smart_rollup_address;
      sequencer_sk;
      cctxt;
      maximum_number_of_chunks;
      maximum_delayed_transaction_size;
      tx_timeout_limit;
      blueprint_notifier;
      time_between_blocks;
      min_time_between_blocks;
    }

  let scheduler
      ({time_between_blocks; min_time_between_blocks; blueprint_notifier; _} as
       client :
        t) () =
    let rec loop last_produced_block =
      let open Lwt_result_syntax in
      match time_between_blocks with
      | Nothing ->
          (* Bind on a never-resolved promise ensures this call never returns,
             meaning no block will ever be produced. *)
          let task, _resolver = Lwt.task () in
          let*! () = task in
          return_unit
      | Time_between_blocks time_between_blocks -> (
          let now = Helpers.now () in
          (* We force if the last produced block is older than [time_between_blocks]. *)
          let force =
            let diff = Time.Protocol.(diff now last_produced_block) in
            diff >= Int64.of_float time_between_blocks
          in
          let* next_blueprint_opt = forge_blueprint ~force client now in
          let*! () = Lwt_unix.sleep min_time_between_blocks in
          match next_blueprint_opt with
          | None -> loop last_produced_block
          | Some next_blueprint ->
              let () = Lwt_watcher.notify blueprint_notifier next_blueprint in
              loop now)
    in
    loop @@ Helpers.now ()

  let start ({rollup_node; smart_rollup_address; tx_timeout_limit; _} as client)
      =
    let open Lwt_result_syntax in
    let parameters =
      Tx_pool.
        {rollup_node; smart_rollup_address; tx_timeout_limit; mode = Sequencer}
    in
    let* () = Tx_pool.start parameters in
    let _scheduler = scheduler client in
    return @@ ()

  let add_pending_transaction _state tx = Tx_pool.add tx

  (* TODO: Remove stopper, no longer necessary. *)

  let shutdown _t = Tx_pool.shutdown ()

  let lock_tx_pool _client = Tx_pool.lock_transactions ()

  let unlock_tx_pool _client = Tx_pool.unlock_transactions ()

  let make_blueprint ?timestamp ~force client =
    let open Lwt_result_syntax in
    let timestamp = Option.value timestamp ~default:(Helpers.now ()) in
    let* blueprint_opt = forge_blueprint ~force client timestamp in
    let () =
      Option.iter
        (fun blueprint ->
          Lwt_watcher.notify client.blueprint_notifier blueprint)
        blueprint_opt
    in
    return blueprint_opt

  let monitor_blueprints {blueprint_notifier; _} =
    Lwt_watcher.create_stream blueprint_notifier
end
