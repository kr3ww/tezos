open Protocol
open Environment
open Alpha_context

let update_content (type kind) ?counter ?gas_limit ?storage_limit
    (contents : kind Alpha_context.contents) : kind Alpha_context.contents =
  match contents with
  | Preattestation _ | Attestation _ | Preattestations_aggregate _
  | Attestations_aggregate _ | Seed_nonce_revelation _ | Vdf_revelation _
  | Double_consensus_operation_evidence _ | Double_baking_evidence _
  | Dal_entrapment_evidence _ | Activate_account _ | Proposals _ | Ballot _
  | Drain_delegate _ | Failing_noop _ ->
      contents
  | Manager_operation
      {
        source;
        fee;
        counter = op_counter;
        operation;
        gas_limit = op_gas_limit;
        storage_limit = op_storage_limit;
      } ->
      Manager_operation
        {
          source;
          fee;
          counter = Option.value ~default:op_counter counter;
          operation;
          gas_limit = Option.value ~default:op_gas_limit gas_limit;
          storage_limit = Option.value ~default:op_storage_limit storage_limit;
        }

let rec update_content_list :
    type kind.
    ?counter:Manager_counter.t ->
    ?gas_limit:Fixed_point_repr.integral_tag Gas.Arith.t ->
    ?storage_limit:Z.t ->
    kind contents_list ->
    kind contents_list =
 fun ?(counter : Manager_counter.t option) ?gas_limit ?storage_limit contents ->
  match contents with
  | Single content ->
      Single (update_content ?counter ?gas_limit ?storage_limit content)
  | Cons (content, content_list) ->
      let updated_content =
        update_content ?counter ?gas_limit ?storage_limit content
      in
      let updated_content_list =
        update_content_list ?counter ?gas_limit ?storage_limit content_list
      in
      Cons (updated_content, updated_content_list)

let update_operation ?counter ?gas_limit ?storage_limit
    (packed_operation : packed_operation) =
  let {shell; protocol_data = Operation_data unpacked_protocol_data} =
    packed_operation
  in
  let udpated_content =
    update_content_list
      ?counter
      ?gas_limit
      ?storage_limit
      unpacked_protocol_data.contents
  in
  {
    shell;
    protocol_data =
      Operation_data {unpacked_protocol_data with contents = udpated_content};
  }

type limits = {consumed_gas : Gas.Arith.fp; paid_storage_size_diff : Z.t}

let zero =
  {consumed_gas = Gas.fp_of_milligas_int 0; paid_storage_size_diff = Z.zero}

let extract_limits (metadata : Apply_results.packed_operation_metadata) =
  match metadata with
  | Operation_metadata
      {
        contents =
          Single_result
            (Manager_operation_result
              {
                balance_updates = _;
                operation_result;
                internal_operation_results = _;
              });
      } -> (
      match operation_result with
      | Applied succesful_result -> (
          match succesful_result with
          | Reveal_result {consumed_gas : Gas.Arith.fp} ->
              {zero with consumed_gas}
          | Transaction_result successful_transaction_result -> (
              match successful_transaction_result with
              | Transaction_to_contract_result
                  {consumed_gas : Gas.Arith.fp; paid_storage_size_diff : Z.t; _}
              | Transaction_to_zk_rollup_result
                  {consumed_gas : Gas.Arith.fp; paid_storage_size_diff : Z.t; _}
                ->
                  {consumed_gas; paid_storage_size_diff}
              | Transaction_to_sc_rollup_result {consumed_gas : Gas.Arith.fp; _}
                ->
                  {zero with consumed_gas})
          | Origination_result
              {
                lazy_storage_diff : Lazy_storage.diffs option = _;
                balance_updates : Receipt.balance_updates = _;
                originated_contracts : Contract_hash.t list = _;
                consumed_gas : Gas.Arith.fp;
                storage_size : Z.t = _;
                paid_storage_size_diff : Z.t;
              } ->
              {consumed_gas; paid_storage_size_diff}
          | Delegation_result
              {
                consumed_gas : Gas.Arith.fp;
                balance_updates : Receipt.balance_updates = _;
              } ->
              {zero with consumed_gas}
          | Register_global_constant_result
              {
                balance_updates : Receipt.balance_updates = _;
                consumed_gas : Gas.Arith.fp;
                size_of_constant : Z.t;
                global_address : Script_expr_hash.t = _;
              } ->
              {consumed_gas; paid_storage_size_diff = size_of_constant}
          | Set_deposits_limit_result {consumed_gas : Gas.Arith.fp} ->
              {zero with consumed_gas}
          | Increase_paid_storage_result
              {
                balance_updates : Receipt.balance_updates = _;
                consumed_gas : Gas.Arith.fp;
              } ->
              {zero with consumed_gas}
          | Update_consensus_key_result
              {
                kind : Operation_repr.consensus_key_kind = _;
                consumed_gas : Gas.Arith.fp;
              } ->
              {zero with consumed_gas}
          | Transfer_ticket_result
              {
                balance_updates : Receipt.balance_updates = _;
                ticket_receipt : Ticket_receipt.t = _;
                consumed_gas : Gas.Arith.fp;
                paid_storage_size_diff : Z.t;
              } ->
              {consumed_gas; paid_storage_size_diff}
          | Dal_publish_commitment_result
              {slot_header : Dal.Slot.Header.t = _; consumed_gas : Gas.Arith.fp}
            ->
              {zero with consumed_gas}
          | Sc_rollup_originate_result
              {
                balance_updates : Receipt.balance_updates = _;
                address : Sc_rollup.Address.t = _;
                genesis_commitment_hash : Sc_rollup.Commitment.Hash.t = _;
                consumed_gas : Gas.Arith.fp;
                size : Z.t;
              } ->
              {consumed_gas; paid_storage_size_diff = size}
          | Sc_rollup_add_messages_result {consumed_gas : Gas.Arith.fp} ->
              {zero with consumed_gas}
          | Sc_rollup_cement_result
              {
                consumed_gas : Gas.Arith.fp;
                inbox_level : Raw_level.t = _;
                commitment_hash : Sc_rollup.Commitment.Hash.t = _;
              } ->
              {zero with consumed_gas}
          | Sc_rollup_publish_result
              {
                consumed_gas : Gas.Arith.fp;
                staked_hash : Sc_rollup.Commitment.Hash.t = _;
                published_at_level : Raw_level.t = _;
                balance_updates : Receipt.balance_updates = _;
              } ->
              {zero with consumed_gas}
          | Sc_rollup_refute_result
              {
                consumed_gas : Gas.Arith.fp;
                game_status : Sc_rollup.Game.status = _;
                balance_updates : Receipt.balance_updates = _;
              } ->
              {zero with consumed_gas}
          | Sc_rollup_timeout_result
              {
                consumed_gas : Gas.Arith.fp;
                game_status : Sc_rollup.Game.status = _;
                balance_updates : Receipt.balance_updates = _;
              } ->
              {zero with consumed_gas}
          | Sc_rollup_execute_outbox_message_result
              {
                balance_updates : Receipt.balance_updates = _;
                ticket_receipt : Ticket_receipt.t = _;
                whitelist_update : Sc_rollup.Whitelist.update option = _;
                consumed_gas : Gas.Arith.fp;
                paid_storage_size_diff : Z.t;
              } ->
              {consumed_gas; paid_storage_size_diff}
          | Sc_rollup_recover_bond_result
              {
                balance_updates : Receipt.balance_updates = _;
                consumed_gas : Gas.Arith.fp;
              } ->
              {zero with consumed_gas}
          | Zk_rollup_origination_result _ | Zk_rollup_publish_result _
          | Zk_rollup_update_result _ ->
              assert false)
      | _ -> failwith "TODO: op application failed")
  | No_operation_metadata -> assert false

