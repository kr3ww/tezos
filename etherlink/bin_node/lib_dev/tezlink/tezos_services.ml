(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Tezlink_imports

type level = Tezos_types.level

module Voting_period = struct
  type t = {
    index : int32;
    kind : Imported_protocol.Alpha_context.Voting_period.kind;
    start_position : int32;
  }

  let encoding =
    let open Data_encoding in
    conv
      (fun {index; kind; start_position} -> (index, kind, start_position))
      (fun (index, kind, start_position) -> {index; kind; start_position})
      (obj3
         (req
            "index"
            ~description:
              "The voting period's index. Starts at 0 with the first block of \
               the Alpha family of protocols."
            int32)
         (req
            ~description:
              "One of the several kinds of periods in the voting procedure."
            "kind"
            Imported_protocol.Alpha_context.Voting_period.kind_encoding)
         (req
            ~description:
              "The relative position of the first level of the period with \
               respect to the first level of the Alpha family of protocols."
            "start_position"
            int32))

  let convert =
    Tezos_types.convert_using_serialization
      ~name:"voting_period_info"
      ~src:encoding
      ~dst:Imported_protocol.Alpha_context.Voting_period.encoding
end

(* Provides mock values necessary for constructing L1 types that contain fields
    that are either irrelevant to the L2 or are not yet supported. *)
module Mock = struct
  let proto_level = 1

  let validation_passes = 4

  (* TODO #7866
     When blocks are populated, this mock value will be unnecessary,
     being replaced by actual data. *)
  let operations_hash =
    Operation_list_list_hash.of_bytes_exn (Bytes.make 32 '\000')

  let fitness = [Bytes.make 32 '\255']

  (* TODO #7866
     When blocks are populated, this mock value will be unnecessary,
     being replaced by actual data. *)
  let context = Context_hash.of_bytes_exn (Bytes.make 32 '\255')

  let contents : Imported_protocol.Block_header_repr.contents =
    {
      payload_hash = Imported_protocol.Block_payload_hash.zero;
      payload_round = Imported_protocol.Round_repr.zero;
      seed_nonce_hash = None;
      proof_of_work_nonce =
        Bytes.make
          Imported_protocol.Constants_repr.proof_of_work_nonce_size
          '\000';
      per_block_votes =
        {
          liquidity_baking_vote = Per_block_vote_pass;
          adaptive_issuance_vote = Per_block_vote_pass;
        };
    }

  let signature : Imported_protocol.Alpha_context.signature =
    Unknown (Bytes.make Tezos_crypto.Signature.Ed25519.size '\000')

  let bootstrap_account =
    let public_key_internal =
      let pk_opt =
        Tezos_crypto.Signature.Ed25519.Public_key.of_bytes_without_validation
          (Bytes.make 32 '\000')
      in
      match pk_opt with None -> Stdlib.failwith "" | Some pk -> pk
    in

    let public_key : Imported_protocol.Alpha_context.public_key =
      Ed25519 public_key_internal
    in
    let public_key_hash : Imported_protocol.Alpha_context.public_key_hash =
      Ed25519
        (Tezos_crypto.Signature.Ed25519.Public_key.hash public_key_internal)
    in
    Imported_protocol_parameters.Default_parameters.make_bootstrap_account
      ( public_key_hash,
        public_key,
        Alpha_context.Tez.of_mutez_exn 200000000000L,
        None,
        None )

  let protocol_data : Imported_protocol.Block_header_repr.protocol_data =
    {contents; signature}

  module Operation_metadata = struct
    open Imported_protocol.Apply_results
    open Alpha_context

    type error += Unsupported_operation_kind of string

    let () =
      register_error_kind
        `Permanent
        ~id:"evm_node.dev.tezlink.unsupported_operation_kind"
        ~title:"Unsupported operation kind"
        ~description:
          "In a RPC call, an operation of unsupported kind was given."
        ~pp:(fun ppf s -> Format.fprintf ppf "Unsupported operation kind: %s" s)
        Data_encoding.(obj1 (req "message" string))
        (function
          | Unsupported_operation_kind message -> Some message | _ -> None)
        (fun message -> Unsupported_operation_kind message)

    let consumed_gas = Gas.Arith.zero

    let manager_op_result (type kind) (contents : kind manager_operation) :
        kind successful_manager_operation_result tzresult =
      let open Result_syntax in
      match contents with
      | Reveal _ -> return (Reveal_result {consumed_gas})
      | Transaction _ ->
          return
            (Transaction_result
               (Transaction_to_contract_result
                  {
                    storage = None;
                    lazy_storage_diff = None;
                    balance_updates = [];
                    ticket_receipt = [];
                    originated_contracts = [];
                    consumed_gas;
                    storage_size = Z.zero;
                    paid_storage_size_diff = Z.zero;
                    allocated_destination_contract = true;
                  }))
      | _ ->
          tzfail
            (Unsupported_operation_kind
               "only supported kinds are 'reveal' and 'transaction'")

    let contents_result (type kind) (contents : kind contents) :
        kind contents_result tzresult =
      let open Result_syntax in
      match contents with
      | Manager_operation {operation; _} ->
          let* result = manager_op_result operation in
          return
            (Manager_operation_result
               {
                 balance_updates = [];
                 internal_operation_results = [];
                 operation_result = Applied result;
               })
      | _ ->
          tzfail
            (Unsupported_operation_kind "only manager operations are supported")

    let rec contents_list_result :
        type kind. kind contents_list -> kind contents_result_list tzresult =
     fun contents ->
      let open Result_syntax in
      match contents with
      | Single contents ->
          let* result = contents_result contents in
          return (Single_result result)
      | Cons (contents, contents_list) ->
          let* result = contents_result contents in
          let* result_list = contents_list_result contents_list in
          return (Cons_result (result, result_list))

    let operation_metadata (Operation_data op) =
      let open Result_syntax in
      let* contents = contents_list_result op.contents in
      return (Operation_metadata {contents})
  end

  let mock_voting_period =
    Voting_period.
      {
        index = 1221l;
        kind = Alpha_context.Voting_period.Proposal;
        start_position = 13030448l;
      }

  let mock_voting_period_info () =
    let open Result_syntax in
    let* voting_period = Voting_period.convert mock_voting_period in
    let voting_period_info =
      Imported_protocol.Alpha_context.Voting_period.
        {voting_period; position = 513l; remaining = 10_286l}
    in
    return voting_period_info

  let balance_udpdate_proposer
      ~(proposer : Alpha_context.Parameters.bootstrap_account) =
    let open Alpha_context.Receipt in
    let migration =
      item Bootstrap (Debited proposer.amount) Protocol_migration
    in
    let baker = frozen_baker proposer.public_key_hash in
    let deposit =
      item (Deposits baker) (Credited proposer.amount) Protocol_migration
    in
    [migration; deposit]

  let proposer_of_bootstrap
      (bootstrap : Alpha_context.Parameters.bootstrap_account) =
    Imported_protocol.Alpha_context.Consensus_key.
      {
        delegate = bootstrap.public_key_hash;
        consensus_pkh = bootstrap.public_key_hash;
      }

  let consensus_pk_of_bootstrap
      (bootstrap : Alpha_context.Parameters.bootstrap_account) =
    let public_key =
      match bootstrap.public_key with
      | None -> (* Bootstrap account should be revealed *) assert false
      | Some pk -> pk
    in
    Imported_protocol.Raw_context.
      {
        delegate = bootstrap.public_key_hash;
        consensus_pk = public_key;
        consensus_pkh = bootstrap.public_key_hash;
      }

  let block_header_metadata ~level_info :
      Imported_protocol.Apply_results.block_metadata tzresult =
    let open Imported_protocol.Apply_results in
    let open Result_syntax in
    let proposer = proposer_of_bootstrap bootstrap_account in
    let* voting_period_info = mock_voting_period_info () in
    let balance_updates =
      if
        Alpha_context.Raw_level.(
          equal level_info.Alpha_context.Level.level (of_int32_exn 2l))
      then balance_udpdate_proposer ~proposer:bootstrap_account
      else []
    in
    return
      {
        proposer;
        baker = proposer;
        level_info;
        voting_period_info;
        nonce_hash = None;
        consumed_gas = Alpha_context.Gas.Arith.zero;
        deactivated = [];
        balance_updates;
        liquidity_baking_toggle_ema =
          Imported_protocol.Alpha_context.Per_block_votes
          .Liquidity_baking_toggle_EMA
          .zero;
        adaptive_issuance_vote_ema =
          Imported_protocol.Alpha_context.Per_block_votes
          .Adaptive_issuance_launch_EMA
          .zero;
        adaptive_issuance_launch_cycle = None;
        implicit_operations_results = [];
        dal_attestation = Imported_protocol.Alpha_context.Dal.Attestation.empty;
      }

  let zero_block_header_data :
      Tezlink_imports.Zero_protocol.block_header_data tzresult =
    Tezos_types.convert_using_serialization
      ~name:"block_header_data"
      ~dst:Tezlink_imports.Zero_protocol.block_header_data_encoding
      ~src:Data_encoding.empty
      ()

  let genesis_block_header_data :
      Tezlink_imports.Genesis_protocol.block_header_data =
    let rio_parameter =
      `Hex
        "0000105c5c10000004626f6f7473747261705f6163636f756e747300cc01000004300058000000023000370000006564706b75426b6e5732386e5737324b4736526f48745957377031325436474b63376e4162775958356d385764397344564339796176000231000e00000034303030303030303030303030000004310058000000023000370000006564706b747a4e624441556a556b36393757376759673243527542516a79507862456738644c63635959774b534b766b50766a745639000231000e00000034303030303030303030303030000004320058000000023000370000006564706b7554586b4a4447634664356e683656764d7a38706858785533426937683668716779774e466931765a5466514e6e53315256000231000e00000034303030303030303030303030000004330058000000023000370000006564706b754672526f445345624a59677852744c783270733832556461596331577766533973453131796861755a7435446743486255000231000e00000034303030303030303030303030000004340058000000023000370000006564706b76384555554836386a6d6f336637556d3550657a6d66477252463234676e664c70483373564e774a6e5635625643784c326e000231000e0000003430303030303030303030303000000001636f6e73656e7375735f7269676874735f64656c617900000000000000004001626c6f636b735f707265736572766174696f6e5f6379636c657300000000000000f03f0164656c65676174655f706172616d65746572735f61637469766174696f6e5f64656c617900000000000000004001746f6c6572617465645f696e61637469766974795f706572696f6400000000000000004001626c6f636b735f7065725f6379636c6500000000000000204001626c6f636b735f7065725f636f6d6d69746d656e74000000000000001040016e6f6e63655f726576656c6174696f6e5f7468726573686f6c64000000000000001040016379636c65735f7065725f766f74696e675f706572696f6400000000000000204002686172645f6761735f6c696d69745f7065725f6f7065726174696f6e0008000000313034303030300002686172645f6761735f6c696d69745f7065725f626c6f636b000800000031333836363636000270726f6f665f6f665f776f726b5f7468726573686f6c6400140000003436313136383630313834323733383739303300026d696e696d616c5f7374616b65000b0000003630303030303030303000026d696e696d616c5f66726f7a656e5f7374616b65000a00000036303030303030303000027664665f646966666963756c74790006000000353030303000016f726967696e6174696f6e5f73697a650000000000001070400369737375616e63655f77656967687473000a01000002626173655f746f74616c5f6973737565645f7065725f6d696e75746500090000003830303037383132000162616b696e675f7265776172645f66697865645f706f7274696f6e5f77656967687400000000000000b4400162616b696e675f7265776172645f626f6e75735f77656967687400000000000000b44001617474657374696e675f7265776172645f77656967687400000000000000c44001736565645f6e6f6e63655f726576656c6174696f6e5f7469705f77656967687400000000000000f03f017664665f726576656c6174696f6e5f7469705f77656967687400000000000000f03f0164616c5f726577617264735f776569676874000000000000c6a1400002636f73745f7065725f6279746500040000003235300002686172645f73746f726167655f6c696d69745f7065725f6f7065726174696f6e00060000003630303030000171756f72756d5f6d696e000000000000409f400171756f72756d5f6d617800000000000058bb40016d696e5f70726f706f73616c5f71756f72756d000000000000407f40026c69717569646974795f62616b696e675f7375627369647900080000003530303030303000016c69717569646974795f62616b696e675f746f67676c655f656d615f7468726573686f6c64000000000065cdcd41016d61785f6f7065726174696f6e735f74696d655f746f5f6c697665000000000000002040026d696e696d616c5f626c6f636b5f64656c6179000200000031000264656c61795f696e6372656d656e745f7065725f726f756e640002000000310001636f6e73656e7375735f636f6d6d69747465655f73697a6500000000000000704001636f6e73656e7375735f7468726573686f6c645f73697a65000000000000000000036d696e696d616c5f70617274696369706174696f6e5f726174696f002d000000016e756d657261746f720000000000000000400164656e6f6d696e61746f7200000000000000084000016c696d69745f6f665f64656c65676174696f6e5f6f7665725f62616b696e670000000000000033400170657263656e746167655f6f665f66726f7a656e5f6465706f736974735f736c61736865645f7065725f646f75626c655f62616b696e67000000000000407f40016d61785f736c617368696e675f7065725f626c6f636b00000000000088c340036d61785f736c617368696e675f7468726573686f6c64002d000000016e756d657261746f7200000000000000f03f0164656e6f6d696e61746f72000000000000000840000163616368655f7363726970745f73697a65000000000084d797410163616368655f7374616b655f646973747269627574696f6e5f6379636c65730000000000000014400163616368655f73616d706c65725f73746174655f6379636c65730000000000000014400364616c5f706172616d6574726963009301000008666561747572655f656e61626c65000108696e63656e74697665735f656e61626c650001016e756d6265725f6f665f736c6f7473000000000000003040016174746573746174696f6e5f6c6167000000000000002040016174746573746174696f6e5f7468726573686f6c64000000000000805040036d696e696d616c5f70617274696369706174696f6e5f726174696f002b000000026e756d657261746f7200030000003136000264656e6f6d696e61746f7200030000003235000003726577617264735f726174696f002a000000026e756d657261746f72000200000031000264656e6f6d696e61746f720003000000313000000374726170735f6672616374696f6e002c000000026e756d657261746f72000200000031000264656e6f6d696e61746f72000500000032303030000001726564756e64616e63795f666163746f7200000000000000204001706167655f73697a65000000000000feae4001736c6f745f73697a65000000000000fefe40016e756d6265725f6f665f7368617264730000000000000070400008736d6172745f726f6c6c75705f61726974685f70766d5f656e61626c65000001736d6172745f726f6c6c75705f6f726967696e6174696f6e5f73697a65000000000000aab84001736d6172745f726f6c6c75705f6368616c6c656e67655f77696e646f775f696e5f626c6f636b7300000000000075024102736d6172745f726f6c6c75705f7374616b655f616d6f756e74000c00000031303030303030303030300001736d6172745f726f6c6c75705f636f6d6d69746d656e745f706572696f645f696e5f626c6f636b73000000000000005c4001736d6172745f726f6c6c75705f6d61785f6c6f6f6b61686561645f696e5f626c6f636b73000000000080c6134101736d6172745f726f6c6c75705f6d61785f6163746976655f6f7574626f785f6c6576656c7300000000000075024101736d6172745f726f6c6c75705f6d61785f6f7574626f785f6d657373616765735f7065725f6c6576656c00000000000000594001736d6172745f726f6c6c75705f6e756d6265725f6f665f73656374696f6e735f696e5f64697373656374696f6e00000000000000404001736d6172745f726f6c6c75705f74696d656f75745f706572696f645f696e5f626c6f636b7300000000000075f24001736d6172745f726f6c6c75705f6d61785f6e756d6265725f6f665f63656d656e7465645f636f6d6d69746d656e747300000000000000144001736d6172745f726f6c6c75705f6d61785f6e756d6265725f6f665f706172616c6c656c5f67616d657300000000000000404003736d6172745f726f6c6c75705f72657665616c5f61637469766174696f6e5f6c6576656c008a000000037261775f64617461001600000001426c616b65324200000000000000000000016d657461646174610000000000000000000164616c5f7061676500000000000000f03f0164616c5f706172616d657465727300000000000000f03f0164616c5f61747465737465645f736c6f74735f76616c69646974795f6c6167000000000000880d410008736d6172745f726f6c6c75705f707269766174655f656e61626c65000108736d6172745f726f6c6c75705f72697363765f70766d5f656e61626c650000087a6b5f726f6c6c75705f656e61626c650000017a6b5f726f6c6c75705f6f726967696e6174696f6e5f73697a6500000000000040af40017a6b5f726f6c6c75705f6d696e5f70656e64696e675f746f5f70726f63657373000000000000002440017a6b5f726f6c6c75705f6d61785f7469636b65745f7061796c6f61645f73697a6500000000000000a04001676c6f62616c5f6c696d69745f6f665f7374616b696e675f6f7665725f62616b696e6700000000000000224001656467655f6f665f7374616b696e675f6f7665725f64656c65676174696f6e0000000000000008400361646170746976655f726577617264735f706172616d73000f0200000369737375616e63655f726174696f5f66696e616c5f6d696e002b000000026e756d657261746f72000200000031000264656e6f6d696e61746f72000400000034303000000369737375616e63655f726174696f5f66696e616c5f6d6178002a000000026e756d657261746f72000200000031000264656e6f6d696e61746f720003000000313000000369737375616e63655f726174696f5f696e697469616c5f6d696e002b000000026e756d657261746f72000200000039000264656e6f6d696e61746f72000400000032303000000369737375616e63655f726174696f5f696e697469616c5f6d6178002c000000026e756d657261746f7200030000003131000264656e6f6d696e61746f720004000000323030000001696e697469616c5f706572696f64000000000000002440017472616e736974696f6e5f706572696f64000000000000004940026d61785f626f6e7573000f0000003530303030303030303030303030000367726f7774685f72617465002b000000026e756d657261746f72000200000031000264656e6f6d696e61746f72000400000031303000000363656e7465725f647a0029000000026e756d657261746f72000200000031000264656e6f6d696e61746f720002000000320000037261646975735f647a002a000000026e756d657261746f72000200000031000264656e6f6d696e61746f7200030000003530000000086469726563745f7469636b65745f7370656e64696e675f656e61626c650000086167677265676174655f6174746573746174696f6e000008616c6c6f775f747a345f64656c65676174655f656e61626c6500010a616c6c5f62616b6572735f6174746573745f61637469766174696f6e5f6c6576656c0000"
    in
    let block_header_data =
      Genesis_protocol.
        {
          command =
            Genesis_protocol.Data.Command.Activate
              {
                protocol = Imported_protocol.hash;
                fitness = [];
                protocol_parameters = Hex.to_bytes_exn rio_parameter;
              };
          signature = Signature.V0.zero;
        }
    in
    block_header_data

  let genesis_block_header_metadata :
      Tezlink_imports.Genesis_protocol.block_header_metadata tzresult =
    Tezos_types.convert_using_serialization
      ~name:"block_header_metadata"
      ~dst:Tezlink_imports.Genesis_protocol.block_header_metadata_encoding
      ~src:Data_encoding.unit
      ()

  let zero_block_header_metadata :
      Tezlink_imports.Zero_protocol.block_header_metadata tzresult =
    Tezos_types.convert_using_serialization
      ~name:"block_header_metadata"
      ~dst:Tezlink_imports.Zero_protocol.block_header_metadata_encoding
      ~src:Data_encoding.unit
      ()
end

(* Module importing, amending, and converting, protocol types. Those types
   might be difficult to actually build, so we define conversion function from
   local types to protocol types. *)
module Protocol_types = struct
  module Alpha_context = Imported_protocol.Alpha_context
  module Raw_level = Alpha_context.Raw_level

  module Cycle = struct
    include Alpha_context.Cycle

    (* This function is copied from [cycle_repr.ml] because it is not exposed
       in [alpha_context.mli]. *)
    let of_int32_exn i =
      if Compare.Int32.(i >= 0l) then add root (Int32.to_int i)
      else invalid_arg "Cycle_repr.of_int32_exn"
  end

  module Level = struct
    type t = Alpha_context.Level.t

    let encoding = Alpha_context.Level.encoding

    (** The sole purpose of this encoding is to reflect as closely as possible
        the encoding of Alpha_context.Level.t, so it can be used to convert to
        that type, with a serialization pass. This is necessary only because
        there isn't a simple way to build that type. *)
    let conversion_encoding =
      let open Data_encoding in
      conv
        (fun ({level; cycle; cycle_position} : level) ->
          ( Raw_level.of_int32_exn level,
            Int32.pred level,
            Cycle.of_int32_exn cycle,
            cycle_position,
            false ))
        (fun ( level,
               _level_position,
               cycle,
               cycle_position,
               _expected_commitment ) ->
          let level = Raw_level.to_int32 level in
          let cycle = Cycle.to_int32 cycle in
          {level; cycle; cycle_position})
        (obj5
           (req "level" Raw_level.encoding)
           (req "level_position" int32)
           (req "cycle" Cycle.encoding)
           (req "cycle_position" int32)
           (req "expected_commitment" bool))

    let convert : level -> t tzresult =
      Tezos_types.convert_using_serialization
        ~name:"level"
        ~dst:encoding
        ~src:conversion_encoding
  end

  let tezlink_to_tezos_chain_id ~l2_chain_id _chain =
    let (L2_types.Chain_id l2_chain_id) = l2_chain_id in
    let bytes = Bytes.make 4 '\000' in
    l2_chain_id |> Z.to_int32 |> Bytes.set_int32_be bytes 0 ;
    Chain_id.of_bytes bytes

  module Protocol_data = struct
    let get_mock_protocol_data =
      Tezos_types.convert_using_serialization
        ~name:"protocol_data"
        ~dst:Tezlink_imports.Imported_protocol.block_header_data_encoding
        ~src:Imported_protocol.Block_header_repr.protocol_data_encoding
        Mock.protocol_data
  end

  let ethereum_to_tezos_block_hash hash =
    hash |> Ethereum_types.block_hash_to_bytes |> Block_hash.of_string

  module Block_header = struct
    let tezlink_block_to_shell_header (block : L2_types.Tezos_block.t) :
        Block_header.shell_header tzresult =
      let open Result_syntax in
      let open Mock in
      let* predecessor = ethereum_to_tezos_block_hash block.parent_hash in
      return
        Block_header.
          {
            level = block.level;
            proto_level;
            predecessor;
            timestamp = block.timestamp;
            validation_passes;
            operations_hash;
            fitness;
            context;
          }

    let tezlink_block_to_block_header ~l2_chain_id
        ((block : L2_types.Tezos_block.t), chain) :
        Block_services.block_header tzresult =
      let open Result_syntax in
      let* chain_id = tezlink_to_tezos_chain_id ~l2_chain_id chain in
      let* protocol_data = Protocol_data.get_mock_protocol_data in
      let* hash = ethereum_to_tezos_block_hash block.hash in
      let* shell = tezlink_block_to_shell_header block in
      let block_header : Block_services.block_header =
        {chain_id; hash; shell; protocol_data}
      in
      return block_header

    let tezlink_block_to_raw_block_header block =
      let open Result_syntax in
      let* protocol_data = Protocol_data.get_mock_protocol_data in
      let* shell = tezlink_block_to_shell_header block in
      let raw_block_header : Block_services.raw_block_header =
        {shell; protocol_data}
      in
      return raw_block_header

    let tezlink_block_to_zero_raw_block_header block =
      let open Result_syntax in
      let* protocol_data = Mock.zero_block_header_data in
      let* shell = tezlink_block_to_shell_header block in
      let raw_block_header : Zero_block_services.raw_block_header =
        {shell; protocol_data}
      in
      return raw_block_header

    let tezlink_block_to_genesis_raw_block_header block =
      let open Result_syntax in
      let protocol_data = Mock.genesis_block_header_data in
      let* shell = tezlink_block_to_shell_header block in
      let raw_block_header : Genesis_block_services.raw_block_header =
        {shell; protocol_data}
      in
      return raw_block_header
  end

  module Chain = struct
    let _make_status chain ~l2_chain_id =
      let open Result_syntax in
      let* chain_id = tezlink_to_tezos_chain_id ~l2_chain_id chain in
      let* genesis =
        ethereum_to_tezos_block_hash L2_types.Tezos_block.genesis_parent_hash
      in
      return
        (Test_chain_status.Running
           {
             chain_id;
             genesis;
             protocol = Imported_protocol.hash;
             expiration = Time.Protocol.epoch;
           })
  end

  module Block = struct
    let imported_make_metadata ~constants ~level_info =
      let open Result_syntax in
      let open Alpha_context.Constants in
      let chain_status = Test_chain_status.Not_running in
      let* block_header_metadata = Mock.block_header_metadata ~level_info in
      return
        Block_services.
          {
            protocol_data = block_header_metadata;
            test_chain_status = chain_status;
            max_operations_ttl =
              constants.parametric.max_operations_time_to_live;
            max_operation_data_length =
              Imported_protocol.Constants_repr.max_operation_data_length;
            max_block_header_length = 289;
            operation_list_quota = [];
          }

    let genesis_make_metadata : Genesis_block_services.block_metadata tzresult =
      let open Result_syntax in
      let chain_status = Test_chain_status.Not_running in
      let* block_header_metadata = Mock.genesis_block_header_metadata in
      return
        Genesis_block_services.
          {
            protocol_data = block_header_metadata;
            test_chain_status = chain_status;
            max_operations_ttl = 0;
            max_operation_data_length =
              Genesis_protocol.max_operation_data_length;
            max_block_header_length = 0;
            operation_list_quota = [];
          }

    let zero_make_metadata : Zero_block_services.block_metadata tzresult =
      let open Result_syntax in
      let chain_status = Test_chain_status.Not_running in
      let* block_header_metadata = Mock.zero_block_header_metadata in
      return
        Zero_block_services.
          {
            protocol_data = block_header_metadata;
            test_chain_status = chain_status;
            max_operations_ttl = 0;
            max_operation_data_length =
              Genesis_protocol.max_operation_data_length;
            max_block_header_length = 0;
            operation_list_quota = [];
          }

    let convert_tezlink_info ~l2_chain_id block chain =
      let open Result_syntax in
      let* chain_id = tezlink_to_tezos_chain_id ~l2_chain_id chain in
      let* hash =
        ethereum_to_tezos_block_hash block.L2_types.Tezos_block.hash
      in
      return (chain_id, hash)

    let tezlink_block_to_imported_block_info ~l2_chain_id
        (constants, level_info, version, block, chain) =
      let open Result_syntax in
      let* chain_id, hash = convert_tezlink_info ~l2_chain_id block chain in
      let* level_info = Level.convert level_info in
      let* header = Block_header.tezlink_block_to_raw_block_header block in
      let* metadata = imported_make_metadata ~constants ~level_info in
      let block_info : Block_services.block_info =
        {
          chain_id;
          hash;
          header;
          metadata = Some metadata;
          operations = [[]; []; []; []];
        }
      in
      return (version, block_info)

    let tezlink_block_to_genesis_block_info ~l2_chain_id (version, block, chain)
        =
      let open Result_syntax in
      let* chain_id, hash = convert_tezlink_info ~l2_chain_id block chain in
      let* header =
        Block_header.tezlink_block_to_genesis_raw_block_header block
      in
      let* metadata = genesis_make_metadata in
      let block_info : Genesis_block_services.block_info =
        {chain_id; hash; header; metadata = Some metadata; operations = []}
      in
      return (version, block_info)

    let tezlink_block_to_zero_block_info ~l2_chain_id (version, block, chain) =
      let open Result_syntax in
      let* chain_id, hash = convert_tezlink_info ~l2_chain_id block chain in
      let* header = Block_header.tezlink_block_to_zero_raw_block_header block in
      let* metadata = zero_make_metadata in
      let block_info : Zero_block_services.block_info =
        {chain_id; hash; header; metadata = Some metadata; operations = []}
      in
      return (version, block_info)
  end

  module Counter = struct
    type t = Alpha_context.Manager_counter.t

    let encoding = Alpha_context.Manager_counter.encoding_for_RPCs

    let of_z : Z.t -> t tzresult =
      Tezos_types.convert_using_serialization
        ~name:"counter"
        ~dst:encoding
        ~src:Data_encoding.z
  end

  module Contract = struct
    let make_info (contract_balance, counter_z) =
      let open Result_syntax in
      let open Imported_protocol_plugin.Contract_services in
      let* counter = Counter.of_z counter_z in
      return
        {
          balance = contract_balance;
          delegate = None;
          counter = Some counter;
          script = None;
        }
  end
end

(** [wrap conversion service_implementation] changes the output type
    of [service_implementation] using [conversion]. *)
let wrap conv impl p q i =
  let open Lwt_result_syntax in
  let* res = impl p q i in
  let*? result = conv res in
  return result

(** [import_service s] makes it possible to substitute new [prefix] and [param]
    types in the signature of the service [s]. *)
let import_service s = Tezos_rpc.Service.subst0 s

let import_service_with_arg s = Tezos_rpc.Service.subst1 s

let register_with_conversion ~service ~impl ~convert_output dir =
  Tezos_rpc.Directory.register dir service (wrap convert_output impl)

let opt_register_with_conversion ~service ~impl ~convert_output dir =
  Tezos_rpc.Directory.opt_register
    dir
    service
    (wrap (Option.map_e convert_output) impl)

let register ~service ~impl dir = Tezos_rpc.Directory.register dir service impl

type block = Tezos_shell_services.Block_services.block

type chain = Tezos_shell_services.Chain_services.chain

type tezlink_rpc_context = {block : block; chain : chain}

(** Builds a [tezlink_rpc_context] from paths parameters. *)
let make_env (chain : chain) (block : block) : tezlink_rpc_context Lwt.t =
  Lwt.return {block; chain}

module Tezlink_version = struct
  type version = Tezos_version.Octez_node_version.t = {
    version : Tezos_version.Version.t;
    network_version : Tezos_version.Network_version.t;
    commit_info : commit_info option;
  }

  and commit_info = Tezos_version.Octez_node_version.commit_info = {
    commit_hash : string;
    commit_date : string;
  }

  let mock =
    Tezos_version.
      {
        version = Tezos_version_parser.default;
        network_version = Network_version.Internal_for_tests.mock ();
        commit_info = Some {commit_hash = ""; commit_date = ""};
      }
end

module Tezlink_protocols = struct
  module Shell_impl = Tezos_shell_services.Block_services

  type protocols = Shell_impl.protocols

  let current level =
    let current_protocol =
      if level = 0l then Protocol_hash.zero else Imported_protocol.hash
    in
    Shell_impl.{current_protocol; next_protocol = Imported_protocol.hash}
end

(* Copied from src/proto_alpha/lib_protocol/constants_services.ml. *)
(* TODO: #7875
   Import from the protocol once it is exposed instead of copying it here. *)
module Constants_services = struct
  let custom_root : tezlink_rpc_context Tezos_rpc.Path.context =
    Tezos_rpc.Path.(open_root / "context" / "constants")

  let all =
    let open Tezos_rpc in
    Service.get_service
      ~description:"All constants"
      ~query:Query.empty
      ~output:Alpha_context.Constants.encoding
      custom_root
end

module Storage_repr = struct
  module Cycle = struct
    let delegate_sampler_state_encoding =
      Imported_protocol.Sampler.encoding
        Imported_protocol.Raw_context.consensus_pk_encoding

    let create_sample_state ~consensus_pks =
      Imported_protocol.Sampler.create consensus_pks

    let selected_stake_distribution_encoding =
      Data_encoding.(
        Variable.list
          (obj2
             (req "baker" Signature.Public_key_hash.encoding)
             (req "active_stake" Imported_protocol.Stake_repr.encoding)))

    type storage_cycle = {
      selected_stake_distribution :
        (Signature.public_key_hash * Imported_protocol.Stake_repr.t) list;
      delegate_sampler_state :
        Imported_protocol.Raw_context.consensus_pk Imported_protocol.Sampler.t;
    }

    let encoding =
      let open Data_encoding in
      conv
        (fun {delegate_sampler_state; selected_stake_distribution} ->
          ( (),
            (),
            delegate_sampler_state,
            (),
            (),
            (),
            (),
            selected_stake_distribution,
            () ))
        (fun ( (),
               (),
               delegate_sampler_state,
               (),
               (),
               (),
               (),
               selected_stake_distribution,
               () ) -> {delegate_sampler_state; selected_stake_distribution})
        (obj9
           (req "already_denounced" empty)
           (req "dal_already_denounced" empty)
           (req "delegate_sampler_state" delegate_sampler_state_encoding)
           (req "nonces" empty)
           (req "pending_consensus_keys" empty)
           (req "pending_staking_parameters" empty)
           (req
              "random_seed"
              (constant
                 "0e5751c026e543b2e8ab2eb06099daa1d1e5df47778f7787faab45cdf12fe3a8"))
           (req
              "selected_stake_distribution"
              selected_stake_distribution_encoding)
           (req "total_active_stake" empty))
  end
end

(* Copied from src/proto_alpha/lib_plugin/adaptive_issuance_services.ml. *)
(* TODO: #7875
   It's exposed in proto_alpha, but not in the plugin of Rio. Import when we
   move to a protocol that exposes it. *)
module Adaptive_issuance_services = struct
  module Cycle = Protocol_types.Cycle
  module Tez = Tezos_types.Tez

  type expected_rewards = {
    cycle : Cycle.t;
    baking_reward_fixed_portion : Tez.t;
    baking_reward_bonus_per_slot : Tez.t;
    attesting_reward_per_slot : Tez.t;
    dal_attesting_reward_per_shard : Tez.t;
    seed_nonce_revelation_tip : Tez.t;
    vdf_revelation_tip : Tez.t;
  }

  let dummy_reward i =
    {
      cycle = i;
      baking_reward_fixed_portion = Tez.one;
      baking_reward_bonus_per_slot = Tez.one;
      attesting_reward_per_slot = Tez.one;
      dal_attesting_reward_per_shard = Tez.one;
      seed_nonce_revelation_tip = Tez.one;
      vdf_revelation_tip = Tez.one;
    }

  let consensus_rights_delay =
    Tezlink_constants.all_constants.parametric.consensus_rights_delay

  let dummy_rewards current_cycle =
    List.init ~when_negative_length:[] (consensus_rights_delay + 1) (fun i ->
        dummy_reward Cycle.(add (of_int32_exn current_cycle) i))

  let expected_rewards_encoding : expected_rewards Data_encoding.t =
    let open Data_encoding in
    conv
      (fun {
             cycle;
             baking_reward_fixed_portion;
             baking_reward_bonus_per_slot;
             attesting_reward_per_slot;
             dal_attesting_reward_per_shard;
             seed_nonce_revelation_tip;
             vdf_revelation_tip;
           } ->
        ( cycle,
          baking_reward_fixed_portion,
          baking_reward_bonus_per_slot,
          attesting_reward_per_slot,
          seed_nonce_revelation_tip,
          vdf_revelation_tip,
          dal_attesting_reward_per_shard ))
      (fun ( cycle,
             baking_reward_fixed_portion,
             baking_reward_bonus_per_slot,
             attesting_reward_per_slot,
             seed_nonce_revelation_tip,
             vdf_revelation_tip,
             dal_attesting_reward_per_shard ) ->
        {
          cycle;
          baking_reward_fixed_portion;
          baking_reward_bonus_per_slot;
          attesting_reward_per_slot;
          dal_attesting_reward_per_shard;
          seed_nonce_revelation_tip;
          vdf_revelation_tip;
        })
      (obj7
         (req "cycle" Cycle.encoding)
         (req "baking_reward_fixed_portion" Tez.encoding)
         (req "baking_reward_bonus_per_slot" Tez.encoding)
         (req "attesting_reward_per_slot" Tez.encoding)
         (req "seed_nonce_revelation_tip" Tez.encoding)
         (req "vdf_revelation_tip" Tez.encoding)
         (req "dal_attesting_reward_per_shard" Tez.encoding))

  let expected_issuance_path =
    let open Tezos_rpc in
    (Path.(open_root / "context" / "issuance" / "expected_issuance")
      : tezlink_rpc_context Path.context)

  let expected_issuance =
    let open Tezos_rpc in
    Service.get_service
      ~description:
        "Returns the expected issued tez for the provided block and the next \
         'consensus_rights_delay' cycles (in mutez)"
      ~query:Query.empty
      ~output:(Data_encoding.list expected_rewards_encoding)
      expected_issuance_path
end

module Raw_services = struct
  let custom_root : tezlink_rpc_context Tezos_rpc.Path.context =
    Tezos_rpc.Path.(open_root / "context" / "raw" / "json")

  let cycle =
    let open Tezos_rpc in
    Service.get_service
      ~query:Query.empty
      ~output:Storage_repr.Cycle.encoding
      Imported_env.RPC_path.(
        custom_root / "cycle" /: Imported_protocol.Cycle_repr.rpc_arg)
end

(* This is where we import service declarations from the protocol. *)
module Imported_services = struct
  module Protocol_plugin_services = Imported_protocol_plugin.RPC.S

  type level_query = Protocol_plugin_services.level_query = {offset : int32}

  let current_level :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context,
        level_query,
        unit,
        Protocol_types.Level.t )
      Tezos_rpc.Service.t =
    import_service Protocol_plugin_services.current_level

  let version :
      ( [`GET],
        unit,
        unit,
        unit,
        unit,
        Tezlink_version.version )
      Tezos_rpc.Service.t =
    Tezos_shell_services.Version_services.S.version

  let protocols :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context,
        unit,
        unit,
        Tezlink_protocols.protocols )
      Tezos_rpc.Service.t =
    import_service Tezos_shell_services.Shell_services.Blocks.S.protocols

  (* Queries will be ignored for now. *)
  let contract_info :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context * Tezos_types.Contract.t,
        Imported_protocol_plugin.Contract_services.S.normalize_types_query,
        unit,
        Imported_protocol_plugin.Contract_services.info )
      Tezos_rpc.Service.t =
    Tezos_rpc.Service.subst1 Imported_protocol_plugin.Contract_services.S.info

  let balance :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context * Tezos_types.Contract.t,
        unit,
        unit,
        Tezos_types.Tez.t )
      Tezos_rpc.Service.t =
    Tezos_rpc.Service.subst1
      Imported_protocol_plugin.Contract_services.S.balance

  let manager_key :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context * Tezos_types.Contract.t,
        unit,
        unit,
        Protocol_types.Alpha_context.public_key option )
      Tezos_rpc.Service.t =
    let open Tezos_rpc in
    Service.subst1 Imported_protocol_plugin.Contract_services.S.manager_key

  let counter :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context * Tezos_types.Contract.t,
        unit,
        unit,
        Protocol_types.Counter.t )
      Tezos_rpc.Service.t =
    let open Tezos_rpc in
    Service.subst1 Imported_protocol_plugin.Contract_services.S.counter

  let constants :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context,
        unit,
        unit,
        Protocol_types.Alpha_context.Constants.t )
      Tezos_rpc.Service.t =
    import_service Constants_services.all

  let hash :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context,
        unit,
        unit,
        Block_hash.t )
      Tezos_rpc.Service.t =
    import_service Block_services.S.hash

  let chain_id :
      ([`GET], chain, chain, unit, unit, Chain_id.t) Tezos_rpc.Service.t =
    import_service Tezos_shell_services.Chain_services.S.chain_id

  let header :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context,
        unit,
        unit,
        Block_services.block_header )
      Tezos_rpc.Service.t =
    import_service Block_services.S.header

  let bootstrapped :
      ( [`GET],
        unit,
        unit,
        unit,
        unit,
        Block_hash.t * Time.Protocol.t )
      Tezos_rpc.Service.t =
    import_service Tezos_shell_services.Monitor_services.S.bootstrapped

  (* TODO: https://gitlab.com/tezos/tezos/-/issues/7965 *)
  (* We need a proper implementation *)
  let simulate_operation :
      ( [`POST],
        tezlink_rpc_context,
        tezlink_rpc_context,
        < successor_level : bool
        ; version : Imported_protocol_plugin.RPC.version option >,
        int32 option * Alpha_context.packed_operation * Chain_id.t * int,
        Alpha_context.packed_protocol_data * Imported_protocol.operation_receipt
      )
      Tezos_rpc.Service.t =
    import_service Imported_protocol_plugin.RPC.Scripts.S.simulate_operation

  let monitor_heads :
      ( [`GET],
        unit,
        unit * chain,
        < protocols : Protocol_hash.t list
        ; next_protocols : Protocol_hash.t list >,
        unit,
        Block_hash.t * Block_header.t )
      Tezos_rpc.Service.t =
    Tezos_shell_services.Monitor_services.S.heads

  let block_info :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context,
        < force_metadata : bool
        ; metadata : [`Always | `Never] option
        ; version : Tezlink_protocols.Shell_impl.version >,
        unit,
        Tezlink_protocols.Shell_impl.version * Block_services.block_info )
      Tezos_rpc.Service.t =
    import_service Block_services.S.info

  let raw_json_cycle :
      ( [`GET],
        tezlink_rpc_context,
        tezlink_rpc_context * Imported_protocol.Cycle_repr.t,
        unit,
        unit,
        Storage_repr.Cycle.storage_cycle )
      Tezos_rpc.Service.t =
    import_service_with_arg Raw_services.cycle
