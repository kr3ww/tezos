(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(* Protocol client for the DAL node's injector (see {!Dal_injector}). It knows
   how to forge, simulate, sign and read the status of the
   [Dal_publish_commitment] manager operation for this protocol.

   The bulk of this module is a specialization, to the single DAL publication
   operation, of the smart-rollup node's injector protocol client
   ([sc_rollup_injector.ml]). *)

open Protocol
open Alpha_context
open Injector_common
open Injector_sigs
module Block_cache =
  Aches_lwt.Lache.Make_result
    (Aches.Rache.Transfer (Aches.Rache.LRU) (Block_hash))

let injector_operation_to_manager (op : Dal_injector.Operation.t) :
    packed_manager_operation =
  let {Dal_injector.Operation.slot_index; commitment; commitment_proof} = op in
  (* We do not have access to [number_of_slots] here, but only need a valid
     bound to rebuild the (untouched) slot index: [slot_index + 1] guarantees
     [slot_index] is in range. *)
  let number_of_slots = slot_index + 1 in
  let slot_index =
    Dal.Slot_index.of_int ~number_of_slots slot_index
    |> WithExceptions.Result.get_ok ~loc:__LOC__
  in
  Manager (Dal_publish_commitment {slot_index; commitment; commitment_proof})

module Proto_client = struct
  open Protocol_client_context

  type operation = Dal_injector.Operation.t

  type state = Dal_injector.state

  type unsigned_operation =
    Tezos_base.Operation.shell_header * packed_contents_list

  let max_operation_data_length = Constants.max_operation_data_length

  let manager_pass = Operation_repr.manager_pass

  let manager_operation_size (Manager operation) =
    let contents =
      Manager_operation
        {
          source = Protocol.Implicit_account_repr.zero;
          operation;
          fee = Tez.zero;
          counter = Manager_counter.Internal_for_tests.of_int 0;
          gas_limit = Gas.Arith.zero;
          storage_limit = Z.zero;
        }
    in
    Data_encoding.Binary.length Operation.contents_encoding (Contents contents)

  let operation_size op =
    manager_operation_size (injector_operation_to_manager op)

  (* Upper bound (in practice) of the overhead added to a manager operation
     (source, fees, limits, counters). Only used to pre-select operations from
     the injector queue as a candidate batch. *)
  let operation_size_overhead =
    let dummy_operation =
      Reveal
        {
          public_key =
            Signature.Public_key.of_b58check_exn
              "edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav";
          proof = None;
        }
    in
    let dummy_contents =
      Manager_operation
        {
          source = Protocol.Implicit_account_repr.zero;
          operation = dummy_operation;
          fee = Tez.of_mutez_exn 3_000_000L;
          counter = Manager_counter.Internal_for_tests.of_int 500_000;
          gas_limit = Gas.Arith.integral_of_int_exn 500_000;
          storage_limit = Z.of_int 500_000;
        }
    in
    let dummy_size =
      Data_encoding.Binary.length
        Operation.contents_encoding
        (Contents dummy_contents)
    in
    dummy_size - manager_operation_size (Manager dummy_operation)

  let manager_operation_result_status (type kind)
      (op_result : kind Apply_results.manager_operation_result) :
      operation_status =
    match op_result with
    | Applied _ -> Successful
    | Backtracked (_, None) -> Unsuccessful Backtracked
    | Skipped _ -> Unsuccessful Skipped
    | Backtracked (_, Some err) (* Backtracked because internal op failed *)
    | Failed (_, err) ->
        Unsuccessful (Failed (Environment.wrap_tztrace err))

  let operation_result_status (type kind)
      (op_result : kind Apply_results.contents_result) : operation_status =
    match op_result with
    | Manager_operation_result {operation_result; _} ->
        manager_operation_result_status operation_result
    | _ ->
        (* The injector only ever submits [Dal_publish_commitment] manager
           operations, so no other result is expected. *)
        Successful

  let operation_contents_status (type kind)
      (contents : kind Apply_results.contents_result_list) ~index :
      operation_status tzresult =
    let rec rec_status : type kind.
        int -> kind Apply_results.contents_result_list -> _ =
     fun n -> function
       | Apply_results.Single_result _ when n <> 0 ->
           error_with "No operation with index %d" index
       | Single_result result -> Ok (operation_result_status result)
       | Cons_result (result, _rest) when n = 0 ->
           Ok (operation_result_status result)
       | Cons_result (_result, rest) -> rec_status (n - 1) rest
    in
    rec_status index contents

  let operation_status_of_receipt (operation : Protocol.operation_receipt)
      ~index : operation_status tzresult =
    match (operation : _) with
    | No_operation_metadata ->
        error_with "Cannot find operation status because metadata is missing"
    | Operation_metadata {contents} -> operation_contents_status contents ~index

  let get_block_operations =
    let ops_cache = Block_cache.create 32 in
    fun cctxt block_hash ->
      Block_cache.bind_or_put
        ops_cache
        block_hash
        (fun block_hash ->
          let open Lwt_result_syntax in
          let+ operations =
            Alpha_block_services.Operations.operations_in_pass
              cctxt
              ~chain:cctxt#chain
              ~block:(`Hash (block_hash, 0))
              ~metadata:`Always
              manager_pass
          in
          List.fold_left
            (fun acc (op : Alpha_block_services.operation) ->
              Operation_hash.Map.add op.hash op acc)
            Operation_hash.Map.empty
            operations)
        Lwt.return

  let operation_status {Dal_injector.cctxt; _} block_hash operation_hash ~index
      =
    let open Lwt_result_syntax in
    let cctxt = new wrap_full cctxt in
    let* operations = get_block_operations cctxt block_hash in
    match Operation_hash.Map.find_opt operation_hash operations with
    | None -> return_none
    | Some operation -> (
        match operation.receipt with
        | Empty ->
            failwith "Cannot find operation status because metadata is empty"
        | Too_large ->
            failwith
              "Cannot find operation status because metadata is too large"
        | Receipt receipt ->
            let*? status = operation_status_of_receipt receipt ~index in
            return_some status)

  let dummy_sk_uri =
    WithExceptions.Result.get_ok ~loc:__LOC__
    @@ Tezos_signer_backends.Unencrypted.make_sk
    @@ Tezos_crypto.Signature.Secret_key.of_b58check_exn
         "edsk3UqeiQWXX7NFEY1wUs6J1t2ez5aQ3hEWdqX5Jr5edZiGLW8nZr"

  let trace_exceeds_quota trace =
    TzTrace.fold
      (fun exceeds -> function
        | Environment.Ecoproto_error
            (Gas.Block_quota_exceeded | Gas.Operation_quota_exceeded) ->
            true
        | _ -> exceeds)
      false
      trace

  let simulate_operations cctxt ~force ~source ~src_pk ~successor_level
      ~fee_parameter ?safety_guard operations =
    let open Lwt_result_syntax in
    let fee_parameter : Injection.fee_parameter =
      {
        minimal_fees = Tez.of_mutez_exn fee_parameter.minimal_fees.mutez;
        minimal_nanotez_per_byte = Some fee_parameter.minimal_nanotez_per_byte;
        minimal_nanotez_per_gas_unit =
          Some fee_parameter.minimal_nanotez_per_gas_unit;
        force_low_fee = fee_parameter.force_low_fee;
        fee_cap = Tez.of_mutez_exn fee_parameter.fee_cap.mutez;
        burn_cap = Tez.of_mutez_exn fee_parameter.burn_cap.mutez;
      }
    in
    let open Annotated_manager_operation in
    let annotated_operations =
      List.map
        (fun operation ->
          let (Manager operation) = injector_operation_to_manager operation in
          Annotated_manager_operation
            (Injection.prepare_manager_operation
               ~fee:Limit.unknown
               ~gas_limit:Limit.unknown
               ~storage_limit:Limit.unknown
               operation))
        operations
    in
    let (Manager_list annot_op) =
      Annotated_manager_operation.manager_of_list annotated_operations
    in
    let cctxt = new wrap_full (cctxt :> Client_context.full) in
    let safety_guard = Option.map Gas.Arith.integral_of_int_exn safety_guard in
    let*! simulation_result =
      let*? source = Signature.Of_V_latest.get_public_key_hash source in
      let*? src_pk = Signature.Of_V_latest.get_public_key src_pk in
      Injection.inject_manager_operation
        cctxt
        ~simulation:true
        ~force
        ~chain:cctxt#chain
        ~block:(`Head 0)
        ~source:(Protocol.Implicit_account_repr.Forbidden.of_pkh source)
        ~src_pk
        ~src_sk:dummy_sk_uri
        ~successor_level
        ~fee:Limit.unknown
        ~gas_limit:Limit.unknown
        ~storage_limit:Limit.unknown
        ?safety_guard
        ~fee_parameter
        annot_op
    in
    match simulation_result with
    | Error trace when trace_exceeds_quota trace -> fail (`Exceeds_quotas trace)
    | Error trace -> fail (`TzError trace)
    | Ok (_oph, packed_op, _contents, results) -> (
        let nb_ops = List.length operations in
        let results = Apply_results.to_list (Contents_result_list results) in
        (* [packed_op] can have a reveal operation added automatically. *)
        let start_index = List.length results - nb_ops in
        let operations_statuses =
          List.fold_left_i
            (fun index_in_batch acc (Apply_results.Contents_result result) ->
              if index_in_batch < start_index then acc
              else
                {index_in_batch; status = operation_result_status result} :: acc)
            []
            results
          |> List.rev
        in
        let several_operations =
          match operations with _ :: _ :: _ -> true | _ -> false
        in
        let gas_exhausted_trace =
          if force && several_operations then
            List.find_map
              (fun {status; _} ->
                match status with
                | Unsuccessful (Failed trace) when trace_exceeds_quota trace ->
                    Some trace
                | _ -> None)
              operations_statuses
          else None
        in
        match gas_exhausted_trace with
        | Some trace -> fail (`Exceeds_quotas trace)
        | None ->
            let unsigned_operation =
              let {
                shell;
                protocol_data = Operation_data {contents; signature = _};
              } =
                packed_op
              in
              (shell, Contents_list contents)
            in
            return {operations_statuses; unsigned_operation})

  let sign_operation cctxt src_sk
      ((shell, Contents_list contents) as unsigned_op) =
    let open Lwt_result_syntax in
    let unsigned_bytes =
      Data_encoding.Binary.to_bytes_exn Operation.unsigned_encoding unsigned_op
    in
    let cctxt = new wrap_full (cctxt :> Client_context.full) in
    let+ signature =
      Client_keys.sign
        cctxt
        ~watermark:Signature.Generic_operation
        src_sk
        unsigned_bytes
    in
    let op : packed_operation =
      {
        shell;
        protocol_data = Operation_data {contents; signature = Some signature};
      }
    in
    Data_encoding.Binary.to_bytes_exn Operation.encoding op

  let time_until_next_block
      {Dal_injector.minimal_block_delay; delay_increment_per_round; _}
      (header : Tezos_base.Block_header.shell_header option) =
    let open Result_syntax in
    match header with
    | None -> minimal_block_delay |> Int64.to_int |> Ptime.Span.of_int_s
    | Some header ->
        let minimal_block_delay = Period.of_seconds_exn minimal_block_delay in
        let delay_increment_per_round =
          Period.of_seconds_exn delay_increment_per_round
        in
        let next_level_timestamp =
          let* durations =
            Round.Durations.create
              ~first_round_duration:minimal_block_delay
              ~delay_increment_per_round
          in
          let* predecessor_round = Fitness.round_from_raw header.fitness in
          Round.timestamp_of_round
            durations
            ~predecessor_timestamp:header.timestamp
            ~predecessor_round
            ~round:Round.zero
        in
        let next_level_timestamp =
          Result.value
            next_level_timestamp
            ~default:
              (WithExceptions.Result.get_ok
                 ~loc:__LOC__
                 Timestamp.(header.timestamp +? minimal_block_delay))
        in
        Ptime.diff
          (Time.System.of_protocol_exn next_level_timestamp)
          (Time.System.now ())

  module Mempool_defaults = struct
    let minimal_fees_mutez = 100L

    let minimal_nanotez_per_gas_unit = Q.of_int 100

    let minimal_nanotez_per_byte = Q.of_int 1000
  end

  (* Ensure the configured fee parameter clears the default mempool thresholds,
     otherwise the publications would not be propagated. *)
  let checks {Dal_injector.fee_parameter; _} =
    let open Result_syntax in
    let check name compare to_string mempool_default value =
      if compare mempool_default value > 0 then
        error_with
          "Bad configuration fee_parameter.%s for the DAL injector. It must be \
           at least %s for the operations to be propagated."
          name
          (to_string mempool_default)
      else Ok ()
    in
    let+ () =
      check
        "minimal_fees"
        Int64.compare
        Int64.to_string
        Mempool_defaults.minimal_fees_mutez
        fee_parameter.minimal_fees.mutez
    and+ () =
      check
        "minimal_nanotez_per_byte"
        Q.compare
        Q.to_string
        Mempool_defaults.minimal_nanotez_per_byte
        fee_parameter.minimal_nanotez_per_byte
    and+ () =
      check
        "minimal_nanotez_per_gas_unit"
        Q.compare
        Q.to_string
        Mempool_defaults.minimal_nanotez_per_gas_unit
        fee_parameter.minimal_nanotez_per_gas_unit
    in
    ()

  let get_balance_mutez cctxt ?block pkh =
    let open Lwt_result_syntax in
    let block = match block with Some b -> `Hash (b, 0) | None -> `Head 0 in
    let cctxt = new wrap_full (cctxt :> Client_context.full) in
    let*? pkh = Signature.Of_V_latest.get_public_key_hash pkh in
    let+ balance =
      Plugin.Alpha_services.Contract.balance
        cctxt
        (cctxt#chain, block)
        (Implicit (Protocol.Implicit_account_repr.Forbidden.of_pkh pkh))
    in
    Protocol.Alpha_context.Tez.to_mutez balance
end

let () = Dal_injector.register_proto_client Protocol.hash (module Proto_client)
