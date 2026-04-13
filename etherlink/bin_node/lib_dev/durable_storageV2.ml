open Ethereum_types

module Durable_storage_path = struct
  [@@@warning "-32-34-37"]

  type path = string

  let reboot_counter = "/readonly/kernel/env/reboot_counter"

  module Tezlink = struct
    let root = "/tezlink"
  end

  let tezlink_root = Tezlink.root

  module BASE = struct
    let root = "/base"

    let make s = root ^ s
  end

  module EVM = struct
    let root = "/evm"

    let make s = root ^ s
  end

  let evm_node_flag_legacy = "/__evm_node"

  let evm_node_flag_base = BASE.make evm_node_flag_legacy

  let evm_node_flag ~storage_version =
    if Storage_version.ipc_paths_moved_to_base ~storage_version then
      evm_node_flag_base
    else evm_node_flag_legacy

  module World_state = struct
    let root = "/world_state"

    let make s = EVM.make (root ^ s)
  end

  module Single_tx = struct
    let input_tx_base = BASE.make "/instant_confirmation/input_tx"

    let input_tx_legacy = World_state.make "/single_tx/input_tx"

    let input_tx ~storage_version =
      if Storage_version.ipc_paths_moved_to_base ~storage_version then
        input_tx_base
      else input_tx_legacy
  end

  module Tezosx_simulation = struct
    let path = BASE.make "/__simulation"

    let input = path ^ "/input"

    let result = path ^ "/result"
  end

  module Tezosx_entrypoints = struct
    let path = BASE.make "/tezosx_entrypoints"

    let input = path ^ "/input"

    let result = path ^ "/result"
  end

  let delayed_input ~storage_version =
    if Storage_version.ipc_paths_moved_to_base ~storage_version then
      BASE.make "/__delayed_input"
    else "/__delayed_input"

  module Assemble_block = struct
    let input_base = BASE.make "/instant_confirmation/assemble_block/input"

    let input_legacy = World_state.make "/assemble_block/input"

    let input ~storage_version =
      if Storage_version.ipc_paths_moved_to_base ~storage_version then
        input_base
      else input_legacy
  end

  let etherlink_root = World_state.make ""

  let etherlink_safe_root = "/tmp" ^ World_state.make ""

  let tezosx_tezos_blocks_root = World_state.make "/tezlink"

  let root_of_chain_family (type f) (chain_family : f L2_types.chain_family) =
    match chain_family with
    | L2_types.EVM -> etherlink_root
    | L2_types.Michelson -> tezlink_root

  let chain_id = EVM.make "/chain_id"

  let michelson_runtime_chain_id = "/tezlink/chain_id"

  let minimum_base_fee_per_gas =
    World_state.make "/fees/minimum_base_fee_per_gas"

  let backlog = World_state.make "/fees/backlog"

  let da_fee_per_byte = World_state.make "/fees/da_fee_per_byte"

  let michelson_to_evm_gas_multiplier =
    World_state.make "/fees/michelson_to_evm_gas_multiplier"

  let kernel_version = EVM.make "/kernel_version"

  let kernel_verbosity = EVM.make "/logging_verbosity"

  let storage_version_base = BASE.make "/storage_version"

  let storage_version_legacy = EVM.make "/storage_version"

  let kernel_root_hash = EVM.make "/kernel_root_hash"

  let kernel_upgrade = EVM.make "/kernel_upgrade"

  let sequencer_upgrade ~storage_version =
    if
      Storage_version.sequencer_key_storage_migrated_to_world_state
        ~storage_version
    then World_state.make "/sequencer_upgrade"
    else EVM.make "/sequencer_upgrade"

  let delayed_inbox = EVM.make "/delayed-inbox"

  let sequencer_pool_address = EVM.make "/sequencer_pool_address"

  let sequencer_key_legacy = EVM.make "/sequencer"

  let sequencer_key_world_state = World_state.make "/sequencer"

  let sequencer_key ~storage_version =
    if
      Storage_version.sequencer_key_storage_migrated_to_world_state
        ~storage_version
    then sequencer_key_world_state
    else sequencer_key_legacy

  let maximum_gas_per_transaction = EVM.make "/maximum_gas_per_transaction"

  module Accounts = struct
    let accounts_path = World_state.make "/eth_accounts"

    let info_path = "/info"

    let balance_path = "/balance"

    let nonce_path = "/nonce"

    let code_path = "/code"

    let code_hash = "/code.hash"

    let storage_path = "/storage"

    let account (Address (Hex s)) = accounts_path ^ "/" ^ s

    let info address = account address ^ info_path

    let balance address = account address ^ balance_path

    let nonce address = account address ^ nonce_path

    let code address = account address ^ code_path

    let code_hash address = account address ^ code_hash

    let storage address index = account address ^ storage_path ^ "/" ^ index

    type error += Invalid_address of string | Invalid_key of string

    let () =
      register_error_kind
        `Permanent
        ~id:"durable_storage_invalid_address"
        ~title:"Invalid address"
        ~description:
          "Tried to access the account storage of an invalid address."
        ~pp:(fun ppf path ->
          Format.fprintf ppf "No account storage for invalid address %s" path)
        Data_encoding.(obj1 (req "durable_storage_invalid_address" string))
        (function Invalid_address path -> Some path | _ -> None)
        (fun path -> Invalid_address path) ;
      register_error_kind
        `Permanent
        ~id:"durable_storage_invalid_key"
        ~title:"Invalid storage key"
        ~description:"Tried to access an invalid key in an account storage."
        ~pp:(fun ppf path ->
          Format.fprintf ppf "%s is not a valid storage key" path)
        Data_encoding.(obj1 (req "durable_storage_invalid_key" string))
        (function Invalid_key path -> Some path | _ -> None)
        (fun path -> Invalid_key path)

    let account_e (Address (Hex s)) =
      let open Result_syntax in
      if String.length s = 40 then return (accounts_path ^ "/" ^ s)
      else tzfail (Invalid_address s)

    let concat_e address path =
      let open Result_syntax in
      let* address_path = account_e address in
      return (address_path ^ path)

    let storage_e address index =
      if String.length index = 64 then
        concat_e address (storage_path ^ "/" ^ index)
      else Result_syntax.tzfail (Invalid_key index)

    let storage_dir_e address = concat_e address storage_path
  end

  module Code = struct
    let codes = World_state.make "/eth_codes"

    let code_storage (Hash (Hex hash)) = codes ^ "/" ^ hash

    let code = "/code"

    let code code_hash = code_storage code_hash ^ code
  end

  module Blueprint = struct
    let current_generation = EVM.make "/blueprints/generation"

    let blueprint blueprint_number =
      EVM.make "/blueprints/" ^ Z.to_string blueprint_number

    let chunk ~blueprint_number ~chunk_index =
      blueprint blueprint_number ^ "/" ^ string_of_int chunk_index

    let nb_chunks ~blueprint_number = blueprint blueprint_number ^ "/nb_chunks"

    let generation ~blueprint_number =
      blueprint blueprint_number ^ "/generation"
  end

  module Block = struct
    type number = Current | Nth of Z.t

    let by_hash ~root (Block_hash (Hex hash)) = root ^ "/blocks" ^ "/" ^ hash

    let current_block_parent ~root = root ^ "/blocks/current"

    let current_block ~root = current_block_parent ~root ^ "/block"

    let current_number ~root = current_block_parent ~root ^ "/number"

    let current_hash ~root = current_block_parent ~root ^ "/hash"

    let current_receipts ~root =
      current_block_parent ~root ^ "/transactions_receipts"

    let current_transactions_objects ~root =
      current_block_parent ~root ^ "/transactions_objects"
  end

  module BlockHeader = struct
    let current = "/evm/current_block_header"
  end

  module Indexes = struct
    let indexes ~root = root ^ "/indexes"

    let blocks = "/blocks"

    let blocks ~root = indexes ~root ^ blocks

    let number_to_string = function
      | Block.Current -> "current"
      | Nth i -> Z.to_string i

    let block_by_number ~root number =
      blocks ~root ^ "/" ^ number_to_string number
  end

  module Transaction_receipt = struct
    let receipts = World_state.make "/transactions_receipts"

    let receipt (Hash (Hex tx_hash)) = receipts ^ "/" ^ tx_hash
  end

  module Transaction_object = struct
    let objects = World_state.make "/transactions_objects"

    let object_ (Hash (Hex tx_hash)) = objects ^ "/" ^ tx_hash
  end

  module Delayed_transaction = struct
    let hashes = EVM.make "/delayed-inbox"

    let transaction (Hash (Hex tx_hash)) = hashes ^ "/" ^ tx_hash ^ "/data"
  end

  module Evm_events = struct
    let events = EVM.make "/events"

    let length = events ^ "/" ^ "length"

    let nth_event i = events ^ "/" ^ string_of_int i
  end

  module Trace = struct
    let root = EVM.make "/trace"

    let root_indexed_by_hash ~transaction_hash =
      match transaction_hash with
      | Some transaction_hash -> root ^ "/" ^ transaction_hash
      | None -> root

    let input = root ^ "/input"

    let output_gas ~transaction_hash =
      root_indexed_by_hash ~transaction_hash ^ "/gas"

    let output_failed ~transaction_hash =
      root_indexed_by_hash ~transaction_hash ^ "/failed"

    let output_return_value ~transaction_hash =
      root_indexed_by_hash ~transaction_hash ^ "/return_value"

    let opcodes_root ~transaction_hash =
      root_indexed_by_hash ~transaction_hash ^ "/struct_logs"

    let logs_length ~transaction_hash =
      opcodes_root ~transaction_hash ^ "/length"

    let opcode ~transaction_hash i =
      opcodes_root ~transaction_hash ^ "/" ^ string_of_int i

    let call_trace_root ~transaction_hash =
      root_indexed_by_hash ~transaction_hash ^ "/call_trace"

    let call_trace_length ~transaction_hash =
      call_trace_root ~transaction_hash ^ "/length"

    let call_trace ~transaction_hash i =
      call_trace_root ~transaction_hash ^ "/" ^ string_of_int i
  end

  module Chain_configuration = struct
    open L2_types

    let root chain_id =
      EVM.make "/chain_configurations/" ^ Chain_id.to_string chain_id

    let minimum_base_fee_per_gas chain_id =
      root chain_id ^ "/minimum_base_fee_per_gas"

    let da_fee_per_byte chain_id = root chain_id ^ "/da_fee_per_byte"

    let maximum_gas_per_transaction chain_id =
      root chain_id ^ "/maximum_gas_per_transaction"

    let chain_family chain_id = root chain_id ^ "/chain_family"

    let world_state chain_id = root chain_id ^ "/world_state"
  end

  module Feature_flags = struct
    let root = EVM.make "/feature_flags"

    let multichain = root ^ "/enable_multichain"
  end
