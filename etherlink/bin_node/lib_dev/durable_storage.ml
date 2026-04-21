(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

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

(* Typed path GADT *)

(** EVM VM versions writable to durable storage by the installer. Lives
    here (rather than [Kernel_config]) so the typed GADT below can carry
    its own encoder without creating a dependency cycle. *)
type evm_version = Shanghai | Cancun | Prague | Osaka

type _ path =
  | Raw_path : string -> bytes path
  | Chain_id : L2_types.chain_id path
  | Michelson_runtime_chain_id : L2_types.chain_id path
  | Kernel_version : string path
  | Kernel_root_hash : Ethereum_types.hex path
  | Multichain_flag : unit path
  | Sequencer_key : Signature.Public_key.t path
  | Chain_config_family : L2_types.chain_id -> L2_types.ex_chain_family path
  | Tezosx_feature_flag : Tezosx.runtime -> unit path
  | Michelson_runtime_sunrise_level : Ethereum_types.quantity path
  | Current_block_number :
      _ L2_types.chain_family
      -> Ethereum_types.quantity path
  (* {1 Installer-config paths consumed by [Kernel_config.make].}

     The GADT is the single place where each key's durable-storage
     path and its encoder are defined. *)
  | Ticketer : string path
  | Admin : string path
  | Delayed_bridge : string path
  | Sequencer_governance : string path
  | Kernel_governance : string path
  | Kernel_security_governance : string path
  | Delayed_inbox_timeout : int64 path
  | Delayed_inbox_min_levels : int64 path
  | Maximum_allowed_ticks : int64 path
  | Maximum_gas_per_transaction : int64 path
  | Max_blueprint_lookahead_in_seconds : int64 path
  | Sequencer_pool_address : Ethereum_types.hex path
  | Remove_whitelist : unit path
  | Minimum_base_fee_per_gas : Z.t path
  | Michelson_to_evm_gas_multiplier : int64 path
  | Da_fee_per_byte : Z.t path
  | Evm_version : evm_version path
  | Chain_ids : L2_types.chain_id list path
  | Max_delayed_inbox_blueprint_length : int path
  | Dal_slots : int list path
  | Dal_publishers_whitelist : Signature.Public_key_hash.t list path
  (* Feature flags *)
  | Fa_bridge_feature_flag : unit path
  | Dal_feature_flag : unit path
  | Disable_legacy_dal_signals_feature_flag : unit path
  | Michelson_gas_refund_feature_flag : unit path
  | Revm_feature_flag_legacy : unit path
  | Fast_withdrawal_feature_flag_legacy : unit path
  | Fast_fa_withdrawal_feature_flag_legacy : unit path
  (* Per-account / per-contract installer writes *)
  | Eth_account_balance : Ethereum_types.address -> Z.t path
  | Eth_account_code : Ethereum_types.address -> bytes path
  | Tezos_account_info :
      Signature.V2.Public_key_hash.t
      -> Tezosx.Tezos_runtime.account_info path
  | Tezosx_alias_mapping : Signature.V2.Public_key_hash.t -> unit path
  | Tezos_contract_balance : Tezos_types.Contract.t -> Tezos_types.Tez.t path
  | Tezos_contract_code_data : Tezos_types.Contract.t -> bytes path
  | Tezos_contract_code_len : Tezos_types.Contract.t -> int path
  | Tezos_contract_storage_data : Tezos_types.Contract.t -> bytes path
  | Tezos_contract_storage_len : Tezos_types.Contract.t -> int path
  | Big_map_next_id : Z.t path

type 'a resolved = {
  path : string;
  decode : bytes -> 'a tzresult;
  encode : 'a -> string;
}

