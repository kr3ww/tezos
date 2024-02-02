#!bash

node_dir=/tmp/customnet-node
client_dir=/tmp/customnet-client

if [ -z "$PROFILING_DIR" ]; then
    profiling_dir="/tmp/profiling_results"
else
    profiling_dir=$PROFILING_DIR
fi
echo "\n  ==> Writing LOGS to $profiling_dir\n"
export PROFILING=yes:txt_and_json:1000:$profiling_dir

rm -rf $node_dir
mkdir -p $node_dir
rm -rf $client_dir
mkdir -p $client_dir

./octez-node config init --data-dir $node_dir

config='{
  "rpc": {
    "listen-addrs": [
      "127.0.0.1:8732"
    ]  },
  "p2p": {
    "bootstrap-peers": [],
    "listen-addr": "[::]:9732"
  },
  "shell": {
    "chain_validator": {
      "synchronisation_threshold": 0
    },
    "history_mode": "rolling"
  },
  "network": {
    "genesis": {
      "timestamp": "2023-07-24T12:50:27Z",
      "block": "BLockGenesisGenesisGenesisGenesisGenesisf79b5d1CoW2",
      "protocol": "Ps9mPmXaRzmzk35gbAYNCAw6UXdE2qoABTHbN2oEEc1qM7CwT9P"
    },
    "genesis_parameters": {
      "values": {
        "genesis_pubkey": "edpkv8Sixoq7LPAYsgFGWaFzs1Rvw5HV7a3aWKPtd3Noz9ENFycqz4"
      }
    },
    "chain_name": "TEZOS_CUSTOM",
    "incompatible_chain_name": "INCOMPATIBLE",
    "sandboxed_chain_name": "SANDBOXED_CUSTOM"
  }
}'

parameters='{ "bootstrap_accounts":
    [ [ "edpkv8Sixoq7LPAYsgFGWaFzs1Rvw5HV7a3aWKPtd3Noz9ENFycqz4",
      "4000000000000" ] ], "preserved_cycles": 2, "blocks_per_cycle": 8,
  "blocks_per_commitment": 4, "nonce_revelation_threshold": 4,
  "blocks_per_stake_snapshot": 4, "cycles_per_voting_period": 8,
  "hard_gas_limit_per_operation": "1040000",
  "hard_gas_limit_per_block": "2600000",
  "proof_of_work_threshold": "4611686018427387903",
  "minimal_stake": "6000000000", "minimal_frozen_stake": "600000000",
  "vdf_difficulty": "50000", "origination_size": 257,
  "issuance_weights":
    { "base_total_issued_per_minute": "85007812",
      "baking_reward_fixed_portion_weight": 5120,
      "baking_reward_bonus_weight": 5120, "attesting_reward_weight": 10240,
      "liquidity_baking_subsidy_weight": 1280,
      "seed_nonce_revelation_tip_weight": 1, "vdf_revelation_tip_weight": 1 },
  "cost_per_byte": "250", "hard_storage_limit_per_operation": "60000",
  "quorum_min": 2000, "quorum_max": 7000, "min_proposal_quorum": 500,
  "liquidity_baking_toggle_ema_threshold": 1000000000,
  "max_operations_time_to_live": 8, "minimal_block_delay": "1",
  "delay_increment_per_round": "1", "consensus_committee_size": 256,
  "consensus_threshold": 0,
  "minimal_participation_ratio": { "numerator": 2, "denominator": 3 },
  "limit_of_delegation_over_baking": 19,
  "percentage_of_frozen_deposits_slashed_per_double_baking": 5,
  "percentage_of_frozen_deposits_slashed_per_double_attestation": 50,
  "cache_script_size": 100000000, "cache_stake_distribution_cycles": 8,
  "cache_sampler_state_cycles": 8,
  "dal_parametric":
    { "feature_enable": false, "number_of_slots": 16, "attestation_lag": 4,
      "attestation_threshold": 50, "blocks_per_epoch": 1,
      "redundancy_factor": 16, "page_size": 4096, "slot_size": 65536,
      "number_of_shards": 2048 }, "smart_rollup_arith_pvm_enable": false,
  "smart_rollup_origination_size": 6314,
  "smart_rollup_challenge_window_in_blocks": 80640,
  "smart_rollup_stake_amount": "10000000000",
  "smart_rollup_commitment_period_in_blocks": 60,
  "smart_rollup_max_lookahead_in_blocks": 172800,
  "smart_rollup_max_active_outbox_levels": 80640,
  "smart_rollup_max_outbox_messages_per_level": 100,
  "smart_rollup_number_of_sections_in_dissection": 32,
  "smart_rollup_timeout_period_in_blocks": 40320,
  "smart_rollup_max_number_of_cemented_commitments": 5,
  "smart_rollup_max_number_of_parallel_games": 32,
  "smart_rollup_reveal_activation_level":
    { "raw_data": { "Blake2B": 0 }, "metadata": 0, "dal_page": 2147483646,
      "dal_parameters": 2147483646 }, "smart_rollup_private_enable": true,
  "smart_rollup_riscv_pvm_enable": false, "zk_rollup_enable": false,
  "zk_rollup_origination_size": 4000, "zk_rollup_min_pending_to_process": 10,
  "zk_rollup_max_ticket_payload_size": 2048,
  "global_limit_of_staking_over_baking": 5,
  "edge_of_staking_over_delegation": 2,
  "adaptive_issuance_launch_ema_threshold": 1600000000,
  "adaptive_rewards_params":
    { "issuance_ratio_min": { "numerator": "1", "denominator": "2000" },
      "issuance_ratio_max": { "numerator": "1", "denominator": "20" },
      "max_bonus": "50000000000000",
      "growth_rate": { "numerator": "1", "denominator": "100" },
      "center_dz": { "numerator": "1", "denominator": "2" },
      "radius_dz": { "numerator": "1", "denominator": "50" } },
  "adaptive_issuance_activation_vote_enable": false,
  "autostaking_enable": true }'


echo $config > $node_dir/config.json
echo $parameters > $node_dir/parameters.json


# run octez node 
./octez-node identity generate --data-dir $node_dir 0
./octez-node run  --data-dir  $node_dir --rpc-addr localhost:8732 --singleprocess &
node_pid=$!
echo "node_pid=$node_pid"
sleep 2

# point client at localhost:8732
client="./octez-client --endpoint http://localhost:8732 -d $client_dir"

# import secret
$client import secret key customnet_key unencrypted:edsk4JdHNxy8pvkt176P4q8UrR5pfHw81jdRFTSCD4yyVq9fttqDrA --force

proto_oxford="ProxfordYmVfjWnRcgjWH36fW6PArwqykTFzotUxRs6gmTcZDuH"

$client activate protocol $proto_oxford  with fitness 1 and key customnet_key and parameters $node_dir/parameters.json

# oxford baker
baker_bin="./octez-baker-Proxford"

# run baker
$baker_bin -d $client_dir run with local node $node_dir --liquidity-baking-toggle-vote pass customnet_key &
baker_pid=$!
echo "baker_pid=$baker_pid"

cleanup() {
  kill $baker_pid
}

# run cleanup on Ctrl+C 
trap cleanup SIGTERM SIGINT

wait $node_pid