end

type state = Pvm.State.t

(* Low-level durable storage primitives *)

let inspect_durable evm_state key =
  let open Lwt_syntax in
  let key = Tezos_scoru_wasm.Durable.key_of_string_exn key in
  let* value = Pvm.Kernel.find_key_in_durable evm_state key in
  Option.map_s Tezos_lazy_containers.Chunked_byte_vector.to_bytes value

let modify_durable ?edit_readonly ~key ~value evm_state =
  Pvm.Kernel.set_durable_value ?edit_readonly evm_state key value

let delete_durable ~kind evm_state path =
  let open Lwt_syntax in
  let key = Tezos_scoru_wasm.Durable.key_of_string_exn path in
  let* pvm_state = Pvm.Kernel.decode evm_state in
  let open Tezos_scoru_wasm.Wasm_pvm_state.Internal_state in
  let* durable =
    Tezos_scoru_wasm.Durable.delete ~kind (durable_of pvm_state.storage) key
  in
  Pvm.Kernel.encode
    {pvm_state with storage = update_durable pvm_state.storage durable}
    evm_state

let exists_durable evm_state key =
  let open Lwt_syntax in
  let key = Tezos_scoru_wasm.Durable.key_of_string_exn key in
  let* durable = Pvm.Kernel.wrap_as_durable_storage evm_state in
  let durable = Tezos_scoru_wasm.Durable.of_storage_exn durable in
  Tezos_scoru_wasm.Durable.exists durable key