type 'a resolution =
  | Static of 'a resolved
  | Versioned of (storage_version:int -> 'a resolved)

(** {2 Encoder helpers for installer-config writes.} *)

let encode_z_padded_u256_le z =
  Ethereum_types.encode_u256_le (Qty z) |> Bytes.unsafe_to_string

let encode_i64_le i =
  let b = Bytes.make 8 '\000' in
  Bytes.set_int64_le b 0 i ;
  Bytes.unsafe_to_string b

let decode_i64_le bytes =
  if Bytes.length bytes < 8 then 0L else Bytes.get_int64_le bytes 0

let encode_evm_version = function
  | Shanghai -> encode_z_padded_u256_le Z.zero
  | Cancun -> encode_z_padded_u256_le Z.one
  | Prague -> encode_z_padded_u256_le (Z.of_int 2)
  | Osaka -> encode_z_padded_u256_le (Z.of_int 3)

let decode_evm_version bytes =
  let z = Helpers.decode_z_le bytes in
  if Z.equal z Z.zero then Shanghai
  else if Z.equal z Z.one then Cancun
  else if Z.equal z (Z.of_int 2) then Prague
  else Osaka

let encode_chain_ids chain_ids =
  let open Rlp in
  let items =
    List.map
      (fun chain_id ->
        Value (Bytes.of_string (L2_types.Chain_id.to_string chain_id)))
      chain_ids
  in
  Rlp.encode (List items) |> Bytes.unsafe_to_string

let encode_dal_slots slots =
  String.init (List.length slots) (fun i ->
      let v = Stdlib.List.nth slots i in
      Char.chr v)

let encode_dal_publishers_whitelist pkhs =
  let open Rlp in
  let items =
    List.map
      (fun pkh ->
        let binary =
          Data_encoding.Binary.to_bytes_exn
            Signature.Public_key_hash.encoding
            pkh
        in
        Value binary)
      pkhs
  in
  Rlp.encode (List items) |> Bytes.unsafe_to_string

let encode_length_n n =
  Data_encoding.Binary.to_string_exn Data_encoding.n (Z.of_int n)

(** Hex-encoded binary representation of a [Tezos_types.Contract.t]. Used
    as the tail of Michelson contract paths. Duplicated from
    [Tezlink_durable_storage.Path.to_path] to avoid a module dependency
    cycle (Tezlink_durable_storage depends on this module for
    read operations). *)
let hex_of_contract contract =
  let raw =
    Data_encoding.Binary.to_bytes_exn Tezos_types.Contract.encoding contract
  in
  let (`Hex s) = Hex.of_bytes raw in
  s

let resolve : type a. a path -> a resolution =
  let infallible_decode decode bytes = Ok (decode bytes) in
  function
  | Raw_path key ->
      Static
        {
          path = key;
          decode = infallible_decode Fun.id;
          encode = Bytes.to_string;
        }
  | Chain_id ->
      Static
        {
          path = Durable_storage_path.chain_id;
          decode = infallible_decode L2_types.Chain_id.decode_le;
          (* Match the installer / kernel format: padded 32-byte LE. *)
          encode = (fun (L2_types.Chain_id z) -> encode_z_padded_u256_le z);
        }
  | Michelson_runtime_chain_id ->
      Static
        {
          path = Durable_storage_path.michelson_runtime_chain_id;
          decode = infallible_decode L2_types.Chain_id.decode_be;
          (* Match Tezos [Chain_id.encoding]: exactly 4 bytes BE. *)
          encode =
            (fun (L2_types.Chain_id z) ->
              let bytes = Bytes.make 4 '\000' in
              let low32 = Z.to_int32 (Z.extract z 0 32) in
              Bytes.set_int32_be bytes 0 low32 ;
              Bytes.unsafe_to_string bytes);
        }
  | Kernel_version ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.kernel_version ~storage_version;
            decode = infallible_decode Bytes.to_string;
            encode = Fun.id;
          })
  | Kernel_root_hash ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.kernel_root_hash ~storage_version;
            decode =
              (fun bytes ->
                let (`Hex s) = Hex.of_bytes bytes in
                Ok (Ethereum_types.Hex s));
            (* The installer stores the raw decoded hash bytes (not the
               "0x"-prefixed hex string). *)
            encode = Ethereum_types.hex_to_bytes;
          })
  | Multichain_flag ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.Feature_flags.enable_multichain
                ~storage_version;
            decode = (fun _bytes -> Ok ());
            encode = (fun () -> "");
          })
  | Sequencer_key ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.sequencer_key ~storage_version;
            decode =
              (fun bytes ->
                Signature.Public_key.of_b58check (Bytes.to_string bytes));
            encode = (fun pk -> Signature.Public_key.to_b58check pk);
          })
  | Chain_config_family cid ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.Chain_configuration.chain_family
                ~storage_version
                cid;
            decode = L2_types.Chain_family.of_bytes;
            encode =
              (fun (L2_types.Ex_chain_family cf) ->
                L2_types.Chain_family.to_string cf);
          })
  | Tezosx_feature_flag runtime ->
      Versioned
        (fun ~storage_version ->
          let path =
            match runtime with
            | Tezosx.Tezos ->
                Durable_storage_path.Feature_flags.enable_tezos_runtime
                  ~storage_version
          in
          {path; decode = (fun _bytes -> Ok ()); encode = (fun () -> "")})
  | Michelson_runtime_sunrise_level ->
      Static
        {
          path = Durable_storage_path.michelson_runtime_sunrise_level;
          decode =
            infallible_decode (fun bytes ->
                Ethereum_types.Qty (Bytes.to_string bytes |> Z.of_bits));
          encode = (fun (Ethereum_types.Qty z) -> Z.to_bits z);
        }
  | Current_block_number chain_family ->
      let root = Durable_storage_path.root_of_chain_family chain_family in
      Static
        {
          path = Durable_storage_path.Block.current_number ~root;
          decode =
            infallible_decode (fun bytes ->
                Ethereum_types.Qty (Bytes.to_string bytes |> Z.of_bits));
          encode = (fun (Ethereum_types.Qty z) -> Z.to_bits z);
        }
  (* {1 Installer-config resolvers.}

     These branches are currently write-only (consumed by
     [install_instr] in [Kernel_config.make]); [decode] remains defined
     so the resolver type stays uniform, but reads aren't performed
     against installer-set paths in practice. *)
  | Ticketer ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.ticketer ~storage_version;
            decode = infallible_decode Bytes.to_string;
            encode = Fun.id;
          })
  | Admin ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.admin ~storage_version;
            decode = infallible_decode Bytes.to_string;
            encode = Fun.id;
          })
  | Delayed_bridge ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.delayed_bridge ~storage_version;
            decode = infallible_decode Bytes.to_string;
            encode = Fun.id;
          })
  | Sequencer_governance ->
      Static
        {
          path = Durable_storage_path.sequencer_governance;
          decode = infallible_decode Bytes.to_string;
          encode = Fun.id;
        }
  | Kernel_governance ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.kernel_governance ~storage_version;
            decode = infallible_decode Bytes.to_string;
            encode = Fun.id;
          })
  | Kernel_security_governance ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.kernel_security_governance ~storage_version;
            decode = infallible_decode Bytes.to_string;
            encode = Fun.id;
          })
  | Delayed_inbox_timeout ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.delayed_inbox_timeout ~storage_version;
            decode = infallible_decode decode_i64_le;
            encode = encode_i64_le;
          })
  | Delayed_inbox_min_levels ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.delayed_inbox_min_levels ~storage_version;
            decode = infallible_decode decode_i64_le;
            encode = encode_i64_le;
          })
  | Maximum_allowed_ticks ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.maximum_allowed_ticks ~storage_version;
            decode = infallible_decode decode_i64_le;
            encode = encode_i64_le;
          })
  | Maximum_gas_per_transaction ->
      Static
        {
          path = Durable_storage_path.maximum_gas_per_transaction;
          decode = infallible_decode decode_i64_le;
          encode = encode_i64_le;
        }
  | Max_blueprint_lookahead_in_seconds ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.max_blueprint_lookahead_in_seconds
                ~storage_version;
            decode = infallible_decode decode_i64_le;
            encode = encode_i64_le;
          })
  | Sequencer_pool_address ->
      Static
        {
          path = Durable_storage_path.sequencer_pool_address;
          decode =
            (fun bytes ->
              let (`Hex s) = Hex.of_bytes bytes in
              Ok (Ethereum_types.Hex s));
          encode = Ethereum_types.hex_to_bytes;
        }
  | Remove_whitelist ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.remove_whitelist ~storage_version;
            decode = (fun _ -> Ok ());
            encode = (fun () -> "");
          })
  | Minimum_base_fee_per_gas ->
      Static
        {
          path = Durable_storage_path.minimum_base_fee_per_gas;
          decode = infallible_decode Helpers.decode_z_le;
          encode = encode_z_padded_u256_le;
        }
  | Michelson_to_evm_gas_multiplier ->
      Static
        {
          path = Durable_storage_path.michelson_to_evm_gas_multiplier;
          decode = infallible_decode decode_i64_le;
          encode = encode_i64_le;
        }
  | Da_fee_per_byte ->
      Static
        {
          path = Durable_storage_path.da_fee_per_byte;
          decode = infallible_decode Helpers.decode_z_le;
          encode = encode_z_padded_u256_le;
        }
  | Evm_version ->
      Static
        {
          path = Durable_storage_path.evm_version;
          decode = infallible_decode decode_evm_version;
          encode = encode_evm_version;
        }
  | Chain_ids ->
      Static
        {
          path = Durable_storage_path.chain_ids;
          decode =
            (fun _bytes ->
              (* Not used: installer writes only. *)
              Ok []);
          encode = encode_chain_ids;
        }
  | Max_delayed_inbox_blueprint_length ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.max_delayed_inbox_blueprint_length
                ~storage_version;
            decode = infallible_decode (fun _ -> 0);
            encode = (fun n -> Ethereum_types.u16_to_bytes n);
          })
  | Dal_slots ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.dal_slots ~storage_version;
            decode = infallible_decode (fun _ -> []);
            encode = encode_dal_slots;
          })
  | Dal_publishers_whitelist ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.dal_publishers_whitelist ~storage_version;
            decode = infallible_decode (fun _ -> []);
            encode = encode_dal_publishers_whitelist;
          })
  | Fa_bridge_feature_flag ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.Feature_flags.enable_fa_bridge
                ~storage_version;
            decode = (fun _bytes -> Ok ());
            encode = (fun () -> "");
          })
  | Dal_feature_flag ->
      Versioned
        (fun ~storage_version ->
          {
            path = Durable_storage_path.Feature_flags.enable_dal ~storage_version;
            decode = (fun _bytes -> Ok ());
            encode = (fun () -> "");
          })
  | Disable_legacy_dal_signals_feature_flag ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.Feature_flags.disable_legacy_dal_signals
                ~storage_version;
            decode = (fun _bytes -> Ok ());
            encode = (fun () -> "");
          })
  | Michelson_gas_refund_feature_flag ->
      Versioned
        (fun ~storage_version ->
          {
            path =
              Durable_storage_path.Feature_flags.enable_michelson_gas_refund
                ~storage_version;
            decode = (fun _bytes -> Ok ());
            encode = (fun () -> "");
          })
  | Revm_feature_flag_legacy ->
      Static
        {
          path = Durable_storage_path.Feature_flags.enable_revm_legacy;
          decode = (fun _bytes -> Ok ());
          encode = (fun () -> "");
        }
  | Fast_withdrawal_feature_flag_legacy ->
      Static
        {
          path = Durable_storage_path.Feature_flags.enable_fast_withdrawal_legacy;
          decode = (fun _bytes -> Ok ());
          encode = (fun () -> "");
        }
  | Fast_fa_withdrawal_feature_flag_legacy ->
      Static
        {
          path =
            Durable_storage_path.Feature_flags.enable_fast_fa_withdrawal_legacy;
          decode = (fun _bytes -> Ok ());
          encode = (fun () -> "");
        }
  | Eth_account_balance address ->
      Static
        {
          path = Durable_storage_path.Accounts.balance address;
          decode = infallible_decode Helpers.decode_z_le;
          encode = encode_z_padded_u256_le;
        }
  | Eth_account_code address ->
      Static
        {
          path = Durable_storage_path.Accounts.code address;
          decode = infallible_decode Fun.id;
          encode = Bytes.unsafe_to_string;
        }
  | Tezos_account_info pkh ->
      Static
        {
          path = Durable_storage_path.Tezosx_accounts.info_path pkh;
          decode = Tezosx.Tezos_runtime.decode_account_info;
          encode =
            (fun info ->
              Tezosx.Tezos_runtime.encode_account_info info
              |> Bytes.unsafe_to_string);
        }
  | Tezosx_alias_mapping pkh ->
      let alias =
        Tezosx.Ethereum_runtime.generate_alias
          (Signature.V2.Public_key_hash.to_b58check pkh)
      in
      Static
        {
          path = Durable_storage_path.Tezosx_accounts.alias_path alias;
          decode = (fun _bytes -> Ok ());
          encode =
            (fun () ->
              Tezosx.Foreign_address.encode (`Tezos pkh)
              |> Bytes.unsafe_to_string);
        }
  | Tezos_contract_balance contract ->
      Static
        {
          path =
            Durable_storage_path.Tezos_contract.balance
              ~hex_contract_path:(hex_of_contract contract);
          decode =
            (fun bytes ->
              Data_encoding.Binary.of_bytes Tezos_types.Tez.encoding bytes
              |> Result.map_error (fun _ ->
                     [error_of_fmt "tez decoding failed"]));
          encode = Data_encoding.Binary.to_string_exn Tezos_types.Tez.encoding;
        }
  | Tezos_contract_code_data contract ->
      Static
        {
          path =
            Durable_storage_path.Tezos_contract.code
              ~hex_contract_path:(hex_of_contract contract);
          decode = infallible_decode Fun.id;
          encode = Bytes.unsafe_to_string;
        }
  | Tezos_contract_code_len contract ->
      Static
        {
          path =
            Durable_storage_path.Tezos_contract.code_len
              ~hex_contract_path:(hex_of_contract contract);
          decode = infallible_decode (fun _ -> 0);
          encode = encode_length_n;
        }
  | Tezos_contract_storage_data contract ->
      Static
        {
          path =
            Durable_storage_path.Tezos_contract.storage
              ~hex_contract_path:(hex_of_contract contract);
          decode = infallible_decode Fun.id;
          encode = Bytes.unsafe_to_string;
        }
  | Tezos_contract_storage_len contract ->
      Static
        {
          path =
            Durable_storage_path.Tezos_contract.storage_len
              ~hex_contract_path:(hex_of_contract contract);
          decode = infallible_decode (fun _ -> 0);
          encode = encode_length_n;
        }
  | Big_map_next_id ->
      Static
        {
          path = Durable_storage_path.big_map_next_id;
          decode = infallible_decode Helpers.decode_z_le;
          encode = Data_encoding.Binary.to_string_exn Data_encoding.z;
        }