end

let chain_directory_path = Tezos_shell_services.Chain_services.path

let block_directory_path =
  Tezos_rpc.Path.subst2
  @@ Tezos_rpc.Path.prefix
       chain_directory_path
       Tezos_shell_services.Block_services.path

let protocols level =
  let open Lwt_result_syntax in
  match level with
  | `Genesis -> return (Tezlink_protocols.current 0l)
  | `Level level -> return (Tezlink_protocols.current level)
  | _ -> return (Tezlink_protocols.current 1l)

let version () =
  (* TODO: #7857 need proper implementation *)
  Lwt_result_syntax.return Tezlink_version.mock

type error +=
  | Unsupported_chain_parameter of string
  | Unsupported_block_parameter of string

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.dev.tezlink.unsupported_chain_parameter"
    ~title:"Unsupported chain in RPC parameter"
    ~description:"In a RPC call, the chain parameter was unsupported."
    ~pp:(fun ppf chain ->
      Format.fprintf ppf "Unsupported chain parameter %s" chain)
    Data_encoding.(obj1 (req "chain" string))
    (function Unsupported_chain_parameter chain -> Some chain | _ -> None)
    (fun chain -> Unsupported_chain_parameter chain) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.dev.tezlink.unsupported_block_parameter"
    ~title:"Unsupported block in RPC parameter"
    ~description:"In a RPC call, the block parameter was unsupported."
    ~pp:(fun ppf block ->
      Format.fprintf ppf "Unsupported block parameter %s" block)
    Data_encoding.(obj1 (req "block" string))
    (function Unsupported_block_parameter block -> Some block | _ -> None)
    (fun block -> Unsupported_block_parameter block)

let check_chain =
  let open Result_syntax in
  function
  | `Main -> return `Main
  | chain ->
      tzfail
        (Unsupported_chain_parameter
           (Tezos_shell_services.Chain_services.to_string chain))

let check_block =
  let open Result_syntax in
  function
  | `Genesis -> return `Genesis
  | `Level l -> return (`Level l)
  | `Head offset -> return (`Head (Int32.of_int offset))
  | block ->
      tzfail
        (Unsupported_block_parameter
           (Tezos_shell_services.Block_services.to_string block))