(** apply the operation with max limits and skip signature checks; do
      not support non-manager operations.

      Return an array of all changed limits and a suggested fee if application
      succeed, metadata containing balance updates, consumed gas, application
      success or failure, etc. *)
let prepare_manager_operations rpc_ctxt _params (packed_operation, chain_id) =
  let open Lwt_result_syntax in
  let {Services_registration.context; block_header; _} = rpc_ctxt in
  let oph = Operation.hash_packed packed_operation in
  (* Max possible gas is (max_int -1) (max_int means saturated) *)
  let gas_limit = Gas.Arith.integral_of_int_exn (max_int - 1) in
  (* Hopefully max_int is an high-enough limit *)
  let storage_limit = Z.of_int max_int in
  let op_no_limit =
    update_operation ~gas_limit ~storage_limit packed_operation
  in
  let application_mode =
    Apply.Partial_construction {predecessor_fitness = block_header.fitness}
  in
  let ctxt = context in
  let ctxt = Gas.set_unlimited ctxt in
  let application_state =
    Apply.
      {
        ctxt;
        chain_id;
        mode = application_mode;
        op_count = 0;
        migration_balance_updates = [];
        liquidity_baking_toggle_ema =
          Per_block_votes.Liquidity_baking_toggle_EMA.zero;
        adaptive_issuance_vote_ema =
          Per_block_votes.Adaptive_issuance_launch_EMA.zero;
        adaptive_issuance_launch_cycle = None;
        implicit_operations_results = [];
      }
  in
  let* _ctxt, op_metadata =
    Apply.apply_operation application_state oph packed_operation
  in

  let validity_state = Validate.begin_no_predecessor_info context chain_id in
  let* _validate_operation_state =
    Validate.validate_operation
      ~check_signature:false
      validity_state
      oph
      packed_operation
  in
  let application_mode =
    Apply.Partial_construction {predecessor_fitness = block_header.fitness}
  in
  let application_state =
    Apply.
      {
        ctxt = context;
        chain_id;
        mode = application_mode;
        op_count = 0;
        migration_balance_updates = [];
        liquidity_baking_toggle_ema =
          Per_block_votes.Liquidity_baking_toggle_EMA.zero;
        adaptive_issuance_vote_ema =
          Per_block_votes.Adaptive_issuance_launch_EMA.zero;
        adaptive_issuance_launch_cycle = None;
        implicit_operations_results = [];
      }
  in
  let* _ctxt, op_metadata =
    Apply.apply_operation application_state oph packed_operation
  in
  return (packed_operation.protocol_data, op_metadata)