let storage_version state =
  let open Lwt_result_syntax in
  let decode bytes = Helpers.decode_z_le bytes |> Z.to_int in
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

let resolve_with_state (type a) (p : a path) (state : Pvm.State.t) :
    a resolved tzresult Lwt.t =
  let open Lwt_result_syntax in
  match resolve p with
  | Static r -> return r
  | Versioned f ->
      let* sv = storage_version state in
      return (f ~storage_version:sv)

let resolve_at_version (type a) (p : a path) ~storage_version : a resolved =
  match resolve p with Static r -> r | Versioned f -> f ~storage_version

let install_instr (type a) (p : a path) ~storage_version (v : a) :
    Installer_config.instr =
  let r = resolve_at_version p ~storage_version in
  Installer_config.make ~key:r.path ~value:(r.encode v)

let install_instr_opt (type a) (p : a path) ~storage_version (v_opt : a option)
    : Installer_config.instr list =
  match v_opt with None -> [] | Some v -> [install_instr p ~storage_version v]

let read (type a) (p : a path) (state : Pvm.State.t) : a tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let*! bytes_opt = inspect_durable state r.path in
  match bytes_opt with
  | Some bytes ->
      let*? v = r.decode bytes in
      return v
  | None -> failwith "No value found under %s" r.path