let register_dynamic ~root_dir ~path dir_of_path =
  Tezos_rpc.Directory.register_dynamic_directory root_dir path dir_of_path

(** Builds the directory registering services under `/chains/<main>/blocks/<head>/...`. *)
let build_block_static_directory ~l2_chain_id
    (module Backend : Tezlink_backend_sig.S) =
  let open Lwt_result_syntax in
  Tezos_rpc.Directory.empty
  |> register_with_conversion
       ~service:Imported_services.current_level
       ~impl:(fun {block; chain} query () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         Backend.current_level chain block ~offset:query.offset)
       ~convert_output:Protocol_types.Level.convert
  |> register
       ~service:Imported_services.protocols
       ~impl:(fun {block; chain} _query () ->
         let*? `Main = check_chain chain in
         let*? block = check_block block in
         protocols block)
  |> register_with_conversion
       ~service:Imported_services.contract_info
       ~impl:(fun ({block; chain}, contract) _query () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         let* balance = Backend.balance chain block contract in
         let* counter = Backend.counter chain block contract in
         return (balance, counter))
       ~convert_output:Protocol_types.Contract.make_info
  |> register
       ~service:Imported_services.balance
       ~impl:(fun ({chain; block}, contract) _ _ ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         Backend.balance chain block contract)
  |> register
       ~service:Imported_services.manager_key
       ~impl:(fun ({chain; block}, contract) _ _ ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         Backend.manager_key chain block contract)
  |> register_with_conversion
       ~service:Imported_services.counter
       ~impl:(fun ({block; chain}, contract) () () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         Backend.counter chain block contract)
       ~convert_output:Protocol_types.Counter.of_z
  |> register
       ~service:Imported_services.constants
       ~impl:(fun {block; chain} () () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         Backend.constants chain block)
  |> register_with_conversion
       ~service:Imported_services.header
       ~impl:(fun {chain; block} () () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         let* tezlink_block = Backend.block chain block in
         Lwt_result_syntax.return (tezlink_block, chain))
       ~convert_output:
         (Protocol_types.Block_header.tezlink_block_to_block_header
            ~l2_chain_id)
  |> opt_register_with_conversion
       ~service:Imported_services.hash
       ~impl:(fun {block; chain} () () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         Backend.block_hash chain block)
       ~convert_output:Protocol_types.ethereum_to_tezos_block_hash
  |> register
       ~service:Adaptive_issuance_services.expected_issuance
       ~impl:(fun {block; chain} () () ->
         let*? chain = check_chain chain in
         let*? block = check_block block in
         let* level = Backend.current_level chain block ~offset:0l in
         Lwt.return @@ Adaptive_issuance_services.dummy_rewards level.cycle)
  |> register
       ~service:Imported_services.raw_json_cycle
       ~impl:(fun ({block; chain}, _cycle) () () ->
         let open Storage_repr.Cycle in
         let*? _chain = check_chain chain in
         let*? _block = check_block block in
         let consensus_pk =
           Mock.consensus_pk_of_bootstrap Mock.bootstrap_account
         in
         let delegate_sampler_state =
           create_sample_state
             ~consensus_pks:
               [
                 ( consensus_pk,
                   Alpha_context.Tez.to_mutez Mock.bootstrap_account.amount );
               ]
         in
         let selected_stake_distribution = [] in
         Lwt_result.return {delegate_sampler_state; selected_stake_distribution})
  |> register
     (* TODO: https://gitlab.com/tezos/tezos/-/issues/7965 *)
     (* We need a proper implementation *)
       ~service:Imported_services.simulate_operation
       ~impl:(fun
           {block; chain}
           _param
           ( _blocks_before_activation,
             operation,
             _chain_id,
             _operation_inclusion_latency )
         ->
         let*? _chain = check_chain chain in
         let*? _block = check_block block in
         let op = operation.protocol_data in
         let*? mock_result = Mock.Operation_metadata.operation_metadata op in
         return (op, mock_result))

let register_block_info ~l2_chain_id (module Backend : Tezlink_backend_sig.S)
    dir level =
  if level = 0l then
    register_with_conversion
      ~service:(Tezos_rpc.Service.subst0 Zero_block_services.S.info)
      ~impl:(fun {chain; block} q () ->
        let open Lwt_result_syntax in
        let*? chain = check_chain chain in
        let*? block = check_block block in
        let* tezlink_block = Backend.block chain block in
        Lwt_result_syntax.return (q#version, tezlink_block, chain))
      ~convert_output:
        (Protocol_types.Block.tezlink_block_to_zero_block_info ~l2_chain_id)
      dir
  else if level = 1l then
    register_with_conversion
      ~service:(Tezos_rpc.Service.subst0 Genesis_block_services.S.info)
      ~impl:(fun {chain; block} q () ->
        let open Lwt_result_syntax in
        let*? chain = check_chain chain in
        let*? block = check_block block in
        let* tezlink_block = Backend.block chain block in
        Lwt_result_syntax.return (q#version, tezlink_block, chain))
      ~convert_output:
        (Protocol_types.Block.tezlink_block_to_genesis_block_info ~l2_chain_id)
      dir
  else
    register_with_conversion
      ~service:Imported_services.block_info
      ~impl:(fun {chain; block} q () ->
        let open Lwt_result_syntax in
        let*? chain = check_chain chain in
        let*? block = check_block block in
        let* tezlink_block = Backend.block chain block in
        let* level_info = Backend.current_level chain block ~offset:0l in
        let* constants = Backend.constants chain block in
        Lwt_result_syntax.return
          (constants, level_info, q#version, tezlink_block, chain))
      ~convert_output:
        (Protocol_types.Block.tezlink_block_to_imported_block_info ~l2_chain_id)
      dir

let register_dynamic_block_services ~l2_chain_id
    (module Backend : Tezlink_backend_sig.S) base_dir =
  let static_dir = build_block_static_directory ~l2_chain_id (module Backend) in
  let dynamic_dir =
    register_dynamic
      ~root_dir:Tezos_rpc.Directory.empty
      ~path:block_directory_path
      (fun (((), _chain), block) ->
        let open Lwt_syntax in
        let dir =
          Tezos_rpc.Directory.map
            (fun (((), chain), block) -> make_env chain block)
            static_dir
        in
        let block = Result.value ~default:(`Head 0l) (check_block block) in
        let* level = Backend.shell_block_param_to_block_number block in
        let level = Result.value ~default:3l level in
        let block_dir =
          register_block_info
            ~l2_chain_id
            (module Backend)
            Tezos_rpc.Directory.empty
            level
        in
        let block_dir =
          Tezos_rpc.Directory.map
            (fun (((), chain), block) -> make_env chain block)
            block_dir
        in
        Lwt.return (Tezos_rpc.Directory.merge dir block_dir))
  in
  Tezos_rpc.Directory.merge base_dir dynamic_dir

