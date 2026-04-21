(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(* Re-export the canonical type so [Kernel_config.Shanghai] etc. still
   typecheck for callers while the GADT carries the encoder. *)
type evm_version = Durable_storage.evm_version =
  | Shanghai
  | Cancun
  | Prague
  | Osaka

let make_path = function [] -> "" | l -> "/" ^ String.concat "/" l ^ "/"

let make_instr ?(path_prefix = ["evm"]) ?(convert = Fun.id) arg_opt =
  let path_prefix = make_path path_prefix in
  arg_opt
  |> Option.map (fun (key, value) ->
         Installer_config.make ~key:(path_prefix ^ key) ~value:(convert value))
  |> Option.to_list

let make_l2_config_instr ?(convert = Fun.id) ?(root = "evm") ~l2_chain_id config
    =
  make_instr
    ~path_prefix:[root; "chain_configurations"; l2_chain_id]
    ~convert
    config

let padded_32_le_int_bytes z =
  String.of_bytes @@ Ethereum_types.encode_u256_le (Qty z)

let encode_hexa hexa =
  let hexa = Ethereum_types.hex_of_string hexa in
  Ethereum_types.hex_to_bytes hexa

let parse_z_to_padded_32_le_int_bytes s =
  let z = Z.of_string s in
  padded_32_le_int_bytes z

let le_int64_bytes i =
  let b = Bytes.make 8 '\000' in
  Bytes.set_int64_le b 0 (Int64.of_string i) ;
  String.of_bytes b

module ChainSet = Set.Make (struct
  type t = L2_types.chain_id

  let compare = L2_types.Chain_id.compare
end)

let all_duplicate_chain_ids ~l2_chain_ids =
  let rec aux_same answer seen = function
    | [] -> answer
    | chain_id :: tl when ChainSet.mem chain_id seen ->
        aux_same (ChainSet.add chain_id answer) seen tl
    | chain_id :: tl -> aux_same answer (ChainSet.add chain_id seen) tl
  in
  aux_same ChainSet.empty ChainSet.empty l2_chain_ids

(* This code comes from etherlink/bin_node/config/configuration.ml *)
let warn =
  Format.kasprintf @@ fun s ->
  let reset = Pretty_printing.add_ansi_marking Format.err_formatter in
  Format.eprintf "@{<fg_yellow>[Warning] %s@}@." s ;
  reset ()

let check_for_duplicate ~l2_chain_ids =
  let duplicate_chain_ids = all_duplicate_chain_ids ~l2_chain_ids in
  if not (ChainSet.is_empty duplicate_chain_ids) then
    warn
      "The following chain ids have been provided more than once: %a. Chain \
       IDs must be unique."
      (Format.pp_print_list
         ~pp_sep:(fun ppf () -> Format.fprintf ppf ", ")
         (fun ppf chain_id ->
           Format.fprintf ppf "%s" (L2_types.Chain_id.to_string chain_id)))
      (ChainSet.elements duplicate_chain_ids)

(* When splitting the path given in argument,
   their should be empty string at the start/end of
   the list *)
let clean_path path =
  List.fold_left
    (fun acc l -> if l = "" then acc else l :: acc)
    []
    (List.rev path)

let make_l2 ?(kernel_compat = Constants.Latest) ~eth_bootstrap_balance
    ~tez_bootstrap_balance ?eth_bootstrap_accounts ?tez_bootstrap_accounts
    ?tez_bootstrap_contracts ?minimum_base_fee_per_gas
    ?michelson_to_evm_gas_multiplier ?da_fee_per_byte ?sequencer_pool_address
    ?maximum_gas_per_transaction ?set_account_code ?world_state_path
    ~l2_chain_id ~l2_chain_family ~output () =
  (* Phase 2 of the durable storage reorganization (storage version V53)
     moves /evm/chain_configurations/<id>/* to /base/chain_configurations/<id>/*.
     Match the same gate used by [make] for governance/config keys. *)
  let chain_configurations_root =
    if Constants.(kernel_is_newer ~than:FarfadetR2 kernel_compat) then "base"
    else "evm"
  in
  let make_l2_config_instr ?convert ~l2_chain_id config =
    make_l2_config_instr
      ?convert
      ~root:chain_configurations_root
      ~l2_chain_id
      config
  in
  let world_state_prefix =
    match world_state_path with
    | None -> ["evm"; "world_state"; l2_chain_id]
    | Some (_, value) -> clean_path (String.split_on_char '/' value)
  in
  let eth_bootstrap_accounts =
    match eth_bootstrap_accounts with
    | None -> []
    | Some eth_bootstrap_accounts ->
        let open Ethereum_types in
        let balance = padded_32_le_int_bytes eth_bootstrap_balance in
        List.map
          (fun (Address (Hex address)) ->
            make_instr
              ~path_prefix:(world_state_prefix @ ["eth_accounts"; address])
              (Some ("balance", balance)))
          eth_bootstrap_accounts
        |> List.flatten
  in
  let tez_bootstrap_accounts =
    match tez_bootstrap_accounts with
    | None -> []
    | Some tez_bootstrap_accounts ->
        List.map
          (fun manager ->
            let make_account_field key value converter =
              let path_prefix =
                manager |> Signature.V2.Public_key.hash
                |> Tezos_types.Contract.of_implicit
                |> Tezlink_durable_storage.Path.account
                |> String.split_on_char '/' |> clean_path
              in
              make_instr ~path_prefix (Some (key, converter value))
            in
            make_account_field
              "balance"
              tez_bootstrap_balance
              (Data_encoding.Binary.to_string_exn Tezos_types.Tez.encoding)
            @ make_account_field
                "manager"
                (Tezos_types.Manager.Public_key manager)
                (Data_encoding.Binary.to_string_exn
                   Tezos_types.Manager.encoding)
            @ make_account_field
                "counter"
                Z.zero
                (Data_encoding.Binary.to_string_exn Data_encoding.n))
          tez_bootstrap_accounts
        |> List.flatten
  in
  let tez_bootstrap_contracts =
    match tez_bootstrap_contracts with
    | None -> []
    | Some contracts ->
        contracts
        |> List.map (fun (address, script, storage) ->
               let encode_len (s : string) =
                 s |> String.length |> Z.of_int
                 |> Data_encoding.Binary.to_string_exn Data_encoding.n
               in

               let encode_hexa_with_len x =
                 let encoded = encode_hexa x in
                 let encoded_len = encode_len encoded in
                 (encoded, encoded_len)
               in

               let path_prefix =
                 address |> Tezlink_durable_storage.Path.account
                 |> String.split_on_char '/' |> clean_path
               in

               let encoded_balance =
                 Data_encoding.Binary.to_string_exn
                   Tezos_types.Tez.encoding
                   tez_bootstrap_balance
               in

               let encoded_script, encoded_script_len =
                 encode_hexa_with_len script
               in
               let encoded_storage, encoded_storage_len =
                 encode_hexa_with_len storage
               in

               let instr key value =
                 make_instr ~path_prefix (Some (key, value))
               in

               [
                 ("balance", encoded_balance);
                 ("data/code", encoded_script);
                 ("len/code", encoded_script_len);
                 ("data/storage", encoded_storage);
                 ("len/storage", encoded_storage_len);
               ]
               |> List.concat_map (fun (k, v) -> instr k v))
        |> List.flatten
  in

  let set_account_code =
    match set_account_code with
    | None -> []
    | Some set_account_codes ->
        List.map
          (fun (address, code) ->
            make_instr
              ~convert:encode_hexa
              ~path_prefix:(world_state_prefix @ ["eth_accounts"; address])
              (Some ("code", code)))
          set_account_codes
        |> List.flatten
  in

  (* We initialize the big map id counter to 4 because Liquidity Baking bootstrap contracts use 4 big maps. *)
  let first_big_map_id = Z.of_int 4 in
  let set_first_big_map_id =
    let path_prefix =
      Tezlink_durable_storage.Path.big_map |> String.split_on_char '/'
      |> clean_path
    in
    let set : type f. f L2_types.chain_family -> _ = function
      | L2_types.Michelson ->
          make_instr
            ~path_prefix
            (Some
               ( "next_id",
                 Data_encoding.Binary.to_string_exn
                   Data_encoding.z
                   first_big_map_id ))
      | L2_types.EVM -> []
    in
    set l2_chain_family
  in

  let config_instrs =
    (* These configuration parameter will not be stored in the world_state of an l2 chain but are parameter for an l2 chain *)
    (* To do so we put them into another path /evm/config/<l2_chain_id> *)
    make_l2_config_instr
      ~l2_chain_id
      ~convert:parse_z_to_padded_32_le_int_bytes
      minimum_base_fee_per_gas
    @ make_l2_config_instr
        ~l2_chain_id
        ~convert:le_int64_bytes
        michelson_to_evm_gas_multiplier
    @ make_l2_config_instr
        ~l2_chain_id
        ~convert:parse_z_to_padded_32_le_int_bytes
        da_fee_per_byte
    @ make_l2_config_instr
        ~l2_chain_id
        ~convert:le_int64_bytes
        maximum_gas_per_transaction
    @ make_l2_config_instr
        ~l2_chain_id
        (Some
           ("chain_family", l2_chain_family |> L2_types.Chain_family.to_string))
    @ make_l2_config_instr ~l2_chain_id world_state_path
  in
  let world_state_instrs =
    make_instr
      ~convert:(fun addr ->
        match Misc.normalize_hex addr with
        | Ok (`Hex hex) -> hex
        | Error _ -> raise (Invalid_argument "sequencer_pool_address"))
      ~path_prefix:world_state_prefix
      sequencer_pool_address
    @ eth_bootstrap_accounts @ tez_bootstrap_accounts @ tez_bootstrap_contracts
    @ set_account_code @ set_first_big_map_id
  in
  Installer_config.to_file (config_instrs @ world_state_instrs) ~output

(** Convert a Tezos [Chain_id.t] (4-byte fixed) to [L2_types.chain_id]
    (arbitrary-precision [Z.t]) so it can flow through the
    [Durable_storage] GADT. The GADT's [Michelson_runtime_chain_id]
    encoder round-trips by padding the BE representation back to 4
    bytes. *)
let l2_chain_id_of_tezos chain_id =
  chain_id
  |> Data_encoding.Binary.to_bytes_exn Chain_id.encoding
  |> L2_types.Chain_id.decode_be

let make ?(storage_version = Int.max_int) ~eth_bootstrap_balance ?l2_chain_ids
    ?eth_bootstrap_accounts ?kernel_root_hash ?chain_id
    ?michelson_runtime_chain_id ?sequencer ?delayed_bridge ?ticketer ?admin
    ?sequencer_governance ?kernel_governance ?kernel_security_governance
    ?minimum_base_fee_per_gas ?michelson_to_evm_gas_multiplier ?da_fee_per_byte
    ?delayed_inbox_timeout ?delayed_inbox_min_levels ?sequencer_pool_address
    ?maximum_allowed_ticks ?maximum_gas_per_transaction
    ?max_blueprint_lookahead_in_seconds ?remove_whitelist ?enable_fa_bridge
    ?enable_revm ?enable_dal ?dal_slots ?dal_publishers_whitelist
    ?disable_legacy_dal_signals ?enable_fast_withdrawal
    ?enable_fast_fa_withdrawal ?enable_multichain ?enable_michelson_gas_refund
    ?set_account_code ?max_delayed_inbox_blueprint_length ?evm_version
    ?(with_runtimes = []) ?tez_bootstrap_accounts ~tez_bootstrap_balance
    ?tez_bootstrap_contracts ~output () =
  let install path v =
    Durable_storage.install_instr_opt path ~storage_version v
  in
  let install_one path v =
    [Durable_storage.install_instr path ~storage_version v]
  in
  let l2_chain_ids_opt =
    Option.map
      (fun ids ->
        check_for_duplicate ~l2_chain_ids:ids ;
        ids)
      l2_chain_ids
  in
  let eth_bootstrap_accounts_instrs =
    match eth_bootstrap_accounts with
    | None -> []
    | Some accounts ->
        List.concat_map
          (fun addr ->
            install_one
              (Durable_storage.Eth_account_balance addr)
              eth_bootstrap_balance)
          accounts
  in
  let tez_bootstrap_accounts_instrs =
    match tez_bootstrap_accounts with
    | None -> []
    | Some managers ->
        List.concat_map
          (fun manager ->
            let pkh = Signature.V2.Public_key.hash manager in
            let info =
              Tezosx.Tezos_runtime.
                {
                  balance = tez_bootstrap_balance;
                  nonce = 0L;
                  public_key = Some manager;
                }
            in
            install_one (Durable_storage.Tezos_account_info pkh) info
            @ install_one (Durable_storage.Tezosx_alias_mapping pkh) ())
          managers
  in
  let tez_bootstrap_contracts_instrs =
    match tez_bootstrap_contracts with
    | None -> []
    | Some contracts ->
        List.concat_map
          (fun (address, code, storage) ->
            install_one
              (Durable_storage.Tezos_contract_balance address)
              tez_bootstrap_balance
            @ install_one
                (Durable_storage.Tezos_contract_code_data address)
                code
            @ install_one
                (Durable_storage.Tezos_contract_code_len address)
                (Bytes.length code)
            @ install_one
                (Durable_storage.Tezos_contract_storage_data address)
                storage
            @ install_one
                (Durable_storage.Tezos_contract_storage_len address)
                (Bytes.length storage))
          contracts
  in
  let set_account_code_instrs =
    match set_account_code with
    | None -> []
    | Some entries ->
        List.concat_map
          (fun (addr, code) ->
            install_one (Durable_storage.Eth_account_code addr) code)
          entries
  in
  let first_big_map_id_instrs =
    (* Liquidity Baking bootstrap contracts use 4 big maps, so the
       counter starts at 4 to avoid collisions. *)
    if List.mem ~equal:( = ) Tezosx.Tezos with_runtimes then
      install_one Durable_storage.Big_map_next_id (Z.of_int 4)
    else []
  in
  let with_runtimes_instrs =
    List.concat_map
      (fun runtime ->
        install_one (Durable_storage.Tezosx_feature_flag runtime) ())
      with_runtimes
  in
  let feature_flags_in_base =
    Storage_version.feature_flags_in_base ~storage_version
  in
  (* The three legacy-only flags below are ignored by V54+ kernels: revm
     and fast withdrawals became unconditional, so the legacy path is
     dropped entirely. *)
  let install_legacy_only path v =
    if feature_flags_in_base then [] else install path v
  in
  let open Durable_storage in
  let instrs =
    install Ticketer ticketer
    @ install Sequencer_key sequencer
    @ install Kernel_root_hash kernel_root_hash
    @ install Chain_id (Option.map (fun z -> L2_types.Chain_id z) chain_id)
    @ install
        Michelson_runtime_chain_id
        (Option.map l2_chain_id_of_tezos michelson_runtime_chain_id)
    @ install Delayed_bridge delayed_bridge
    @ install Admin admin
    @ install Sequencer_governance sequencer_governance
    @ install Kernel_governance kernel_governance
    @ install Kernel_security_governance kernel_security_governance
    @ install Evm_version evm_version
    @ install Minimum_base_fee_per_gas minimum_base_fee_per_gas
    @ install Michelson_to_evm_gas_multiplier michelson_to_evm_gas_multiplier
    @ install Da_fee_per_byte da_fee_per_byte
    @ install Delayed_inbox_timeout delayed_inbox_timeout
    @ install Delayed_inbox_min_levels delayed_inbox_min_levels
    @ install Sequencer_pool_address sequencer_pool_address
    @ install Maximum_allowed_ticks maximum_allowed_ticks
    @ install Maximum_gas_per_transaction maximum_gas_per_transaction
    @ install
        Max_blueprint_lookahead_in_seconds
        max_blueprint_lookahead_in_seconds
    @ eth_bootstrap_accounts_instrs @ tez_bootstrap_accounts_instrs
    @ tez_bootstrap_contracts_instrs @ first_big_map_id_instrs
    @ set_account_code_instrs
    @ install Remove_whitelist remove_whitelist
    @ install Fa_bridge_feature_flag enable_fa_bridge
    @ install_legacy_only Revm_feature_flag_legacy enable_revm
    @ install Dal_feature_flag enable_dal
    @ install Disable_legacy_dal_signals_feature_flag disable_legacy_dal_signals
    @ install_legacy_only
        Fast_withdrawal_feature_flag_legacy
        enable_fast_withdrawal
    @ install_legacy_only
        Fast_fa_withdrawal_feature_flag_legacy
        enable_fast_fa_withdrawal
    @ install Dal_slots dal_slots
    @ install Dal_publishers_whitelist dal_publishers_whitelist
    @ install Multichain_flag enable_multichain
    @ install Michelson_gas_refund_feature_flag enable_michelson_gas_refund
    @ install
        Max_delayed_inbox_blueprint_length
        max_delayed_inbox_blueprint_length
    @ install Chain_ids l2_chain_ids_opt
    @ with_runtimes_instrs
  in
  Installer_config.to_file instrs ~output