let read_opt (type a) (p : a path) (state : Pvm.State.t) :
    a option tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let*! bytes_opt = inspect_durable state r.path in
  match bytes_opt with
  | Some bytes ->
      let*? v = r.decode bytes in
      return_some v
  | None -> return_none

let write (type a) (p : a path) (value : a) (state : Pvm.State.t) :
    Pvm.State.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let encoded = r.encode value in
  let*! state = modify_durable ~key:r.path ~value:encoded state in
  return state

let delete (type a) (p : a path) (state : Pvm.State.t) :
    Pvm.State.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let*! state =
    delete_durable ~kind:Tezos_scoru_wasm.Durable.Value state r.path
  in
  return state

let delete_dir (type a) (p : a path) (state : Pvm.State.t) :
    Pvm.State.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let*! state =
    delete_durable ~kind:Tezos_scoru_wasm.Durable.Directory state r.path
  in
  return state

let exists (type a) (p : a path) (state : Pvm.State.t) : bool tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let*! b = exists_durable state r.path in
  return b

let subkeys (type a) (p : a path) (state : Pvm.State.t) :
    string trace tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* r = resolve_with_state p state in
  let*! keys = subkeys_durable state r.path in
  return keys

let list_runtimes state =
  let open Lwt_result_syntax in
  let check_runtime r =
    let* enabled = read_opt (Tezosx_feature_flag r) state in
    if Option.is_some enabled then return @@ Some r else return None
  in
  List.filter_map_ep check_runtime Tezosx.known_runtimes