let register_chain_services ~l2_chain_id
    (module Backend : Tezlink_backend_sig.S) base_dir =
  let dir =
    Tezos_rpc.Directory.empty
    |> register_with_conversion
         ~service:Imported_services.chain_id
         ~impl:(fun chain () () ->
           Lwt_result_syntax.return (l2_chain_id, chain))
         ~convert_output:(fun (l2_chain_id, chain) ->
           Protocol_types.tezlink_to_tezos_chain_id ~l2_chain_id chain)
    |> Tezos_rpc.Directory.map (fun ((), chain) -> Lwt.return chain)
  in
  Tezos_rpc.Directory.merge
    base_dir
    (Tezos_rpc.Directory.prefix chain_directory_path dir)

(** Builds the directory registering the service at `/monitor/heads/<chain>`. *)
let register_monitor_heads (module Backend : Tezlink_backend_sig.S) dir =
  Tezos_rpc.Directory.gen_register
    dir
    Imported_services.monitor_heads
    (fun ((), chain) query () ->
      let stream, stopper = Backend.monitor_heads chain query in
      let shutdown () = Lwt_watcher.shutdown stopper in
      let next () =
        let open Lwt_syntax in
        let* block_opt = Lwt_stream.get stream in
        match block_opt with
        | None -> return_none
        | Some block -> (
            match
              ( Protocol_types.Block_header.tezlink_block_to_shell_header block,
                Protocol_types.ethereum_to_tezos_block_hash block.hash )
            with
            | Ok shell, Ok hash ->
                return_some
                  ( hash,
                    ({
                       shell;
                       protocol_data =
                         Data_encoding.Binary.to_bytes_exn
                           Imported_protocol.Block_header_repr
                           .protocol_data_encoding
                           Mock.protocol_data;
                     }
                      : Block_header.t) )
            | Error _, _ | _, Error _ -> return_none)
      in

      Tezos_rpc.Answer.return_stream {next; shutdown})

(** Builds the root directory. *)
let build_dir ~l2_chain_id backend =
  let (module Backend : Tezlink_backend_sig.S) = backend in
  Tezos_rpc.Directory.empty
  |> register_dynamic_block_services ~l2_chain_id backend
  |> register_chain_services ~l2_chain_id backend
  |> register_with_conversion
       ~service:Imported_services.bootstrapped
       ~impl:(fun () () () -> Backend.bootstrapped ())
       ~convert_output:(fun (input_hash, input_time) ->
         let open Result_syntax in
         let* hash = Protocol_types.ethereum_to_tezos_block_hash input_hash in
         return (hash, input_time))
  |> register_monitor_heads backend
  |> register ~service:Imported_services.version ~impl:(fun () () () ->
         version ())

let tezlink_root = Tezos_rpc.Path.(open_root / "tezlink")

(* module entrypoint *)
let register_tezlink_services ~l2_chain_id backend =
  let directory = build_dir ~l2_chain_id backend in
  let directory =
    Tezos_rpc.Directory.register_describe_directory_service
      directory
      Tezos_rpc.Service.description_service
  in
  let tezlink_directory = Tezos_rpc.Directory.prefix tezlink_root directory in
  tezlink_directory
