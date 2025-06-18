open Protocol
open Environment
open Alpha_context

let update_content (type kind) (contents : kind Alpha_context.contents) ?counter
    ?gas_limit ?storage_limit () : kind Alpha_context.contents =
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
    kind contents_list ->
    ?counter:Manager_counter.t ->
    ?gas_limit:Fixed_point_repr.integral_tag Gas.Arith.t ->
    ?storage_limit:Z.t ->
    unit ->
    kind contents_list =
 fun contents ?(counter : Manager_counter.t option) ?gas_limit ?storage_limit () ->
  match contents with
  | Single content ->
      Single (update_content content ?counter ?gas_limit ?storage_limit ())
  | Cons (content, content_list) ->
      let updated_content =
        update_content content ?counter ?gas_limit ?storage_limit ()
      in
      let updated_content_list =
        update_content_list content_list ?counter ?gas_limit ?storage_limit ()
      in
      Cons (updated_content, updated_content_list)

let update_operation (packed_operation : packed_operation) =
  let {shell; protocol_data = Operation_data unpacked_protocol_data} =
    packed_operation
  in
  let udpated_content =
    update_content_list unpacked_protocol_data.contents ()
  in
  {
    shell;
    protocol_data =
      Operation_data {unpacked_protocol_data with contents = udpated_content};
  }