exception Invalid_block_structure of string

let inspect_durable_and_decode_opt state path decode =
  let open Lwt_result_syntax in
  let* bytes = read_opt (Raw_path path) state in
  match bytes with
  | Some bytes -> return_some (decode bytes)
  | None -> return_none

let inspect_durable_and_decode_default ~default state path decode =
  let open Lwt_result_syntax in
  let* res_opt = inspect_durable_and_decode_opt state path decode in
  match res_opt with Some res -> return res | None -> return default

let inspect_durable_and_decode state path decode =
  let open Lwt_result_syntax in
  let* res_opt = inspect_durable_and_decode_opt state path decode in
  match res_opt with
  | Some res -> return res
  | None -> failwith "No value found under %s" path

let l2_minimum_base_fee_per_gas state chain_id =
  let open Lwt_result_syntax in
  let* sv = storage_version state in
  inspect_durable_and_decode
    state
    (Durable_storage_path.Chain_configuration.minimum_base_fee_per_gas
       ~storage_version:sv
       chain_id)
    Helpers.decode_z_le

let l2_da_fee_per_byte state chain_id =
  let open Lwt_result_syntax in
  let* sv = storage_version state in
  inspect_durable_and_decode
    state
    (Durable_storage_path.Chain_configuration.da_fee_per_byte
       ~storage_version:sv
       chain_id)
    Helpers.decode_z_le

let l2_maximum_gas_per_transaction state chain_id =
  let open Lwt_result_syntax in
  let* sv = storage_version state in
  inspect_durable_and_decode
    state
    (Durable_storage_path.Chain_configuration.maximum_gas_per_transaction
       ~storage_version:sv
       chain_id)
    Helpers.decode_z_le

let world_state state chain_id =
  let open Lwt_result_syntax in
  let* sv = storage_version state in
  inspect_durable_and_decode
    state
    (Durable_storage_path.Chain_configuration.world_state
       ~storage_version:sv
       chain_id)
    Bytes.to_string