let subkeys_durable evm_state key =
  let open Lwt_syntax in
  let key = Tezos_scoru_wasm.Durable.key_of_string_exn key in
  let* durable = Pvm.Kernel.wrap_as_durable_storage evm_state in
  let durable = Tezos_scoru_wasm.Durable.of_storage_exn durable in
  Tezos_scoru_wasm.Durable.list durable key

module AccountInfo = struct
  type t = {
    balance : Ethereum_types.quantity;
    nonce : Ethereum_types.quantity;
    code_hash : Ethereum_types.hash;
  }

  let encode {balance; nonce; code_hash} =
    let open Rlp in
    Rlp.encode
      (List
         [
           Value (encode_u256_le balance);
           Value (encode_u64_le nonce);
           Value (encode_hash code_hash);
         ])

  let decode_opt b =
    match Rlp.decode b with
    | Ok (List [Value balance; Value nonce; Value code_hash]) ->
        let balance = decode_number_le balance in
        let nonce = decode_number_le nonce in
        let code_hash = decode_hash code_hash in
        Some {balance; nonce; code_hash}
    | _ -> None

  let decode_exn b =
    match decode_opt b with
    | Some x -> x
    | None ->
        Stdlib.failwith
        @@ Format.asprintf "Invalid account info format: %s"
        @@ Bytes.to_string b
