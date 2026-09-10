(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

let forever () = fst (Lwt.task ())

module Tx_queue = Evm_node_lib_dev.Tx_queue

type preconfirmed_data = {
  timestamp : Ptime.t;
  block_number : Ethereum_types.quantity;
}

type ic_bench = {
  sent : (Ethereum_types.hash, Ptime.t) Stdlib.Hashtbl.t;
  included : (Ethereum_types.hash, Ptime.t) Stdlib.Hashtbl.t;
  preconfirmed : (Ethereum_types.hash, preconfirmed_data) Stdlib.Hashtbl.t;
}

type ic_data = {ic_bench : ic_bench; oc : out_channel}

let ic_bench_size = 100

(* Conservative upper-bound on serialized operation size in bytes.
   A reveal+transfer op is ~300 bytes; we use 1000 for safety. *)
let michelson_max_op_bytes = 1000

let mutez_of_nanotez_ceil nanotez =
  let mutez = Q.(nanotez / of_int 1000) in
  Z.cdiv (Q.num mutez) (Q.den mutez)

(* Minimal fee accepted by the Tezlink prevalidator for an operation with
   [gas_limit], mirroring [Tezlink_prevalidation.compute_minimal_fees]: the
   DA fee over the whole operation plus the execution fee over its gas
   limit, each converted from nanotez to mutez with a ceiling. *)
let michelson_fee ~gas_limit (infos : Network_info.t) =
  let da_fee =
    mutez_of_nanotez_ceil
      Q.(
        infos.Network_info.minimal_nanotez_per_byte
        * of_int michelson_max_op_bytes)
  in
  let execution_fee =
    mutez_of_nanotez_ceil
      Q.(infos.Network_info.minimal_nanotez_per_gas_unit * of_bigint gas_limit)
  in
  Evm_node_lib_dev_tezlink.Tezos_types.Tez.of_mutez_z Z.(da_fee + execution_fee)

let michelson_gas_limit =
  Evm_node_lib_dev_tezlink.Tezos_types.Operation.gas_limit_to_z
    (Evm_node_lib_dev_tezlink.Tezlink_constants.all_constants ()).parametric
      .hard_gas_limit_per_operation

let michelson_reveal_gas_limit =
  Evm_node_lib_dev_tezlink.Tezos_types.Operation.gas_limit_to_z
    Craft.cost_of_manager_operation

(* Michelson operations must branch on a recent Tezos X block. *)
let require_branch branch =
  Option.to_result
    ~none:[error_of_fmt "Michelson operations require a valid branch"]
    branch

let require_branch_exn branch =
  match branch with
  | Some b -> b
  | None -> Stdlib.failwith "Michelson operations require a valid branch"

let michelson_contents_list
    (operation : Evm_node_lib_dev_tezlink.Tezos_types.Operation.t) =
  let open Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context in
  let open Operation in
  let {protocol_data = Operation_data {contents; _}; _} = operation.op in
  to_list (Contents_list contents)

let michelson_amount
    (operation : Evm_node_lib_dev_tezlink.Tezos_types.Operation.t) =
  let open Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context in
  List.fold_left
    (fun acc (Contents op_content) ->
      match op_content with
      | Manager_operation {operation = Transaction {amount; _}; _} ->
          Z.add acc
          @@ Evm_node_lib_dev_tezlink.Tezos_types.Tez.to_mutez_z amount
      | _ -> acc)
    Z.zero
    (michelson_contents_list operation)

(* Total fee declared by an operation, in mutez. *)
let michelson_fees
    (operation : Evm_node_lib_dev_tezlink.Tezos_types.Operation.t) =
  Evm_node_lib_dev_tezlink.Tezos_types.Tez.to_mutez_z operation.fee

let michelson_has_reveal
    (operation : Evm_node_lib_dev_tezlink.Tezos_types.Operation.t) =
  let open Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context in
  List.exists
    (fun (Contents op_content) ->
      match op_content with
      | Manager_operation {operation = Reveal _; _} -> true
      | _ -> false)
    (michelson_contents_list operation)

(* Tezlink RPCs are served under the /tezlink prefix of the EVM node. *)
let tezlink_endpoint rpc_endpoint =
  let base = Uri.path rpc_endpoint in
  let base = if base = "/" then "" else base in
  Uri.with_path rpc_endpoint (base ^ "/tezlink")

let make_tezos_cctxt rpc_endpoint =
  let open Client_context_unix in
  let full =
    new unix_full
      ~chain:`Main
      ~block:(`Head 0)
      ~confirmations:None
      ~password_filename:None
      ~base_dir:
        (Filename.concat
           (Filename.get_temp_dir_name ())
           (Format.asprintf "floodgate-%d" (Unix.getpid ())))
      ~rpc_config:
        {
          media_type = Media_type.Command_line.Any;
          endpoint = tezlink_endpoint rpc_endpoint;
          logger = Tezos_rpc_http_client_unix.RPC_client_unix.null_logger;
        }
      ~verbose_rpc_error_diagnostics:false
  in
  new
    Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_client
    .Protocol_client_context
    .wrap_full
    full

let operation_hash_of_tx_hash tx_hash =
  let bytes = Ethereum_types.hash_to_bytes tx_hash |> Bytes.of_string in
  Operation_hash.of_bytes bytes

module Current_block_services =
  Tezos_shell_services.Block_services.Make
    (Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_protocol)
    (Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_protocol)

let get_michelson_receipt ~cctxt ~tx_hash =
  let open Lwt_result_syntax in
  let*? target_hash = operation_hash_of_tx_hash tx_hash in
  let find_operation target_hash
      (operations : Current_block_services.operation list list) =
    List.find_map
      (List.find_opt (fun (op : Current_block_services.operation) ->
           Operation_hash.equal op.hash target_hash))
      operations
  in

  let* stream, stopper =
    Tezos_shell_services.Monitor_services.heads cctxt `Main
  in

  (* Give up after this many blocks to avoid spinning forever when an
     operation was dropped or invalidated before inclusion. *)
  let max_blocks = 120 in
  (* Ensure we always stop the monitor when we return (success or error). *)
  Lwt.finalize
    (fun () ->
      let rec wait_loop blocks_seen =
        if blocks_seen >= max_blocks then
          failwith
            "get_michelson_receipt: operation %a not found after %d blocks"
            Ethereum_types.pp_hash
            tx_hash
            max_blocks
        else
          let*! head = Lwt_stream.get stream in
          match head with
          | None -> failwith "Heads monitor stream ended unexpectedly"
          | Some (block_hash, _header) -> (
              let* included_ops =
                Current_block_services.Operations.operations
                  cctxt
                  ~block:(`Hash (block_hash, 0))
                  ()
              in
              match find_operation target_hash included_ops with
              | None -> wait_loop (blocks_seen + 1)
              | Some op -> (
                  match op.receipt with
                  | Current_block_services.Empty | Too_large -> return None
                  | Receipt r -> return (Some r)))
      in

      wait_loop 0)
    (fun () ->
      stopper () ;
      Lwt.return_unit)

type _ receipt =
  | Evm_receipt : Transaction_receipt.t -> L2_types.evm_chain_family receipt
  | Michelson_receipt :
      Current_block_services.Proto.operation_receipt option
      -> L2_types.michelson_chain_family receipt

