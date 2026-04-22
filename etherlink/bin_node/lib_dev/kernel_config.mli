(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024-2025 Functori <contact@functori.com>                   *)
(*                                                                           *)
(*****************************************************************************)

(** Re-export of [Durable_storage.evm_version] so callers keep using
    [Kernel_config.Shanghai | Cancun | Prague | Osaka]. *)
type evm_version = Durable_storage.evm_version =
  | Shanghai
  | Cancun
  | Prague
  | Osaka

(** [make ~eth_bootstrap_balance ... ~output ()] generates an installer
    configuration file at [output] for the Etherlink / Tezos X boot. Each
    installer write goes through {!Durable_storage.install_instr}, so the
    target path, encoder, and storage-version gate live alongside the
    equivalent read path in [Durable_storage].

    [storage_version] selects the target kernel's durable-storage layout;
    defaults to [Int.max_int] (latest). Callers translate the user-facing
    [--kernel-compat <name>] CLI flag via
    {!Constants.kernel_to_storage_version}. *)
val make :
  ?storage_version:int ->
  eth_bootstrap_balance:Z.t ->
  ?l2_chain_ids:L2_types.chain_id list ->
  ?eth_bootstrap_accounts:Ethereum_types.address list ->
  ?kernel_root_hash:Ethereum_types.hex ->
  ?chain_id:Z.t ->
  ?michelson_runtime_chain_id:Chain_id.t ->
  ?sequencer:Signature.Public_key.t ->
  ?delayed_bridge:string ->
  ?ticketer:string ->
  ?admin:string ->
  ?sequencer_governance:string ->
  ?kernel_governance:string ->
  ?kernel_security_governance:string ->
  ?minimum_base_fee_per_gas:Z.t ->
  ?michelson_to_evm_gas_multiplier:int64 ->
  ?da_fee_per_byte:Z.t ->
  ?delayed_inbox_timeout:int64 ->
  ?delayed_inbox_min_levels:int64 ->
  ?sequencer_pool_address:Ethereum_types.hex ->
  ?maximum_allowed_ticks:int64 ->
  ?maximum_gas_per_transaction:int64 ->
  ?max_blueprint_lookahead_in_seconds:int64 ->
  ?remove_whitelist:unit ->
  ?enable_fa_bridge:unit ->
  ?enable_revm:unit ->
  ?enable_dal:unit ->
  ?dal_slots:int list ->
  ?dal_publishers_whitelist:Signature.Public_key_hash.t list ->
  ?disable_legacy_dal_signals:unit ->
  ?enable_fast_withdrawal:unit ->
  ?enable_fast_fa_withdrawal:unit ->
  ?enable_multichain:unit ->
  ?enable_michelson_gas_refund:unit ->
  ?set_account_code:(Ethereum_types.address * bytes) list ->
  ?max_delayed_inbox_blueprint_length:int ->
  ?evm_version:evm_version ->
  ?with_runtimes:Tezosx.runtime list ->
  ?tez_bootstrap_accounts:Signature.V2.public_key list ->
  tez_bootstrap_balance:Tezos_types.Tez.t ->
  ?tez_bootstrap_contracts:(Tezos_types.Contract.t * bytes * bytes) list ->
  output:string ->
  unit ->
  unit tzresult Lwt.t

(** [make_l2 ~boostrap_balance ?bootstrap_accounts ... ~l2_chain_id ~output ()]
    generates a configuration file located at [output] for the chain [l2_chain_id],
    where [bootstrap_accounts] are provisioned with [bootstrap_balance]. *)
val make_l2 :
  ?kernel_compat:Constants.kernel ->
  eth_bootstrap_balance:Z.t ->
  tez_bootstrap_balance:Tezos_types.Tez.t ->
  ?eth_bootstrap_accounts:Ethereum_types.address list ->
  ?tez_bootstrap_accounts:Signature.V2.Public_key.t list ->
  ?tez_bootstrap_contracts:(Tezos_types.Contract.t * string * string) list ->
  ?minimum_base_fee_per_gas:string * string ->
  ?michelson_to_evm_gas_multiplier:string * string ->
  ?da_fee_per_byte:string * string ->
  ?sequencer_pool_address:string * string ->
  ?maximum_gas_per_transaction:string * string ->
  ?set_account_code:(string * string) list ->
  ?world_state_path:string * string ->
  l2_chain_id:string ->
  l2_chain_family:_ L2_types.chain_family ->
  output:string ->
  unit ->
  unit tzresult Lwt.t
