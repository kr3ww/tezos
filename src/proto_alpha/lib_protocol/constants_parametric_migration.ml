(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

let alpha_to_alpha (c : Constants_parametric_repr.t) :
    Constants_parametric_repr.t =
  let module Previous = Constants_parametric_repr in
  let dal =
    let ({
           feature_enable;
           incentives_enable;
           number_of_slots;
           attestation_lag;
           attestation_threshold;
           cryptobox_parameters;
         }
          : Previous.dal) =
      c.dal
    in
    {
      Constants_parametric_repr.feature_enable;
      incentives_enable;
      number_of_slots;
      attestation_lag;
      attestation_threshold;
      cryptobox_parameters;
    }
  in
  let reveal_activation_level =
    let ({
           raw_data;
           metadata;
           dal_page;
           dal_parameters;
           dal_attested_slots_validity_lag;
         }
          : Previous.sc_rollup_reveal_activation_level) =
      c.sc_rollup.reveal_activation_level
    in
    let raw_data = Constants_parametric_repr.{blake2B = raw_data.blake2B} in
    {
      Constants_parametric_repr.raw_data;
      metadata;
      dal_page;
      dal_parameters;
      dal_attested_slots_validity_lag;
    }
  in
  let sc_rollup =
    let ({
           arith_pvm_enable;
           origination_size;
           challenge_window_in_blocks;
           stake_amount;
           commitment_period_in_blocks;
           max_lookahead_in_blocks;
           max_active_outbox_levels;
           max_outbox_messages_per_level;
           number_of_sections_in_dissection;
           timeout_period_in_blocks;
           max_number_of_stored_cemented_commitments;
           max_number_of_parallel_games;
           reveal_activation_level = _;
           private_enable;
           riscv_pvm_enable;
         }
          : Previous.sc_rollup) =
      c.sc_rollup
    in
    Constants_parametric_repr.
      {
        arith_pvm_enable;
        origination_size;
        challenge_window_in_blocks;
        stake_amount;
        commitment_period_in_blocks;
        max_lookahead_in_blocks;
        max_active_outbox_levels;
        max_outbox_messages_per_level;
        number_of_sections_in_dissection;
        timeout_period_in_blocks;
        max_number_of_stored_cemented_commitments;
        max_number_of_parallel_games;
        reveal_activation_level;
        private_enable;
        riscv_pvm_enable;
      }
  in
  let zk_rollup =
    let ({
           enable;
           origination_size;
           min_pending_to_process;
           max_ticket_payload_size;
         }
          : Previous.zk_rollup) =
      c.zk_rollup
    in
    Constants_parametric_repr.
      {
        enable;
        origination_size;
        min_pending_to_process;
        max_ticket_payload_size;
      }
  in
  let adaptive_rewards_params =
    let ({
           issuance_ratio_final_min;
           issuance_ratio_final_max;
           issuance_ratio_initial_min;
           issuance_ratio_initial_max;
           initial_period;
           transition_period;
           max_bonus;
           growth_rate;
           center_dz;
           radius_dz;
         }
          : Previous.adaptive_rewards_params) =
      c.adaptive_issuance.adaptive_rewards_params
    in
    Constants_parametric_repr.
      {
        issuance_ratio_final_min;
        issuance_ratio_final_max;
        issuance_ratio_initial_min;
        issuance_ratio_initial_max;
        initial_period;
        transition_period;
        max_bonus;
        growth_rate;
        center_dz;
        radius_dz;
      }
  in
  let adaptive_issuance =
    let ({
           global_limit_of_staking_over_baking;
           edge_of_staking_over_delegation;
           launch_ema_threshold;
           adaptive_rewards_params = _;
           activation_vote_enable;
           autostaking_enable;
           force_activation;
           ns_enable;
         }
          : Previous.adaptive_issuance) =
      c.adaptive_issuance
    in
    Constants_parametric_repr.
      {
        global_limit_of_staking_over_baking;
        edge_of_staking_over_delegation;
        launch_ema_threshold;
        adaptive_rewards_params;
        activation_vote_enable;
        autostaking_enable;
        force_activation;
        ns_enable;
      }
  in
  let issuance_weights =
    let ({
           base_total_issued_per_minute;
           baking_reward_fixed_portion_weight;
           baking_reward_bonus_weight;
           attesting_reward_weight;
           seed_nonce_revelation_tip_weight;
           vdf_revelation_tip_weight;
         }
          : Previous.issuance_weights) =
      c.issuance_weights
    in
    {
      Constants_parametric_repr.base_total_issued_per_minute;
      baking_reward_fixed_portion_weight;
      baking_reward_bonus_weight;
      attesting_reward_weight;
      seed_nonce_revelation_tip_weight;
      vdf_revelation_tip_weight;
    }
  in
  let ({
         consensus_rights_delay;
         blocks_preservation_cycles;
         delegate_parameters_activation_delay;
         blocks_per_cycle;
         blocks_per_commitment;
         nonce_revelation_threshold;
         cycles_per_voting_period;
         hard_gas_limit_per_operation;
         hard_gas_limit_per_block;
         proof_of_work_threshold;
         minimal_stake;
         minimal_frozen_stake;
         vdf_difficulty;
         origination_size;
         max_operations_time_to_live;
         issuance_weights = _;
         cost_per_byte;
         hard_storage_limit_per_operation;
         quorum_min;
         quorum_max;
         min_proposal_quorum;
         liquidity_baking_subsidy;
         liquidity_baking_toggle_ema_threshold;
         minimal_block_delay;
         delay_increment_per_round;
         consensus_committee_size;
         consensus_threshold;
         minimal_participation_ratio;
         limit_of_delegation_over_baking;
         percentage_of_frozen_deposits_slashed_per_double_baking;
         percentage_of_frozen_deposits_slashed_per_double_attestation;
         max_slashing_per_block;
         max_slashing_threshold;
         (* The `testnet_dictator` should absolutely be None on mainnet *)
         testnet_dictator;
         initial_seed;
         cache_script_size;
         cache_stake_distribution_cycles;
         cache_sampler_state_cycles;
         dal = _;
         sc_rollup = _;
         zk_rollup = _;
         adaptive_issuance = _;
         direct_ticket_spending_enable;
       }
        : Previous.t) =
    c
  in
  {
    Constants_parametric_repr.consensus_rights_delay;
    blocks_preservation_cycles;
    delegate_parameters_activation_delay;
    blocks_per_cycle;
    blocks_per_commitment;
    nonce_revelation_threshold;
    cycles_per_voting_period;
    hard_gas_limit_per_operation;
    hard_gas_limit_per_block;
    proof_of_work_threshold;
    minimal_stake;
    minimal_frozen_stake;
    vdf_difficulty;
    origination_size;
    max_operations_time_to_live;
    issuance_weights;
    cost_per_byte;
    hard_storage_limit_per_operation;
    quorum_min;
    quorum_max;
    min_proposal_quorum;
    liquidity_baking_subsidy;
    liquidity_baking_toggle_ema_threshold;
    minimal_block_delay;
    delay_increment_per_round;
    consensus_committee_size;
    consensus_threshold;
    minimal_participation_ratio;
    limit_of_delegation_over_baking;
    percentage_of_frozen_deposits_slashed_per_double_baking;
    percentage_of_frozen_deposits_slashed_per_double_attestation;
    max_slashing_per_block;
    max_slashing_threshold;
    (* The `testnet_dictator` should absolutely be None on mainnet *)
    testnet_dictator;
    initial_seed;
    cache_script_size;
    cache_stake_distribution_cycles;
    cache_sampler_state_cycles;
    dal;
    sc_rollup;
    zk_rollup;
    adaptive_issuance;
    direct_ticket_spending_enable;
  }

let from_previous_protocol (c : Constants_parametric_previous_repr.t) :
    Constants_parametric_repr.t =
  let module Previous = Constants_parametric_previous_repr in
  let dal =
    let ({
           feature_enable;
           incentives_enable;
           number_of_slots;
           attestation_lag;
           attestation_threshold;
           cryptobox_parameters;
         }
          : Previous.dal) =
      c.dal
    in
    {
      Constants_parametric_repr.feature_enable;
      incentives_enable;
      number_of_slots;
      attestation_lag;
      attestation_threshold;
      cryptobox_parameters;
    }
  in
  let reveal_activation_level =
    let ({
           raw_data;
           metadata;
           dal_page;
           dal_parameters;
           dal_attested_slots_validity_lag;
         }
          : Previous.sc_rollup_reveal_activation_level) =
      c.sc_rollup.reveal_activation_level
    in
    let raw_data = Constants_parametric_repr.{blake2B = raw_data.blake2B} in
    {
      Constants_parametric_repr.raw_data;
      metadata;
      dal_page;
      dal_parameters;
      dal_attested_slots_validity_lag;
    }
  in
  let sc_rollup =
    let ({
           arith_pvm_enable;
           origination_size;
           challenge_window_in_blocks;
           stake_amount;
           commitment_period_in_blocks;
           max_lookahead_in_blocks;
           max_active_outbox_levels;
           max_outbox_messages_per_level;
           number_of_sections_in_dissection;
           timeout_period_in_blocks;
           max_number_of_stored_cemented_commitments;
           max_number_of_parallel_games;
           reveal_activation_level = _;
           private_enable;
           riscv_pvm_enable;
         }
          : Previous.sc_rollup) =
      c.sc_rollup
    in
    Constants_parametric_repr.
      {
        arith_pvm_enable;
        origination_size;
        challenge_window_in_blocks;
        stake_amount;
        commitment_period_in_blocks;
        max_lookahead_in_blocks;
        max_active_outbox_levels;
        max_outbox_messages_per_level;
        number_of_sections_in_dissection;
        timeout_period_in_blocks;
        max_number_of_stored_cemented_commitments;
        max_number_of_parallel_games;
        reveal_activation_level;
        private_enable;
        riscv_pvm_enable;
      }
  in
  let zk_rollup =
    let ({
           enable;
           origination_size;
           min_pending_to_process;
           max_ticket_payload_size;
         }
          : Previous.zk_rollup) =
      c.zk_rollup
    in
    Constants_parametric_repr.
      {
        enable;
        origination_size;
        min_pending_to_process;
        max_ticket_payload_size;
      }
  in
  let adaptive_rewards_params =
    let ({
           issuance_ratio_final_min;
           issuance_ratio_final_max;
           issuance_ratio_initial_min;
           issuance_ratio_initial_max;
           initial_period;
           transition_period;
           max_bonus;
           growth_rate;
           center_dz;
           radius_dz;
         }
          : Previous.adaptive_rewards_params) =
      c.adaptive_issuance.adaptive_rewards_params
    in
    Constants_parametric_repr.
      {
        issuance_ratio_final_min;
        issuance_ratio_final_max;
        issuance_ratio_initial_min;
        issuance_ratio_initial_max;
        initial_period;
        transition_period;
        max_bonus;
        growth_rate;
        center_dz;
        radius_dz;
      }
  in
  let adaptive_issuance =
    let ({
           global_limit_of_staking_over_baking = _;
           edge_of_staking_over_delegation;
           launch_ema_threshold;
           adaptive_rewards_params = _;
           activation_vote_enable;
           autostaking_enable;
           force_activation;
           ns_enable;
         }
          : Previous.adaptive_issuance) =
      c.adaptive_issuance
    in
    Constants_parametric_repr.
      {
        global_limit_of_staking_over_baking = 9;
        edge_of_staking_over_delegation;
        launch_ema_threshold;
        adaptive_rewards_params;
        activation_vote_enable;
        autostaking_enable;
        force_activation;
        ns_enable;
      }
  in
  let issuance_weights =
    let ({
           base_total_issued_per_minute;
           baking_reward_fixed_portion_weight;
           baking_reward_bonus_weight;
           attesting_reward_weight;
           seed_nonce_revelation_tip_weight;
           vdf_revelation_tip_weight;
         }
          : Previous.issuance_weights) =
      c.issuance_weights
    in
    {
      Constants_parametric_repr.base_total_issued_per_minute;
      baking_reward_fixed_portion_weight;
      baking_reward_bonus_weight;
      attesting_reward_weight;
      seed_nonce_revelation_tip_weight;
      vdf_revelation_tip_weight;
    }
  in
  let ({
         consensus_rights_delay;
         blocks_preservation_cycles;
         delegate_parameters_activation_delay;
         blocks_per_cycle;
         blocks_per_commitment;
         nonce_revelation_threshold;
         cycles_per_voting_period;
         hard_gas_limit_per_operation;
         hard_gas_limit_per_block;
         proof_of_work_threshold;
         minimal_stake;
         minimal_frozen_stake;
         vdf_difficulty;
         origination_size;
         max_operations_time_to_live;
         issuance_weights = _;
         cost_per_byte;
         hard_storage_limit_per_operation;
         quorum_min;
         quorum_max;
         min_proposal_quorum;
         liquidity_baking_subsidy;
         liquidity_baking_toggle_ema_threshold;
         minimal_block_delay;
         delay_increment_per_round;
         consensus_committee_size;
         consensus_threshold;
         minimal_participation_ratio;
         limit_of_delegation_over_baking;
         percentage_of_frozen_deposits_slashed_per_double_baking;
         percentage_of_frozen_deposits_slashed_per_double_attestation;
         max_slashing_per_block;
         max_slashing_threshold;
         (* The `testnet_dictator` should absolutely be None on mainnet *)
         testnet_dictator;
         initial_seed;
         cache_script_size;
         cache_stake_distribution_cycles = _;
         cache_sampler_state_cycles = _;
         dal = _;
         sc_rollup = _;
         zk_rollup = _;
         adaptive_issuance = _;
         direct_ticket_spending_enable;
       }
        : Previous.t) =
    c
  in
  {
    Constants_parametric_repr.consensus_rights_delay;
    blocks_preservation_cycles;
    delegate_parameters_activation_delay;
    blocks_per_cycle;
    blocks_per_commitment;
    nonce_revelation_threshold;
    cycles_per_voting_period;
    hard_gas_limit_per_operation;
    hard_gas_limit_per_block;
    proof_of_work_threshold;
    minimal_stake;
    minimal_frozen_stake;
    vdf_difficulty;
    origination_size;
    max_operations_time_to_live;
    issuance_weights;
    cost_per_byte;
    hard_storage_limit_per_operation;
    quorum_min;
    quorum_max;
    min_proposal_quorum;
    liquidity_baking_subsidy;
    liquidity_baking_toggle_ema_threshold;
    minimal_block_delay;
    delay_increment_per_round;
    consensus_committee_size;
    consensus_threshold;
    minimal_participation_ratio;
    limit_of_delegation_over_baking;
    percentage_of_frozen_deposits_slashed_per_double_baking;
    percentage_of_frozen_deposits_slashed_per_double_attestation;
    max_slashing_per_block;
    max_slashing_threshold;
    (* The `testnet_dictator` should absolutely be None on mainnet *)
    testnet_dictator;
    initial_seed;
    cache_script_size;
    cache_stake_distribution_cycles =
      consensus_rights_delay + Constants_repr.max_slashing_period + 1;
    cache_sampler_state_cycles =
      consensus_rights_delay + Constants_repr.max_slashing_period + 1;
    dal;
    sc_rollup;
    zk_rollup;
    adaptive_issuance;
    direct_ticket_spending_enable;
  }