end

(* Typed path GADT *)

type _ path =
  | Evm_node_flag : unit path
  | Sequencer_key : Signature.Public_key.t path
  | Sequencer_upgrade : Evm_events.Sequencer_upgrade.t path
  | Delayed_input : bytes path
  | Single_tx_input : bytes path
  | Assemble_block_input : bytes path
  | Chain_id : L2_types.chain_id path
  | Michelson_runtime_chain_id : L2_types.chain_id path
  | Kernel_version : string path
  | Kernel_root_hash : string path
  | Minimum_base_fee_per_gas : Z.t path
  | Da_fee_per_byte : quantity path
  | Maximum_gas_per_transaction : quantity path
  | Backlog : Z.t path
  | Kernel_upgrade : Evm_events.Upgrade.t path
  | Sequencer_pool_address : address path
  | Multichain_flag : bool path
  | Account_info : address -> AccountInfo.t path
  | Account_balance : address -> quantity path
  | Account_nonce : address -> quantity path
  | Account_code : address -> hex path
  | Account_storage : address * string -> hex path
  | Code_value : hash -> hex path
  | Trace_input : bytes path
  | Maximum_allowed_ticks : int64 path
  | Kernel_boot_wasm : bytes path
  | Kernel_verbosity : Events.kernel_log_level path
  | Tezosx_simulation_input : bytes path
  | Raw_path : string -> bytes path
  | Current_block_number : _ L2_types.chain_family -> quantity path
  | Delayed_inbox : unit path
  | Evm_events_dir : unit path
  | Delayed_transaction : hash -> bytes path
  | Delayed_transaction_hashes : unit path
  | Reboot_counter : bytes path
  | Current_block_hash : _ L2_types.chain_family -> bytes path
  | Current_block : _ L2_types.chain_family -> bytes path
  | Block_by_hash : _ L2_types.chain_family * block_hash -> bytes path
  | Current_receipts : _ L2_types.chain_family -> bytes path
  | Current_transactions_objects : _ L2_types.chain_family -> bytes path
  | Transaction_receipt : hash -> bytes path
  | Transaction_object : hash -> bytes path
  | Block_by_number : _ L2_types.chain_family * Z.t -> bytes path
  | Michelson_to_evm_gas_multiplier : int64 path
  | Account_code_hash : address -> hash path
  | Blueprint_chunk : Z.t * int -> bytes path
  | Blueprint_nb_chunks : Z.t -> bytes path
  | Blueprint_current_generation : bytes path
  | Blueprint_generation : Z.t -> bytes path
  | Evm_events_length : bytes path
  | Evm_events_nth : int -> bytes path
  | Trace_root_indexed : string option -> unit path
  | Trace_logs_length : string option -> bytes path
  | Trace_opcode : string option * int -> bytes path
  | Trace_output_gas : string option -> bytes path
  | Trace_output_failed : string option -> bytes path
  | Trace_output_return_value : string option -> bytes path
  | Trace_call_trace : string option * int -> bytes path
  | Trace_call_trace_length : string option -> bytes path
  | Chain_family_config : L2_types.chain_id -> bytes path
  | Block_header_current : bytes path
  | Transaction_receipts_dir : unit path
  | Transaction_objects_dir : unit path
  | Safe_current_receipts : bytes path
  | Tezosx_entrypoints_input : bytes path
  | Tezosx_entrypoints_result : bytes path
  | Tezos_account_info : Signature.V2.Public_key_hash.t -> bytes path
  | Tezos_ethereum_alias : Signature.V2.Public_key_hash.t -> bytes path