let raw_transfer (type f) ~(chain_family : f L2_types.chain_family)
    ?(callback = fun _ -> Lwt.return_unit) ~raw_tx
    ~(transaction_object : Tx_queue_types.transaction_object_t) ~infos
    ~(from : f Account.t) () =
  let open Lwt_result_syntax in
  match (chain_family, transaction_object) with
  | L2_types.EVM, Evm transaction_object -> (
      let (Qty gas_limit) = Transaction_object.gas transaction_object in
      let (Qty value) = Transaction_object.value transaction_object in
      let fees = Z.(gas_limit * infos.Network_info.base_fee_per_gas) in
      let callback reason =
        (match reason with
        | `Confirmed ->
            Account.debit from Z.(value + fees) ;
            Account.increment_nonce from
        | _ -> ()) ;
        callback reason
      in
      let next_nonce = Ethereum_types.quantity_of_z from.nonce in
      let* add_res =
        Tx_queue.add
          ~callback
          ~next_nonce
          (Tx_queue_types.Evm transaction_object)
          ~raw_tx
      in
      match add_res with
      | Ok (_ : Ethereum_types.hash) -> return_unit
      | Error e ->
          Lwt.fail_with @@ Format.asprintf "Error adding to the tx_queue: %s" e)
  | L2_types.Michelson, Michelson transaction_object -> (
      let value = michelson_amount transaction_object in
      let fees = michelson_fees transaction_object in
      let has_reveal = michelson_has_reveal transaction_object in
      let mark_revealed () =
        if has_reveal && not from.revealed then Account.mark_revealed from
      in
      let callback reason =
        (match reason with
        | `Confirmed ->
            mark_revealed () ;
            Account.debit from Z.(value + fees) ;
            (* Increment once per manager operation in the batch:
               Cons(Reveal, Transfer) = 2, Single(Transfer) = 1. *)
            Account.increment_nonce from ;
            if has_reveal then Account.increment_nonce from
        | _ -> ()) ;
        callback reason
      in
      let next_nonce = Ethereum_types.quantity_of_z (Z.succ from.nonce) in
      let* add_res =
        Tx_queue.add
          ~callback
          ~next_nonce
          (Tx_queue_types.Michelson transaction_object)
          ~raw_tx
      in
      match add_res with
      | Ok _ -> return_unit
      | Error e ->
          Lwt.fail_with @@ Format.asprintf "Error adding to the tx_queue: %s" e)
  | _ -> failwith "raw_transfer: mismatched chain family and transaction object"

let send_standalone_reveal ~infos ~branch_hash ~account ~label =
  let open Lwt_result_syntax in
  let*? fee = michelson_fee ~gas_limit:michelson_reveal_gas_limit infos in
  let nonce = Z.succ account.Account.nonce in
  let* raw_tx, tx_object =
    Craft.micheline_standalone_reveal_exn ~nonce branch_hash ~fee account
  in
  let result, waker = Lwt.wait () in
  let fees = Evm_node_lib_dev_tezlink.Tezos_types.Tez.to_mutez_z fee in
  let callback reason =
    (match reason with
    | `Confirmed ->
        Account.mark_revealed account ;
        Account.increment_nonce account ;
        Account.debit account fees ;
        Lwt.wakeup waker ()
    | `Refused -> Lwt.wakeup_exn waker (Failure (label ^ " was refused"))
    | `Dropped -> Lwt.wakeup_exn waker (Failure (label ^ " was dropped"))
    | _ -> ()) ;
    Lwt.return_unit
  in
  let next_nonce = Ethereum_types.quantity_of_z nonce in
  let* add_res =
    Tx_queue.add
      ~callback
      ~next_nonce
      (Tx_queue_types.Michelson tx_object)
      ~raw_tx
  in
  (match add_res with
  | Ok _ -> ()
  | Error e ->
      Lwt.wakeup_exn
        waker
        (Failure (Format.asprintf "%s tx_queue error: %s" label e))) ;
  let*! () = result in
  return_unit

(* Craft a signed Michelson transfer from [from] to [to_] (a fresh
   address when [None]), prepending a reveal when [from] is unrevealed.
   Counters are computed without mutating the account — nonce
   management happens in the caller's Confirmed callback. *)
let craft_michelson_transfer ?to_ ~branch ~gas_limit ~value ~fresh_dst ~infos
    (from : L2_types.michelson_chain_family Account.t) =
  let open Lwt_result_syntax in
  let gas_limit_z = gas_limit in
  let gas_limit =
    Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context.Gas.Arith
    .integral_exn
      gas_limit_z
  in
  let to_, fresh_dst =
    match to_ with
    | Some pkh -> (pkh, fresh_dst)
    | None ->
        let (Account.Mich_address pkh) =
          (Account.fresh L2_types.Michelson).address
        in
        (* A destination we generate ourselves is never allocated yet. *)
        (pkh, true)
  in
  let*? amount = Evm_node_lib_dev_tezlink.Tezos_types.Tez.of_mutez_z value in
  let reveal_nonce =
    if not from.Account.revealed then Some Z.(succ from.nonce) else None
  in
  (* The fee is paid for the whole batch, so it must cover the gas of the
     prepended reveal too. *)
  let batch_gas_limit =
    match reveal_nonce with
    | Some _ -> Z.add gas_limit_z michelson_reveal_gas_limit
    | None -> gas_limit_z
  in
  let*? fee = michelson_fee ~gas_limit:batch_gas_limit infos in
  let nonce =
    match reveal_nonce with Some rn -> Z.succ rn | None -> Z.succ from.nonce
  in
  let* raw_tx, tx_object =
    Craft.micheline_transfer_with_obj_exn
      ~nonce
      ?reveal_nonce
      branch
      {
        src = from;
        dst = to_;
        amount;
        fee;
        gas_limit;
        storage_limit = Z.zero;
        fresh_dst;
      }
  in
  let tx_hash =
    Evm_node_lib_dev_tezlink.Tezos_types.Operation.hash_operation tx_object
  in
  return (raw_tx, tx_object, tx_hash, fee, Option.is_some reveal_nonce)

let transfer (type f) ~(chain_family : f L2_types.chain_family) ?callback
    ?(to_ : f Account.address option) ?(value = Z.zero) ~branch ?nonce ?data
    ~gas_limit ~infos ~(from : f Account.t) ?fresh_dst ?on_hash () =
  let open Lwt_result_syntax in
  match chain_family with
  | L2_types.EVM ->
      let to_ =
        match to_ with
        | Some (Account.Eth_address Ethereum_types.(Address (Hex address))) ->
            Some (Efunc_core.Types.a address)
        | None -> None
      in

      let* raw_tx, transaction_object =
        Craft.eth_transfer_with_obj_exn
          ?nonce
          ~infos
          ~from
          ?to_
          ~gas_limit
          ~value
          ?data
          ()
      in
      let tx_hash = Transaction_object.hash transaction_object in
      Option.iter (fun f -> f tx_hash) on_hash ;
      let* () =
        raw_transfer
          ~chain_family
          ?callback
          ~raw_tx
          ~transaction_object:(Evm transaction_object)
          ~infos
          ~from
          ()
      in
      return tx_hash
  | L2_types.Michelson ->
      let to_ = Option.map (fun (Account.Mich_address pkh) -> pkh) to_ in
      let*? branch = require_branch branch in
      let* raw_tx, transaction_object, tx_hash, _fee, _has_reveal =
        craft_michelson_transfer
          ?to_
          ~branch
          ~gas_limit
          ~value
          ~fresh_dst:(Option.value ~default:false fresh_dst)
          ~infos
          from
      in
      Option.iter (fun f -> f tx_hash) on_hash ;
      let* () =
        raw_transfer
          ~chain_family
          ?callback
          ~raw_tx
          ~transaction_object:(Michelson transaction_object)
          ~infos
          ~from
          ()
      in
      return tx_hash

let send_raw_jsonrpc ~relay_endpoint
    ~method_module:
      (module M : Rpc_encodings.METHOD
        with type input = Ethereum_types.hex
         and type output = Ethereum_types.hash) txn =
  let open Lwt_result_syntax in
  let uuid_seed = Random.get_state () in
  let req_id = Uuidm.(v4_gen uuid_seed () |> to_string ~upper:false) in
  let txn =
    Rpc_encodings.JSONRPC.
      {
        method_ = M.method_;
        parameters = Some (Data_encoding.Json.construct M.input_encoding txn);
        id = Some (Id_string req_id);
      }
  in

  let* response =
    Rollup_services.call_service
      ~keep_alive:true
      ~base:relay_endpoint
      ~timeout:Network_info.timeout
      (Batch.dispatch_service ~path:Resto.Path.root)
      ()
      ()
      txn
  in

  match response.value with
  | Ok res ->
      let hash = Data_encoding.Json.destruct M.output_encoding res in
      return hash
  | Error error ->
      let*! () = Floodgate_events.rpc_error error in
      failwith "Could not send transaction"

let send_raw_transaction ~relay_endpoint txn =
  send_raw_jsonrpc
    ~relay_endpoint
    ~method_module:(module Rpc_encodings.Send_raw_transaction)
    txn

let send_raw_tezlink_operation ~relay_endpoint txn =
  send_raw_jsonrpc
    ~relay_endpoint
    ~method_module:(module Rpc_encodings.Send_raw_tezlink_operation)
    txn

type attempt = Always | Never | Number of int

let one_xtz = Z.(of_int 1_000_000_000 * of_int 1_000_000_000)

let xtz_of_int x = Z.(of_int x * one_xtz)

(* EVM uses 18-decimal "wei" (10^18 per ETH), Tezos uses 6-decimal
   "mutez" (10^6 per tez).  1 mutez = 10^18 / 10^6 = 10^12 base units. *)
let base_units_per_mutez = Z.of_int 1_000_000_000_000

let michelson_mutez_of_base_units amount = Z.div amount base_units_per_mutez

let controller_from_signer (type f) ~rpc_endpoint ~min_balance cctxt
    (controller : f Account.signer) : f Account.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  match controller with
  | Eth_signer controller ->
      let* controller =
        Account.from_eth_signer ~evm_node_endpoint:rpc_endpoint controller
      in
      let* (Qty controller_balance) =
        Batch.call
          (module Rpc_encodings.Get_balance)
          ~keep_alive:true
          ~timeout:Network_info.timeout
          ~evm_node_endpoint:rpc_endpoint
          (Account.address_et controller, Block_parameter Latest)
      in
      let* () =
        when_ Compare.Z.(controller_balance < min_balance) @@ fun () ->
        failwith
          "Controller %a does not have enough fund"
          Account.pp_pkh
          controller
      in
      return controller
  | Mich_signer controller ->
      let* controller = Account.from_mich_signer ~cctxt controller in
      let min_balance_mutez = michelson_mutez_of_base_units min_balance in
      let* () =
        when_ Compare.Z.(controller.balance < min_balance_mutez) @@ fun () ->
        failwith
          "Controller %a does not have enough fund: has %a, needs at least %a"
          Account.pp_pkh
          controller
          Z.pp_print
          controller.balance
          Z.pp_print
          min_balance_mutez
      in
      return controller

let drop_reason ~start =
  let elapsed = Ptime.diff (Time.System.now ()) start in
  Format.asprintf "not confirmed after %.3fs" (Ptime.Span.to_float_s elapsed)

(** [send_transaction_and_wait ~infos from to_ value] injects, through the Tx
    queue, a transaction from [from] to [to_] of [value] native tokens, and
    wait for it to be confirmed. It will return an error if the transactions
    is not confirmed, either because it was dropped or refused. *)

let send_transaction_and_wait (type f) ~(chain_family : f L2_types.chain_family)
    ~infos ~gas_limit ~(from : f Account.t) ?(to_ : f Account.address option)
    ~branch ~value ?fresh_dst () =
  let open Lwt_result_syntax in
  let start = Time.System.now () in
  let tx_hash_ref = ref None in
  let set_hash hash = tx_hash_ref := Some hash in
  let log_dropped () =
    let open Lwt_syntax in
    let reason = drop_reason ~start in
    match !tx_hash_ref with
    | Some hash -> Floodgate_events.transaction_dropped from hash reason
    | None -> return_unit
  in
  let result, waker = Lwt.wait () in
  let callback reason =
    let open Lwt_syntax in
    match reason with
    | `Accepted -> Lwt.return_unit
    | `Confirmed ->
        Lwt.wakeup waker (Ok ()) ;
        Lwt.return_unit
    | `Refused ->
        Lwt.wakeup waker (Error [error_of_fmt "Transaction was refused"]) ;
        Lwt.return_unit
    | `Dropped ->
        let* () = log_dropped () in
        Lwt.wakeup waker (Error [error_of_fmt "Transaction was dropped"]) ;
        Lwt.return_unit
  in
  let* _tx_hash =
    transfer
      ~chain_family
      ~branch
      ~callback
      ~on_hash:set_hash
      ?to_
      ~value
      ~infos
      ~from
      ~gas_limit
      ?fresh_dst
      ()
  in
  result

module State = struct
  let transactions_count = ref 0

  let dummy_data_size = ref None

  let incr_transactions_count n = transactions_count := !transactions_count + n

  let rec report ~elapsed_time =
    let open Lwt_syntax in
    let start = Time.System.now () in
    transactions_count := 0 ;
    let* () = Lwt_unix.sleep elapsed_time in
    let stop = Time.System.now () in
    let transactions = !transactions_count in
    let diff = Ptime.diff stop start in
    let* () = Floodgate_events.measured_tps transactions diff in
    let* () =
      match !dummy_data_size with
      | None -> Lwt.return_unit
      | Some dummy_data_size ->
          let dummy_data_size_sent = transactions * dummy_data_size in
          let dummy_data_size_sent_kb = dummy_data_size_sent / 1000 in
          Floodgate_events.measured_dps dummy_data_size_sent_kb diff
    in
    report ~elapsed_time
end

(** Pick a random transfer target.
    - [fresh_dst_probability] chance: a fresh random address (fresh_dst = true)
    - otherwise: a random peer from the registry (or self) *)
let pick_target (type f) ~(chain_family : f L2_types.chain_family)
    ~(self : f Account.address) ~(peers : f Account.address list ref)
    ~(fresh_dst_probability : float) : f Account.address * bool =
  let random_float = Random.float 1.0 in
  if random_float < fresh_dst_probability then
    ((Account.fresh chain_family).address, true)
  else
    match !peers with
    | [] -> (self, false)
    | addrs ->
        let arr = Array.of_list addrs in
        let idx = Random.int (Array.length arr) in
        (arr.(idx), false)

let retry_transfer (type f) ~(chain_family : f L2_types.chain_family)
    ?confirmation_wakener ~start ~infos ~gas_limit ~nonce ~branch ~ic_data
    ~transfer_amount ~fresh_dst retry_attempt (account : f Account.t) data
    (to_ : f Account.address) =
  let open Lwt_syntax in
  let* ( raw_tx,
         (tx_object : Tx_queue_types.transaction_object_t),
         tx_hash,
         michelson_context ) =
    match chain_family with
    | L2_types.EVM ->
        let to_ =
          match to_ with
          | Account.Eth_address Ethereum_types.(Address (Hex address)) ->
              Some (Efunc_core.Types.a address)
        in

        let* tx_data =
          Craft.eth_transfer_with_obj_exn
            ~nonce
            ~infos
            ~from:account
            ?to_
            ~gas_limit
            ~value:transfer_amount
            ?data
            ()
        in
        let* raw_tx, tx_object =
          Misc.unwrap_error_monad @@ fun () -> Lwt.return tx_data
        in
        let tx_hash = Transaction_object.hash tx_object in
        return (raw_tx, Tx_queue_types.Evm tx_object, tx_hash, None)
    | L2_types.Michelson ->
        let branch = require_branch_exn branch in
        let gas_limit_z = gas_limit in
        let gas_limit =
          Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context.Gas.Arith
          .integral_exn
            gas_limit_z
        in
        let (Account.Mich_address pkh) = to_ in
        let* tx_data =
          let open Lwt_result_syntax in
          let*? amount =
            Evm_node_lib_dev_tezlink.Tezos_types.Tez.of_mutez_z transfer_amount
          in
          let*? fee = michelson_fee ~gas_limit:gas_limit_z infos in
          (* The nonce from salvo is the pre-increment value; the
             on-chain counter must be nonce + 1 (matching the old
             behavior where craft.ml called increment_nonce first). *)
          Craft.micheline_transfer_with_obj_exn
            ~nonce:(Z.succ nonce)
            branch
            {
              src = account;
              dst = pkh;
              amount;
              fee;
              gas_limit;
              storage_limit = Z.zero;
              fresh_dst;
            }
        in
        let* raw_tx, tx_object =
          Misc.unwrap_error_monad @@ fun () -> Lwt.return tx_data
        in
        let tx_hash =
          Evm_node_lib_dev_tezlink.Tezos_types.Operation.hash_operation
            tx_object
        in
        return
          ( raw_tx,
            Tx_queue_types.Michelson tx_object,
            tx_hash,
            Some (gas_limit_z, branch) )
  in
  let* () =
    match michelson_context with
    | Some (gas_limit_z, branch) ->
        Floodgate_events.michelson_tx_prepared
          account
          tx_hash
          gas_limit_z
          branch
    | None -> return_unit
  in
  (* Returns [true] when a retry was injected: its own callback will wake
     [confirmation_wakener], so the caller must not wake it as well. *)
  let rec maybe_retry ~attempt =
    match retry_attempt with
    | Always ->
        let* () = aux ~attempt:(attempt + 1) in
        return true
    | Never -> return false
    | Number max_attempt when attempt >= max_attempt ->
        let* () = Floodgate_events.transaction_retried_failed account attempt in
        return false
    | Number _ ->
        let* () = aux ~attempt:(attempt + 1) in
        return true
  and aux ~attempt =
    let callback reason =
      let open Lwt_syntax in
      match reason with
      | `Accepted ->
          Option.iter
            (fun {ic_bench; _} ->
              Stdlib.Hashtbl.add ic_bench.sent tx_hash (Ptime_clock.now ()))
            ic_data ;
          let* () =
            match michelson_context with
            | Some _ -> Floodgate_events.transaction_accepted account tx_hash
            | None -> return_unit
          in
          Lwt.return_unit
      | `Refused ->
          let* () = Floodgate_events.transaction_refused account in
          let* retried = maybe_retry ~attempt in
          (* If retries are exhausted, unblock the salvo so the loop
             can continue with fresh operations. *)
          if not retried then
            Option.iter (fun u -> Lwt.wakeup u ()) confirmation_wakener ;
          Lwt.return_unit
      | `Confirmed ->
          State.incr_transactions_count 1 ;
          let end_ = Time.System.now () in
          let* () =
            Floodgate_events.transaction_confirmed
              account
              Ptime.(diff end_ start)
          in
          let* () =
            if attempt > 0 then
              Floodgate_events.transaction_retried_confirmed
                account
                attempt
                Ptime.(diff end_ start)
            else Lwt.return_unit
          in
          Option.iter (fun u -> Lwt.wakeup u ()) confirmation_wakener ;
          Lwt.return_unit
      | `Dropped ->
          let reason = drop_reason ~start in
          let* () =
            Floodgate_events.transaction_dropped account tx_hash reason
          in
          let* retried = maybe_retry ~attempt in
          (* If retries are exhausted, unblock the salvo so the loop
             can continue with fresh operations. *)
          if not retried then
            Option.iter (fun u -> Lwt.wakeup u ()) confirmation_wakener ;
          Lwt.return_unit
    in
    Misc.unwrap_error_monad @@ fun () ->
    raw_transfer
      ~chain_family
      ~infos
      ~raw_tx
      ~transaction_object:tx_object
      ~callback
      ~from:account
      ()
  in
  aux ~attempt:0

let salvo ~chain_family ~txs_per_salvo retry_attempt ~infos ~gas_limit ~branch
    ~ic_data ~transfer_amount ~fresh_dst account data to_ =
  let open Lwt_syntax in
  let last_confirmation, confirmation_wakener = Lwt.wait () in
  let rec aux ~start ~nonce ~last_nonce =
    let is_last_nonce = Compare.Z.(Z.succ nonce >= last_nonce) in
    let confirmation_wakener =
      if is_last_nonce then Some confirmation_wakener else None
    in
    let* () =
      retry_transfer
        ~chain_family
        ?confirmation_wakener
        ~nonce
        ~start
        ~infos
        ~gas_limit
        ~branch
        ~ic_data
        ~transfer_amount
        ~fresh_dst
        retry_attempt
        account
        data
        to_
    in
    if not is_last_nonce then aux ~start ~last_nonce ~nonce:(Z.succ nonce)
    else return_unit
  in
  let start = Time.System.now () in
  let start_nonce = account.Account.nonce in
  let last_nonce = Z.(of_int txs_per_salvo + start_nonce) in
  let* () = aux ~start ~last_nonce ~nonce:start_nonce in
  last_confirmation

let spam_with_account (type f) ~(chain_family : f L2_types.chain_family) ~cctxt
    ~txs_per_salvo ~token ~infos ~gas_limit ~(branch : Block_hash.t option ref)
    ~retry_attempt ~ic_data ~(peers : f Account.address list ref)
    ~fresh_dst_probability (account : f Account.t) =
  let open Lwt_syntax in
  match chain_family with
  | L2_types.EVM ->
      let data, fixed_to =
        match token with
        | `Native data -> (Option.map Efunc_core.Private.b data, None)
        | `ERC20 contract ->
            let data =
              Efunc_core.Evm.encode
                ~name:"transfer"
                [`address; `uint 256]
                [`address (Account.address account); `int Z.zero]
            in
            let to_ =
              Account.Eth_address Ethereum_types.(Address (Hex contract))
            in
            (Some data, Some to_)
      in
      let rec loop () =
        let to_, fresh_dst =
          match fixed_to with
          | Some to_ -> (to_, false)
          | None ->
              pick_target
                ~chain_family
                ~self:account.address
                ~peers
                ~fresh_dst_probability
        in
        let transfer_amount =
          match fixed_to with Some _ -> Z.zero | None -> Z.one
        in
        let* () =
          salvo
            ~chain_family
            ~txs_per_salvo
            ~infos
            ~gas_limit
            ~branch:!branch
            ~ic_data
            ~transfer_amount
            ~fresh_dst
            retry_attempt
            account
            data
            to_
        in
        loop ()
      in
      let Ethereum_types.(Address (Hex hex_address)) =
        Account.address_et account
      in
      let task_name = Format.sprintf "%s spammer" hex_address in
      let () = Misc.background_task ~name:task_name @@ fun () -> loop () in
      return_unit
  | L2_types.Michelson ->
      let data = None in
      let do_standalone_reveal () =
        let branch_hash = require_branch_exn !branch in
        let* () =
          Misc.unwrap_error_monad @@ fun () ->
          send_standalone_reveal
            ~infos
            ~branch_hash
            ~account
            ~label:"spam_with_account: standalone reveal"
        in
        Lwt.return_unit
      in
      let rec loop () =
        let to_, fresh_dst =
          pick_target
            ~chain_family
            ~self:account.address
            ~peers
            ~fresh_dst_probability
        in
        let transfer_amount = Z.one in
        let* () =
          salvo
            ~chain_family
            ~txs_per_salvo
            ~infos
            ~gas_limit
            ~branch:!branch
            ~ic_data
            ~transfer_amount
            ~fresh_dst
            retry_attempt
            account
            data
            to_
        in
        loop ()
      in
      let task_name = Format.asprintf "%a spammer" Account.pp_pkh account in
      let () =
        Misc.background_task ~name:task_name @@ fun () ->
        (* If unrevealed, wait for the prevalidator state to reflect the
           funding transaction, then send a standalone Single(Reveal) and
           wait for it to be confirmed + state refresh before starting
           normal spam. *)
        let* () =
          if not account.Account.revealed then
            (* Poll the balance until the funding transfer is applied in
               the prevalidator, then send the standalone reveal. The
               counter cannot be used as a probe: Tezlink answers 0 for a
               not-yet-allocated implicit account. *)
            let (Account.Mich_address pkh) = account.Account.address in
            let max_poll_attempts = 150 in
            let rec poll_account_funded attempt =
              if attempt >= max_poll_attempts then
                Lwt.fail_with
                  (Format.asprintf
                     "poll_account_funded: account %a not funded after %d \
                      attempts"
                     Account.pp_pkh
                     account
                     max_poll_attempts)
              else
                let* () = Lwt_unix.sleep 0.2 in
                let* balance = Account.fetch_balance ~cctxt pkh in
                match balance with
                | Ok balance when Z.gt balance Z.zero -> Lwt.return_unit
                | Ok _ | Error _ -> poll_account_funded (attempt + 1)
            in
            let* () = poll_account_funded 0 in
            do_standalone_reveal ()
          else return_unit
        in
        loop ()
      in
      return_unit

let rec get_transaction_receipt rpc_endpoint txn_hash =
  let open Lwt_result_syntax in
  let* receipt_opt =
    Batch.call
      (module Rpc_encodings.Get_transaction_receipt)
      ~keep_alive:true
      ~timeout:Network_info.timeout
      ~evm_node_endpoint:rpc_endpoint
      txn_hash
  in
  match receipt_opt with
  | Some receipt -> return receipt
  | None ->
      let*! () = Lwt_unix.sleep 0.1 in
      get_transaction_receipt rpc_endpoint txn_hash

let wait_for_receipt (type f) ~cctxt ~(chain_family : f L2_types.chain_family)
    ~rpc_endpoint ?branch ?(to_ : f Account.address option) ?(value = Z.zero)
    ?data ?nonce ~gas_limit ~infos ~(from : f Account.t) () :
    (f receipt, tztrace) result Lwt.t =
  match chain_family with
  | L2_types.EVM ->
      let open Lwt_result_syntax in
      let res, waiter = Lwt.task () in
      let to_ =
        match to_ with
        | Some (Account.Eth_address Ethereum_types.(Address (Hex address))) ->
            Some (Efunc_core.Types.a address)
        | None -> None
      in
      let* raw_tx, transaction_object =
        Craft.eth_transfer_with_obj_exn
          ?nonce
          ~infos
          ~from
          ?to_
          ~gas_limit
          ~value
          ?data
          ()
      in
      let txn_hash = Transaction_object.hash transaction_object in
      let fees = Z.(gas_limit * infos.Network_info.base_fee_per_gas) in
      let callback status =
        let open Lwt_syntax in
        match status with
        | `Refused ->
            Lwt.wakeup waiter
            @@ Result_syntax.tzfail
                 (error_of_fmt
                    "Could not get the transaction receipt: transaction was \
                     refused]") ;
            return_unit
        | `Dropped ->
            Lwt.wakeup waiter
            @@ Result_syntax.tzfail
                 (error_of_fmt
                    "Could not get the transaction receipt: transaction was \
                     dropped]") ;
            return_unit
        | `Accepted -> return_unit
        | `Confirmed ->
            Account.debit from Z.(value + fees) ;
            Account.increment_nonce from ;
            let* result = get_transaction_receipt rpc_endpoint txn_hash in
            Lwt.wakeup waiter
            @@ Result.map (fun receipt -> Evm_receipt receipt) result ;
            return_unit
      in
      let next_nonce = Ethereum_types.quantity_of_z from.nonce in
      let* add_res =
        Tx_queue.add
          ~callback
          ~next_nonce
          (Tx_queue_types.Evm transaction_object)
          ~raw_tx
      in
      let* () =
        match add_res with
        | Ok (_ : Ethereum_types.hash) -> return_unit
        | Error e ->
            Lwt.fail_with
            @@ Format.asprintf "Error adding to the tx_queue: %s" e
      in
      res
  | L2_types.Michelson ->
      let open Lwt_result_syntax in
      let res, waiter = Lwt.task () in
      let to_ = Option.map (fun (Account.Mich_address pkh) -> pkh) to_ in
      let*? branch = require_branch branch in
      let* raw_tx, transaction_object, tx_hash, fee, has_reveal =
        craft_michelson_transfer
          ?to_
          ~branch
          ~gas_limit
          ~value
          ~fresh_dst:false
          ~infos
          from
      in
      let mark_revealed () =
        if has_reveal && not from.revealed then Account.mark_revealed from
      in
      let*! () =
        Floodgate_events.michelson_tx_prepared from tx_hash gas_limit branch
      in
      let callback status =
        let open Lwt_syntax in
        match status with
        | `Refused ->
            Lwt.wakeup waiter
            @@ Result_syntax.tzfail
                 (error_of_fmt
                    "Could not get the transaction receipt: transaction was \
                     refused") ;
            return_unit
        | `Dropped ->
            Lwt.wakeup waiter
            @@ Result_syntax.tzfail
                 (error_of_fmt
                    "Could not get the transaction receipt: transaction was \
                     dropped") ;
            return_unit
        | `Accepted ->
            let* () = Floodgate_events.transaction_accepted from tx_hash in
            return_unit
        | `Confirmed ->
            mark_revealed () ;
            Account.increment_nonce from ;
            if has_reveal then Account.increment_nonce from ;
            let* receipt_result = get_michelson_receipt ~cctxt ~tx_hash in
            (match receipt_result with
            | Ok receipt ->
                let fees =
                  Evm_node_lib_dev_tezlink.Tezos_types.Tez.to_mutez_z fee
                in
                Account.debit from Z.(value + fees) ;
                Lwt.wakeup waiter (Ok (Michelson_receipt receipt))
            | Error err -> Lwt.wakeup waiter (Error err)) ;
            return_unit
      in
      let next_nonce = Ethereum_types.quantity_of_z (Z.succ from.nonce) in
      let* add_res =
        Tx_queue.add
          ~callback
          ~next_nonce
          (Tx_queue_types.Michelson transaction_object)
          ~raw_tx
      in
      let* () =
        match add_res with
        | Ok (_ : Ethereum_types.hash) -> return_unit
        | Error e ->
            Lwt.fail_with
            @@ Format.asprintf "Error adding to the tx_queue: %s" e
      in
      res

let fund_fresh_account (type f) ~(chain_family : f L2_types.chain_family)
    ~branch_ref ~infos ~relay_endpoint ~initial_balance ~gas_limit
    (controller : f Account.t) =
  let open Lwt_result_syntax in
  let node = Account.fresh chain_family in
  let* () =
    send_transaction_and_wait
      ~chain_family
      ~branch:!branch_ref
      ~infos
      ~gas_limit
      ~from:controller
      ~to_:node.address
      ~value:initial_balance
      ~fresh_dst:true
      ()
  in
  Account.credit node initial_balance ;
  match node.address with
  | Mich_address _ ->
      let _ =
        Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
            let open Lwt_syntax in
            match michelson_fee ~gas_limit infos with
            | Error _ -> return_unit
            | Ok fee -> (
                let fee_mutez =
                  Evm_node_lib_dev_tezlink.Tezos_types.Tez.to_mutez_z fee
                in
                let amount_mutez = Z.(node.balance - fee_mutez) in
                if Z.(leq amount_mutez zero) then return_unit
                else
                  match !branch_ref with
                  | None -> return_unit
                  | Some branch_val ->
                      let (Mich_address controller_pkh) = controller.address in
                      let gas_limit =
                        Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context
                        .Gas
                        .Arith
                        .integral_exn
                          gas_limit
                      in
                      let craft_reimburse ~nonce ~amount_mutez =
                        match
                          Evm_node_lib_dev_tezlink.Tezos_types.Tez.of_mutez_z
                            amount_mutez
                        with
                        | Error _ -> return_none
                        | Ok amount -> (
                            let src = {node with nonce} in
                            let* result =
                              Craft.micheline_transfer_with_obj_exn
                                ~nonce
                                branch_val
                                {
                                  Craft.src;
                                  dst = controller_pkh;
                                  amount;
                                  fee;
                                  gas_limit;
                                  storage_limit = Z.zero;
                                  fresh_dst = false;
                                }
                            in
                            match result with
                            | Ok (hex, _op) -> return_some hex
                            | Error _ -> return_none)
                      in
                      (* Race condition handling: send two transactions with
                     different nonces (current and next) so at least one
                     succeeds even if an in-flight op was accepted but we
                     missed the callback before shutdown. *)
                      let* txn =
                        craft_reimburse ~nonce:Z.(succ node.nonce) ~amount_mutez
                      and* txn' =
                        craft_reimburse
                          ~nonce:Z.(succ (succ node.nonce))
                          ~amount_mutez:Z.(amount_mutez - fee_mutez)
                      in
                      let* _ =
                        match txn with
                        | Some hex ->
                            send_raw_tezlink_operation ~relay_endpoint hex
                        | None -> return (Ok Ethereum_types.(Hash (Hex "")))
                      in
                      let* _ =
                        match txn' with
                        | Some hex ->
                            send_raw_tezlink_operation ~relay_endpoint hex
                        | None -> return (Ok Ethereum_types.(Hash (Hex "")))
                      in
                      let*! () = Floodgate_events.reimbursed_controller node in
                      return_unit))
      in
      return node
  | Eth_address _ ->
      let _ =
        Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
            let open Lwt_syntax in
            let fees = Z.(gas_limit * infos.base_fee_per_gas) in
            (* There is a race condition, here. We can be in a situation where
           a transaction was successfully injected, but we have interrupted the
           program before we can call the callback with [`Accepted].

           To handle this case, we do something _pragmatic_. We will send two
           transactions: the one based on our state, and the one that we should
           inject _if_ we were in the race condition case.

           The claim is: at least one of these transactions will be accepted
           and included. *)
            let* txn =
              Craft.eth_transfer_exn
                ~infos
                ~from:node
                ~gas_limit
                ~to_:(Account.address controller)
                ~value:Z.(node.balance - fees)
                ()
            and* txn' =
              Craft.eth_transfer_exn
                ~nonce:Z.(succ node.nonce)
                ~infos
                ~from:node
                ~gas_limit
                ~to_:(Account.address controller)
                ~value:Z.(node.balance - fees - fees)
                ()
            in
            let* _ = send_raw_transaction ~relay_endpoint txn in
            let* _ = send_raw_transaction ~relay_endpoint txn' in
            let*! () = Floodgate_events.reimbursed_controller node in
            return_unit)
      in
      return node