type 'a resolved = {
  path : string;
  decode : bytes -> 'a tzresult;
  encode : 'a -> bytes;
}

let encode_le_int64 v =
  let buf = Bytes.create 8 in
  Bytes.set_int64_le buf 0 v ;
  buf

let decode_hex bytes = Ok (hex_of_bytes bytes)

let resolve : type a. a path -> storage_version:int -> a resolved =
 fun p ~storage_version ->
  let static str = str in
  let versioned f = f ~storage_version in
  match p with
  | Evm_node_flag ->
      {
        path = versioned Durable_storage_path.evm_node_flag;
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Sequencer_key ->
      {
        path = versioned Durable_storage_path.sequencer_key;
        decode =
          (fun bytes ->
            Signature.Public_key.of_b58check (String.of_bytes bytes));
        encode =
          (fun pk -> Signature.Public_key.to_b58check pk |> String.to_bytes);
      }
  | Sequencer_upgrade ->
      {
        path = versioned Durable_storage_path.sequencer_upgrade;
        decode =
          (fun bytes ->
            Option.to_result
              ~none:[Exn (Failure "invalid Sequencer_upgrade encoding")]
              (Evm_events.Sequencer_upgrade.of_bytes bytes));
        encode = Evm_events.Sequencer_upgrade.to_bytes;
      }
  | Delayed_input ->
      {
        path = versioned Durable_storage_path.delayed_input;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Single_tx_input ->
      {
        path = versioned Durable_storage_path.Single_tx.input_tx;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Assemble_block_input ->
      {
        path = versioned Durable_storage_path.Assemble_block.input;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Chain_id ->
      {
        path = static Durable_storage_path.chain_id;
        decode = (fun bytes -> Ok (L2_types.Chain_id.decode_le bytes));
        encode = (fun (L2_types.Chain_id z) -> Z.to_bits z |> Bytes.of_string);
      }
  | Michelson_runtime_chain_id ->
      {
        path = static Durable_storage_path.michelson_runtime_chain_id;
        decode = (fun bytes -> Ok (L2_types.Chain_id.decode_be bytes));
        encode = (fun (L2_types.Chain_id z) -> Z.to_bits z |> Bytes.of_string);
      }
  | Kernel_version ->
      {
        path = static Durable_storage_path.kernel_version;
        decode = (fun bytes -> Ok (Bytes.to_string bytes));
        encode = String.to_bytes;
      }
  | Kernel_root_hash ->
      {
        path = static Durable_storage_path.kernel_root_hash;
        decode = (fun bytes -> Ok (Bytes.to_string bytes));
        encode = String.to_bytes;
      }
  | Minimum_base_fee_per_gas ->
      {
        path = static Durable_storage_path.minimum_base_fee_per_gas;
        decode = (fun bytes -> Ok (Helpers.decode_z_le bytes));
        encode = (fun z -> Z.to_bits z |> Bytes.of_string);
      }
  | Da_fee_per_byte ->
      {
        path = static Durable_storage_path.da_fee_per_byte;
        decode = (fun bytes -> Ok (decode_number_le bytes));
        encode = encode_u256_le;
      }
  | Maximum_gas_per_transaction ->
      {
        path = static Durable_storage_path.maximum_gas_per_transaction;
        decode = (fun bytes -> Ok (decode_number_le bytes));
        encode = encode_u256_le;
      }
  | Backlog ->
      {
        path = static Durable_storage_path.backlog;
        decode =
          (fun bytes -> Ok (Z.of_int64_unsigned (Bytes.get_int64_le bytes 0)));
        encode =
          (fun z ->
            let buf = Bytes.create 8 in
            Bytes.set_int64_le buf 0 (Z.to_int64 z) ;
            buf);
      }
  | Kernel_upgrade ->
      {
        path = static Durable_storage_path.kernel_upgrade;
        decode =
          (fun bytes ->
            Option.to_result
              ~none:[Exn (Failure "invalid Upgrade encoding")]
              (Evm_events.Upgrade.of_bytes bytes));
        encode = Evm_events.Upgrade.to_bytes;
      }
  | Sequencer_pool_address ->
      {
        path = static Durable_storage_path.sequencer_pool_address;
        decode =
          (fun bytes ->
            Ok (Address (Hex.of_bytes bytes |> Hex.show |> hex_of_string)));
        encode = (fun (Address h) -> encode_hex h);
      }
  | Multichain_flag ->
      {
        path = static Durable_storage_path.Feature_flags.multichain;
        decode = (fun _bytes -> Ok true);
        encode = (fun _b -> Bytes.of_string "\001");
      }
  | Account_info address ->
      {
        path = static (Durable_storage_path.Accounts.info address);
        decode =
          (fun bytes ->
            Option.to_result
              ~none:[Exn (Failure "invalid AccountInfo encoding")]
              (AccountInfo.decode_opt bytes));
        encode = AccountInfo.encode;
      }
  | Account_balance address ->
      {
        path = static (Durable_storage_path.Accounts.balance address);
        decode = (fun bytes -> Ok (decode_number_le bytes));
        encode = encode_u256_le;
      }
  | Account_nonce address ->
      {
        path = static (Durable_storage_path.Accounts.nonce address);
        decode = (fun bytes -> Ok (decode_number_le bytes));
        encode = encode_u64_le;
      }
  | Account_code address ->
      {
        path = static (Durable_storage_path.Accounts.code address);
        decode = decode_hex;
        encode = encode_hex;
      }
  | Account_storage (address, index) ->
      {
        path = static (Durable_storage_path.Accounts.storage address index);
        decode = decode_hex;
        encode = encode_hex;
      }
  | Code_value code_hash ->
      {
        path = static (Durable_storage_path.Code.code code_hash);
        decode = decode_hex;
        encode = encode_hex;
      }
  | Trace_input ->
      {
        path = static Durable_storage_path.Trace.input;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Maximum_allowed_ticks ->
      {
        path = static "/evm/maximum_allowed_ticks";
        decode = (fun bytes -> Ok (Bytes.get_int64_le bytes 0));
        encode = encode_le_int64;
      }
  | Kernel_boot_wasm ->
      {
        path = static "/kernel/boot.wasm";
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Kernel_verbosity ->
      {
        path = static Durable_storage_path.kernel_verbosity;
        decode =
          (fun bytes ->
            Ok
              (match Bytes.get_uint8 bytes 0 with
              | 0 -> Events.Fatal
              | 1 -> Events.Error
              | 2 -> Events.Info
              | _ -> Events.Debug));
        encode =
          (fun level ->
            let v =
              match level with
              | Events.Debug -> 3
              | Events.Info -> 2
              | Events.Error -> 1
              | Events.Fatal -> 0
            in
            let buf = Bytes.make 1 '\000' in
            Bytes.set_uint8 buf 0 v ;
            buf);
      }
  | Tezosx_simulation_input ->
      {
        path = static Durable_storage_path.Tezosx_simulation.input;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Raw_path key ->
      {path = static key; decode = (fun bytes -> Ok bytes); encode = Fun.id}
  | Current_block_number chain_family ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path = static (Durable_storage_path.Block.current_number ~root);
        decode = (fun bytes -> Ok (Qty (Bytes.to_string bytes |> Z.of_bits)));
        encode = (fun (Qty z) -> Z.to_bits z |> Bytes.of_string);
      }
  | Delayed_inbox ->
      {
        path = static Durable_storage_path.delayed_inbox;
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Evm_events_dir ->
      {
        path = static Durable_storage_path.Evm_events.events;
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Delayed_transaction tx_hash ->
      {
        path =
          static (Durable_storage_path.Delayed_transaction.transaction tx_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Delayed_transaction_hashes ->
      {
        path = static Durable_storage_path.Delayed_transaction.hashes;
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Reboot_counter ->
      {
        path = static Durable_storage_path.reboot_counter;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Current_block_hash chain_family ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path = static (Durable_storage_path.Block.current_hash ~root);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Current_block chain_family ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path = static (Durable_storage_path.Block.current_block ~root);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Block_by_hash (chain_family, block_hash) ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path = static (Durable_storage_path.Block.by_hash ~root block_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Current_receipts chain_family ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path = static (Durable_storage_path.Block.current_receipts ~root);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Current_transactions_objects chain_family ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path =
          static (Durable_storage_path.Block.current_transactions_objects ~root);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Transaction_receipt tx_hash ->
      {
        path = static (Durable_storage_path.Transaction_receipt.receipt tx_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Transaction_object tx_hash ->
      {
        path = static (Durable_storage_path.Transaction_object.object_ tx_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Block_by_number (chain_family, level) ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      {
        path =
          static
            (Durable_storage_path.Indexes.block_by_number ~root (Nth level));
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Michelson_to_evm_gas_multiplier ->
      {
        path = static Durable_storage_path.michelson_to_evm_gas_multiplier;
        decode = (fun bytes -> Ok (Bytes.get_int64_le bytes 0));
        encode = encode_le_int64;
      }
  | Account_code_hash address ->
      {
        path = static (Durable_storage_path.Accounts.code_hash address);
        decode =
          (fun bytes ->
            Ok (Hash (Hex.of_bytes bytes |> Hex.show |> hex_of_string)));
        encode =
          (fun (Hash (Hex h)) ->
            match Hex.to_bytes (`Hex h) with Some b -> b | None -> Bytes.empty);
      }
  | Blueprint_chunk (blueprint_number, chunk_index) ->
      {
        path =
          static
            (Durable_storage_path.Blueprint.chunk
               ~blueprint_number
               ~chunk_index);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Blueprint_nb_chunks blueprint_number ->
      {
        path =
          static (Durable_storage_path.Blueprint.nb_chunks ~blueprint_number);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Blueprint_current_generation ->
      {
        path = static Durable_storage_path.Blueprint.current_generation;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Blueprint_generation blueprint_number ->
      {
        path =
          static (Durable_storage_path.Blueprint.generation ~blueprint_number);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Evm_events_length ->
      {
        path = static Durable_storage_path.Evm_events.length;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Evm_events_nth i ->
      {
        path = static (Durable_storage_path.Evm_events.nth_event i);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_root_indexed transaction_hash ->
      {
        path =
          static
            (Durable_storage_path.Trace.root_indexed_by_hash ~transaction_hash);
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Trace_logs_length transaction_hash ->
      {
        path = static (Durable_storage_path.Trace.logs_length ~transaction_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_opcode (transaction_hash, i) ->
      {
        path = static (Durable_storage_path.Trace.opcode ~transaction_hash i);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_output_gas transaction_hash ->
      {
        path = static (Durable_storage_path.Trace.output_gas ~transaction_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_output_failed transaction_hash ->
      {
        path =
          static (Durable_storage_path.Trace.output_failed ~transaction_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_output_return_value transaction_hash ->
      {
        path =
          static
            (Durable_storage_path.Trace.output_return_value ~transaction_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_call_trace (transaction_hash, i) ->
      {
        path = static (Durable_storage_path.Trace.call_trace ~transaction_hash i);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Trace_call_trace_length transaction_hash ->
      {
        path =
          static
            (Durable_storage_path.Trace.call_trace_length ~transaction_hash);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Chain_family_config chain_id ->
      {
        path =
          static
            (Durable_storage_path.Chain_configuration.chain_family chain_id);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Block_header_current ->
      {
        path = static Durable_storage_path.BlockHeader.current;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Transaction_receipts_dir ->
      {
        path = static Durable_storage_path.Transaction_receipt.receipts;
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Transaction_objects_dir ->
      {
        path = static Durable_storage_path.Transaction_object.objects;
        decode = (fun _bytes -> Ok ());
        encode = (fun () -> Bytes.empty);
      }
  | Safe_current_receipts ->
      {
        path =
          static
            (Durable_storage_path.Block.current_receipts
               ~root:Durable_storage_path.etherlink_safe_root);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Tezosx_entrypoints_input ->
      {
        path = static Durable_storage_path.Tezosx_entrypoints.input;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Tezosx_entrypoints_result ->
      {
        path = static Durable_storage_path.Tezosx_entrypoints.result;
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Tezos_account_info pkh ->
      {
        path =
          static
            ("/evm/world_state/eth_accounts/tezos/"
            ^ Signature.V2.Public_key_hash.to_b58check pkh
            ^ "/info");
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }
  | Tezos_ethereum_alias pkh ->
      let (Address (Hex alias)) =
        Tezosx.Ethereum_runtime.generate_alias
          (Signature.V2.Public_key_hash.to_b58check pkh)
      in
      {
        path =
          static
            ("/evm/world_state/eth_accounts/tezos/native/ethereum/0x" ^ alias);
        decode = (fun bytes -> Ok bytes);
        encode = Fun.id;
      }

let storage_version state =
  let open Lwt_result_syntax in
  let decode bytes = Helpers.decode_z_le bytes |> Z.to_int in
  (* Try new /base/ path first, fall back to legacy /evm/ path. *)
  let*! bytes =
    inspect_durable state Durable_storage_path.storage_version_base
  in
  match bytes with
  | Some bytes -> return (decode bytes)
  | None -> (
      let*! bytes =
        inspect_durable state Durable_storage_path.storage_version_legacy
      in
      match bytes with Some bytes -> return (decode bytes) | None -> return 0)

let read (type a) (p : a path) (state : state) : a tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let*! bytes_opt = inspect_durable state r.path in
  match bytes_opt with
  | Some bytes ->
      let*? v = r.decode bytes in
      return v
  | None ->
      failwith
        "No value found under %s (storage_version: %d)"
        r.path
        storage_version

let read_opt (type a) (p : a path) (state : state) : a option tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let*! bytes_opt = inspect_durable state r.path in
  match bytes_opt with
  | Some bytes ->
      let*? v = r.decode bytes in
      return_some v
  | None -> return_none

let write (type a) (p : a path) (value : a) (state : state) :
    state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let encoded = r.encode value in
  let*! state =
    modify_durable ~key:r.path ~value:(Bytes.to_string encoded) state
  in
  return state

let delete (type a) (p : a path) (state : state) : state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let*! state =
    delete_durable ~kind:Tezos_scoru_wasm.Durable.Value state r.path
  in
  return state

let delete_dir (type a) (p : a path) (state : state) : state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let*! state =
    delete_durable ~kind:Tezos_scoru_wasm.Durable.Directory state r.path
  in
  return state

let exists (type a) (p : a path) (state : state) : bool tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let*! b = exists_durable state r.path in
  return b

let subkeys (type a) (p : a path) (state : state) : string trace tzresult Lwt.t
    =
  let open Lwt_result_syntax in
  let* storage_version = storage_version state in
  let r = resolve p ~storage_version in
  let*! keys = subkeys_durable state r.path in
  return keys