(* Classic deploy bytecode ERC20 contract.
   You can find an example here : https://testnet.explorer.etherlink.com/address/0xB1Ea698633d57705e93b0E40c1077d46CD6A51d8
   You can also find a list of ERC20 addresses here : https://docs.etherlink.com/building-on-etherlink/tokens/ *)
let deploy_erc20_bin =
  "606060405260408051908101604052600b81527f577261707065642058545a0000000000000000000000000000000000000000006020820152600090805161004b9291602001906100b1565b5060408051908101604052600481527f5758545a00000000000000000000000000000000000000000000000000000000602082015260019080516100939291602001906100b1565b506002805460ff1916601217905534156100ac57600080fd5b61014c565b828054600181600116156101000203166002900490600052602060002090601f016020900481019282601f106100f257805160ff191683800117855561011f565b8280016001018555821561011f579182015b8281111561011f578251825591602001919060010190610104565b5061012b92915061012f565b5090565b61014991905b8082111561012b5760008155600101610135565b90565b6106c28061015b6000396000f3006060604052600436106100ae5763ffffffff7c010000000000000000000000000000000000000000000000000000000060003504166306fdde0381146100b8578063095ea7b31461014257806318160ddd1461017857806323b872dd1461019d5780632e1a7d4d146101c5578063313ce567146101db57806370a082311461020457806395d89b4114610223578063a9059cbb14610236578063d0e30db0146100ae578063dd62ed3e14610258575b6100b661027d565b005b34156100c357600080fd5b6100cb6102d3565b60405160208082528190810183818151815260200191508051906020019080838360005b838110156101075780820151838201526020016100ef565b50505050905090810190601f1680156101345780820380516001836020036101000a031916815260200191505b509250505060405180910390f35b341561014d57600080fd5b610164600160a060020a0360043516602435610371565b604051901515815260200160405180910390f35b341561018357600080fd5b61018b6103dd565b60405190815260200160405180910390f35b34156101a857600080fd5b610164600160a060020a03600435811690602435166044356103eb565b34156101d057600080fd5b6100b6600435610531565b34156101e657600080fd5b6101ee6105df565b60405160ff909116815260200160405180910390f35b341561020f57600080fd5b61018b600160a060020a03600435166105e8565b341561022e57600080fd5b6100cb6105fa565b341561024157600080fd5b610164600160a060020a0360043516602435610665565b341561026357600080fd5b61018b600160a060020a0360043581169060243516610679565b600160a060020a033316600081815260036020526040908190208054349081019091557fe1fffcc4923d04b559f4d29a8bfc6cda04eb5b0d3c460751c2402c5c5cc9109c915190815260200160405180910390a2565b60008054600181600116156101000203166002900480601f0160208091040260200160405190810160405280929190818152602001828054600181600116156101000203166002900480156103695780601f1061033e57610100808354040283529160200191610369565b820191906000526020600020905b81548152906001019060200180831161034c57829003601f168201915b505050505081565b600160a060020a03338116600081815260046020908152604080832094871680845294909152808220859055909291907f8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b9259085905190815260200160405180910390a350600192915050565b600160a060020a0330163190565b600160a060020a0383166000908152600360205260408120548290101561041157600080fd5b33600160a060020a031684600160a060020a03161415801561045b5750600160a060020a038085166000908152600460209081526040808320339094168352929052205460001914155b156104c257600160a060020a03808516600090815260046020908152604080832033909416835292905220548290101561049457600080fd5b600160a060020a03808516600090815260046020908152604080832033909416835292905220805483900390555b600160a060020a038085166000818152600360205260408082208054879003905592861680825290839020805486019055917fddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef9085905190815260200160405180910390a35060019392505050565b600160a060020a0333166000908152600360205260409020548190101561055757600080fd5b600160a060020a033316600081815260036020526040908190208054849003905582156108fc0290839051600060405180830381858888f19350505050151561059f57600080fd5b33600160a060020a03167f7fcf532c15f0a6db0bd6d0e038bea71d30d808c7d98cb3bf7268a95bf5081b658260405190815260200160405180910390a250565b60025460ff1681565b60036020526000908152604090205481565b60018054600181600116156101000203166002900480601f0160208091040260200160405190810160405280929190818152602001828054600181600116156101000203166002900480156103695780601f1061033e57610100808354040283529160200191610369565b60006106723384846103eb565b9392505050565b6004602090815260009283526040808420909152908252902054815600a165627a7a72305820f1bd8063f17f72e77d475b2e912fc19810f4991d4da614f6b8545734890456750029"

let deploy ~cctxt ~chain_family ?nonce ?gas_limit ~rpc_endpoint ~scenario infos
    controller =
  let open Lwt_result_syntax in
  let bin =
    match scenario with `ERC20 -> deploy_erc20_bin | `Custom bin -> bin
  in
  let deploy_data = Efunc_core.Types.b bin in
  let* gas_limit =
    match gas_limit with
    | Some g -> return g
    | None ->
        Network_info.get_gas_limit
          ~rpc_endpoint
          ~base_fee_per_gas:infos.Network_info.base_fee_per_gas
          ~from:(Account.address_et controller)
          ~data:(Ethereum_types.hash_of_string (deploy_data :> string))
          ~value:Z.zero
          ()
  in
  let* receipt =
    wait_for_receipt
      ~cctxt
      ~chain_family
      ?nonce
      ~rpc_endpoint
      ~infos
      ~from:controller
      ~data:deploy_data
      ~gas_limit
      ~value:Z.zero
      ()
  in
  let (Evm_receipt receipt) = receipt in
  let* contract =
    match receipt.contractAddress with
    | Some (Address (Hex address)) -> return address
    | None ->
        failwith
          "Transaction receipt does not contain contract address: %s"
          Data_encoding.Json.(
            to_string (construct Transaction_receipt.encoding receipt))
  in
  let*! () = Floodgate_events.deploy_erc20 contract in
  return contract

let prepare_scenario (type f) ~(chain_family : f L2_types.chain_family) ~cctxt
    ~rpc_endpoint ~scenario infos ~dummy_data_size (controller : f Account.t) =
  let open Lwt_result_syntax in
  match controller.address with
  | Eth_address _ -> (
      let controller = (controller : L2_types.evm_chain_family Account.t) in
      match scenario with
      | `XTZ ->
          let data =
            Option.map
              (fun size ->
                let dummy_bytes = Bytes.create size in
                Hex.show (Hex.of_bytes dummy_bytes))
              dummy_data_size
          in
          let* gas_limit =
            Network_info.get_gas_limit
              ~rpc_endpoint
              ~base_fee_per_gas:infos.Network_info.base_fee_per_gas
              ~to_:(Account.address_et controller)
              ?data:(Option.map Ethereum_types.hash_of_string data)
              ()
          in
          return (`Native data, gas_limit)
      | `ERC20 ->
          let* contract =
            deploy
              ~chain_family
              ~cctxt
              ~rpc_endpoint
              ~scenario:`ERC20
              infos
              controller
          in
          let data =
            Efunc_core.Evm.encode
              ~name:"transfer"
              [`address; `uint 256]
              [`address (Account.address controller); `int Z.zero]
          in
          let data = Ethereum_types.hash_of_string (data :> string) in
          let* gas_limit =
            Network_info.get_gas_limit
              ~rpc_endpoint
              ~base_fee_per_gas:infos.Network_info.base_fee_per_gas
              ~from:(Account.address_et controller)
              ~to_:(Address (Hex contract))
              ~data
              ~value:Z.zero
              ()
          in
          return (`ERC20 contract, gas_limit))
  | Mich_address _ -> (
      match scenario with
      | `XTZ -> return (`Native None, michelson_gas_limit)
      | `ERC20 ->
          failwith "ERC20 scenario with Michelson controller is not supported")

let lwt_stream_iter_es f stream =
  let open Lwt_result_syntax in
  let rec loop () =
    let*! elt = Lwt_stream.get stream in
    match elt with
    | None -> return_unit
    | Some elt ->
        let* () = f elt in
        loop ()
  in
  loop ()

let start_new_head_monitor ~ws_uri =
  let open Lwt_result_syntax in
  let ws_client =
    Websocket_client.create
      ~monitoring:{ping_timeout = 60.; ping_interval = 10.}
      ~keep_alive:false
      Media_type.json
      ws_uri
  in
  let* () = Websocket_client.connect ws_client in
  let* heads_subscription = Websocket_client.subscribe_newHeads ws_client in
  lwt_stream_iter_es
    (fun head ->
      let*? block = head in
      let*! () =
        Floodgate_events.received_blueprint block.Ethereum_types.number
      in
      match block.Ethereum_types.transactions with
      | TxHash hashes ->
          Tx_queue.confirm_transactions
            ~clear_pending_queue_after:false
            ~confirmed_txs:(List.to_seq hashes)
      | TxFull _ -> return_unit)
    heads_subscription.stream

let start_new_preconfirmed_receipts ~ic_data ~ws_uri =
  let open Lwt_result_syntax in
  let ws_client =
    Websocket_client.create
      ~monitoring:{ping_timeout = 60.; ping_interval = 10.}
      ~keep_alive:false
      Media_type.json
      ws_uri
  in
  let* () = Websocket_client.connect ws_client in
  let* heads_subscription =
    Websocket_client.subscribe_newPreconfirmedReceipts ws_client
  in
  lwt_stream_iter_es
    (fun receipt ->
      let*? Transaction_receipt.{transactionHash; blockNumber; _} = receipt in
      match ic_data with
      | Some {ic_bench; _} ->
          Stdlib.Hashtbl.add
            ic_bench.preconfirmed
            transactionHash
            {timestamp = Ptime_clock.now (); block_number = blockNumber} ;
          return_unit
      | None -> return_unit)
    heads_subscription.stream

let ic_bench_csv ?ic_data () =
  Option.iter
    (fun {ic_bench; oc} ->
      Stdlib.Hashtbl.iter
        (fun hash sent_t ->
          match
            ( Stdlib.Hashtbl.find_opt ic_bench.included hash,
              Stdlib.Hashtbl.find_opt ic_bench.preconfirmed hash )
          with
          | Some included_t, Some {timestamp = preconf_t; block_number} ->
              let (Qty block_number) = block_number in
              let diff_sent_included =
                Ptime.Span.to_float_s (Ptime.diff included_t sent_t)
              in
              let diff_sent_preconf =
                Ptime.Span.to_float_s (Ptime.diff preconf_t sent_t)
              in
              let diff_included_preconf =
                Ptime.Span.to_float_s (Ptime.diff preconf_t included_t)
              in
              Printf.fprintf
                oc
                "%d|%s|%.6f|%.6f|%.6f\n%!"
                (Z.to_int block_number)
                (Ethereum_types.hash_to_string hash)
                diff_sent_included
                diff_sent_preconf
                diff_included_preconf ;
              Stdlib.Hashtbl.remove ic_bench.sent hash ;
              Stdlib.Hashtbl.remove ic_bench.included hash ;
              Stdlib.Hashtbl.remove ic_bench.preconfirmed hash
          | Some included_t, None ->
              let diff_sent_included =
                Ptime.Span.to_float_s (Ptime.diff included_t sent_t)
              in
              Printf.fprintf
                oc
                "-1|%s|%.6f|0,0|0,0\n%!"
                (Ethereum_types.hash_to_string hash)
                diff_sent_included ;
              Stdlib.Hashtbl.remove ic_bench.sent hash ;
              Stdlib.Hashtbl.remove ic_bench.included hash
          | _ -> ())
        ic_bench.sent)
    ic_data

let start_blueprint_follower (type f) ~(chain_family : f L2_types.chain_family)
    ~cctxt ~relay_endpoint ~rpc_endpoint ~max_lifespan_s ?ic_data () =
  let open Lwt_result_syntax in
  let* next_blueprint_number, time_between_blocks, multichain =
    match chain_family with
    | L2_types.EVM ->
        let* next_blueprint_number =
          Batch.call
            (module Rpc_encodings.Block_number)
            ~keep_alive:true
            ~timeout:Network_info.timeout
            ~evm_node_endpoint:relay_endpoint
            ()
        in
        let* time_between_blocks =
          Evm_services.get_time_between_blocks
            ~fallback:(Time_between_blocks 10.)
            ~evm_node_endpoint:rpc_endpoint
            ~timeout:Network_info.timeout
            ()
        in
        return (next_blueprint_number, time_between_blocks, false)
    | L2_types.Michelson ->
        let chain = `Main in
        let block = `Head 0 in
        let* tez_next_blueprint_number =
          Evm_node_lib_dev_tezlink.Tezlink_imports.Imported_protocol_plugin.RPC
          .current_level
            cctxt
            (chain, block)
        in
        let next_blueprint_number =
          Ethereum_types.quantity_of_z
            (Z.of_int32 @@ Int32.succ
            @@ Evm_node_lib_dev_tezlink.Tezlink_imports.Alpha_context.Raw_level
               .to_int32
                 tez_next_blueprint_number.level)
        in
        let* time_between_blocks =
          Evm_services.get_time_between_blocks
            ~fallback:(Time_between_blocks 6.)
            ~evm_node_endpoint:relay_endpoint
            ~timeout:Network_info.timeout
            ()
        in
        return (next_blueprint_number, time_between_blocks, true)
  in
  (match time_between_blocks with
  | Evm_node_config.Configuration.Time_between_blocks t ->
      if float_of_int max_lifespan_s < t then
        Format.eprintf
          "Warning: tx_queue max_lifespan_s=%d is below \
           time_between_blocks=%.2fs; pending transactions may be dropped \
           before confirmation (consider --max-lifespan >= %d)@."
          max_lifespan_s
          t
          (int_of_float (ceil (t *. 2.)))
  | Evm_node_config.Configuration.Nothing -> ()) ;
  let instant_confirmations = Option.is_some ic_data in
  Blueprints_follower.start
    ~multichain
    ~time_between_blocks
    ~evm_node_endpoint:relay_endpoint
    ~rpc_timeout:Network_info.timeout
    ~next_blueprint_number
    ~instant_confirmations
    ~on_new_blueprint:(fun number blueprint ~expected_block_hash:_ ->
      let*! () = Floodgate_events.received_blueprint number in
      let* () =
        match Blueprint_decoder.transaction_hashes ~chain_family blueprint with
        | Ok hashes ->
            Tx_queue.confirm_transactions
              ~clear_pending_queue_after:false
              ~confirmed_txs:(List.to_seq hashes)
        | Error trace ->
            (* A decode failure here would silently stop all
               confirmations, so surface it rather than dropping it. *)
            Format.eprintf
              "Warning: could not decode a blueprint for auto-confirmation: \
               %a@."
              Error_monad.pp_print_trace
              trace ;
            return_unit
      in
      return
        (`Continue
           Blueprints_follower.{sbl_callbacks_activated = instant_confirmations}))
    ~on_finalized_levels:(fun ~l1_level:_ ~start_l2_level:_ ~end_l2_level:_ ->
      return_unit)
    ~on_next_block_info:(fun _ _ ->
      ic_bench_csv ?ic_data () ;
      return_unit)
    ~on_inclusion:(fun _ hash ->
      match ic_data with
      | Some {ic_bench; _} ->
          Stdlib.Hashtbl.add ic_bench.included hash (Ptime_clock.now ()) ;
          return_unit
      | None -> return_unit)
    ~on_dropped:(fun hash reason ->
      let* () = Tx_queue.dropped_transaction ~dropped_tx:hash ~reason in
      return_unit)
    ()

let init_ic_data ~ic_bench_csv =
  let ic_data =
    {
      ic_bench =
        {
          sent = Stdlib.Hashtbl.create ic_bench_size;
          included = Stdlib.Hashtbl.create ic_bench_size;
          preconfirmed = Stdlib.Hashtbl.create ic_bench_size;
        };
      oc = open_out ic_bench_csv;
    }
  in
  let _callback =
    Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
        Lwt.return (close_out ic_data.oc))
  in
  Printf.fprintf
    ic_data.oc
    "block_number|hash|diff_sent_included|diff_sent_preconfirmed|diff_included_preconfirmed\n" ;
  ic_data

let run (type f)
    ~(chain_family : f Evm_node_lib_dev_encoding.L2_types.chain_family)
    ~(scenario : [< `ERC20 | `XTZ]) ~relay_endpoint ~rpc_endpoint ~ws_endpoint
    ~(controller : f Account.signer) ~max_active_eoa
    ~max_transaction_batch_length ~max_lifespan_s ~spawn_interval ~tick_interval
    ~base_fee_factor ~initial_balance ~txs_per_salvo
    ~elapsed_time_between_report ~dummy_data_size ~retry_attempt
    ~benchmark_instant_confirmations ~fresh_dst_probability =
  let open Lwt_result_syntax in
  let initial_balance =
    match chain_family with
    | Evm_node_lib_dev_encoding.L2_types.EVM -> initial_balance
    | Evm_node_lib_dev_encoding.L2_types.Michelson ->
        (* Ensure fresh accounts get enough funds to sustain spamming.
           Each op costs ~4000 mutez in DA fees; with a minimum of
           100_000_000 mutez (100 tez) an account can send ~25_000 ops. *)
        Z.max
          (michelson_mutez_of_base_units initial_balance)
          (Z.of_int 100_000_000)
  in
  State.dummy_data_size := dummy_data_size ;
  let tx_per_addr_limit = Int64.of_int 999_999 in
  let max_size = 999_999 in
  let ic_data =
    Option.map
      (fun ic_bench_csv -> init_ic_data ~ic_bench_csv)
      benchmark_instant_confirmations
  in
  let benchmark_instant_confirmations_enabled = Option.is_some ic_data in
  let cctxt = make_tezos_cctxt rpc_endpoint in

  let* controller =
    controller_from_signer
      ~rpc_endpoint
      ~min_balance:(xtz_of_int 100)
      cctxt
      controller
  in
  let* infos =
    Network_info.fetch ~chain_family ~cctxt ~rpc_endpoint ~base_fee_factor ()
  in
  let config : Configuration.tx_queue =
    {max_size; max_transaction_batch_length; max_lifespan_s; tx_per_addr_limit}
  in
  let* () =
    Tx_queue.start
      ~config
      ~keep_alive:true
      ~timeout:10.
      ~start_injector_worker:true
      ()
  in
  let*! () = Floodgate_events.is_ready infos.chain_id infos.base_fee_per_gas in

  let* branch =
    match chain_family with
    | Evm_node_lib_dev_encoding.L2_types.EVM -> return (ref None)
    | Evm_node_lib_dev_encoding.L2_types.Michelson ->
        let* branch =
          Tezos_shell_services.Chain_services.Blocks.hash cctxt ()
        in
        return (ref (Some branch))
  in

  (* Periodically refresh the branch (block hash) so that Michelson
     operations are not dropped due to a stale branch.  Operations
     reference a block hash and are rejected when it falls too far
     behind the chain head. *)
  (match chain_family with
  | Evm_node_lib_dev_encoding.L2_types.Michelson ->
      Misc.background_task ~name:"branch_refresher" (fun () ->
          let open Lwt_syntax in
          let rec loop () =
            let* () = Lwt_unix.sleep 50.0 in
            let* result =
              Tezos_shell_services.Chain_services.Blocks.hash cctxt ()
            in
            (match result with
            | Ok new_branch -> branch := Some new_branch
            | Error _ -> ()) ;
            loop ()
          in
          loop ())
  | Evm_node_lib_dev_encoding.L2_types.EVM -> ()) ;

  Misc.background_task ~name:"chain_monitor" (fun () ->
      let blueprint_follower () =
        start_blueprint_follower
          ~chain_family
          ~cctxt
          ~relay_endpoint
          ~rpc_endpoint
          ~max_lifespan_s
          ?ic_data
          ()
      in
      match (chain_family, ws_endpoint) with
      | _, Some ws_uri when benchmark_instant_confirmations_enabled ->
          Lwt.pick
            [
              blueprint_follower ();
              start_new_preconfirmed_receipts ~ic_data ~ws_uri;
            ]
      | Evm_node_lib_dev_encoding.L2_types.EVM, Some ws_uri ->
          start_new_head_monitor ~ws_uri
      (* The newHeads subscription reports EVM transaction hashes, so
         Michelson operations can only be confirmed by the blueprint
         follower. *)
      | Evm_node_lib_dev_encoding.L2_types.Michelson, Some _ | _, None ->
          blueprint_follower ()) ;

  Misc.background_task ~name:"tx_queue_beacon" (fun () ->
      Tx_queue.tx_queue_beacon
        ~evm_node_endpoint:(Tx_queue_types.Rpc relay_endpoint)
        ~tick_interval) ;

  Misc.background_task ~name:"reporter" (fun () ->
      State.report ~elapsed_time:elapsed_time_between_report) ;

  let* token, gas_limit =
    prepare_scenario
      ~chain_family
      ~cctxt
      ~rpc_endpoint
      ~scenario
      ~dummy_data_size
      infos
      controller
  in
  let* simple_gas_limit =
    match chain_family with
    | Evm_node_lib_dev_encoding.L2_types.EVM ->
        Network_info.get_gas_limit
          ~rpc_endpoint
          ~base_fee_per_gas:infos.Network_info.base_fee_per_gas
          ~to_:(Account.address_et controller)
          ()
    | Evm_node_lib_dev_encoding.L2_types.Michelson ->
        (* A simple implicit-to-implicit Michelson transfer consumes
           ~2_169 gas (from kernel test vectors: consumed_milligas =
           2_168_615).  We apply a 2× safety margin.  This allows many
           ops per block: hard_gas_limit_per_block (1_386_666) / 4_400
           ≈ 315 ops. *)
        return (Z.of_int 4_400)
  in
  (* If the controller is unrevealed (Michelson), send a standalone reveal
     before funding accounts.  A Cons(Reveal, Transfer) with gas_limit =
     hard_gas_limit_per_operation would exceed hard_gas_limit_per_block when
     both limits are equal (the default on Tezlink). *)
  let* () =
    match chain_family with
    | Evm_node_lib_dev_encoding.L2_types.Michelson when not controller.revealed
      ->
        let*? branch_hash = require_branch !branch in
        let* () =
          send_standalone_reveal
            ~infos
            ~branch_hash
            ~account:controller
            ~label:"run controller reveal"
        in
        let*! () = Lwt_unix.sleep 1.0 in
        return_unit
    | _ -> return_unit
  in
  let peers = ref [] in
  (* Michelson funding and spam are simple implicit-to-implicit
     transfers; use [simple_gas_limit] so a single operation does not
     consume the entire block gas budget. EVM keeps the scenario
     estimate. *)
  let family_gas_limit =
    match chain_family with
    | Evm_node_lib_dev_encoding.L2_types.EVM -> gas_limit
    | Evm_node_lib_dev_encoding.L2_types.Michelson -> simple_gas_limit
  in
  let* () =
    Seq.ES.iter
      (fun _ ->
        let* () = Lwt_result.ok (Lwt_unix.sleep spawn_interval)
        and* () =
          let* node =
            fund_fresh_account
              ~chain_family
              ~branch_ref:branch
              ~infos
              ~relay_endpoint
              ~initial_balance
              ~gas_limit:family_gas_limit
              controller
          in
          peers := node.address :: !peers ;
          let*! () = Floodgate_events.spam_started node.address in
          Lwt_result.ok
            (spam_with_account
               ~chain_family
               ~cctxt
               ~txs_per_salvo
               ~token
               ~infos
               ~gas_limit:family_gas_limit
               ~branch
               ~retry_attempt
               ~ic_data
               ~peers
               ~fresh_dst_probability
               node)
        in
        return_unit)
      (Seq.ints 0 |> Stdlib.Seq.take max_active_eoa)
  in
  let*! () = Floodgate_events.setup_completed () in
  forever ()
