import { total_frozen_stake_storage } from "./total_frozen_stake_storage";
import { total_supply_storage } from "./total_supply_storage";
import { total_delegated_storage } from "./total_delegated_storage";

import bigInt from "big-integer";

// weeklynet configuration instance, next step is to generate it automatically.

const config = {
  data: { cycles: 150 },

  proto: {
    attestation_rewards: 10_240,
    base_total_issued_per_minute: 80_007_812,
    blocks_per_cycle: 128,
    blocks_per_commitment: 16,
    bonus_baking_rewards: 5_120,
    consensus_committee_size: 7000,
    consensus_rights_delay: 3,
    consensus_threshold: 4667,
    fixed_baking_rewards: 5_120,
    max_bonus: 50_000_000_000_000,
    minimal_block_delay: 7,
    nonce_revelation: 1,
    vdf_tip: 1,
    max_limit_of_staking_over_baking: 5,
  },

  chain: {
    ai_activation_cycle: 18,

    get_total_delegated: (c) => total_delegated_storage[c],

    get_total_frozen_stake: (c) => total_frozen_stake_storage[c],

    get_total_supply: (c) => total_supply_storage[c],

    get_delegate_spendable_balance: (c) => {
      switch (c) {
        case 0:
          return 100_000_000_000;
        default:
          return -1;
      }
    },
    get_delegate_third_party_delegated_balance: (c) => {
      switch (c) {
        case 0:
          return 300_000_000_000;
        default:
          return -1;
      }
    },

    get_delegate_own_staked_balance: (c) => {
      switch (c) {
        case 0:
          return 30_000_000_000;
        default:
          return -1;
      }
    },

    get_delegate_third_party_staked_balance: (c) => {
      switch (c) {
        case 0:
          return 90_500_000_000;
        default:
          return -1;
      }
    },
  },

  // delegate policy
  delegate_policy: {
    fee: 0.07, // between 0 and 1
    edge_of_baking_over_staking: 0.15, // between 0 and 1
    limit_of_staking_over_baking: 2, // between 0 and 5
  },
};

const simulator = require("./adaptive")(config);

const tableBody = document.getElementById("report");

const decorate_row = (el, cycle) => {
  if (cycle == config.chain.ai_activation_cycle) {
    el.classList.add("bg-green-600");
  } else if (simulator.is_ai_activated(cycle)) {
    if (simulator.in_initial_period(cycle)) {
      el.classList.add("bg-blue-100");
    } else if (simulator.in_transition_period(cycle)) {
      el.classList.add("bg-pink-100");
    } else {
      el.classList.add("bg-green-100");
    }
  } else {
    el.classList.add("bg-gray-100");
  }
};

const new_cell_for = (parent, content, rounded = true) => {
  let el = document.createElement("td");
  el.classList.add("border-2");
  el.classList.add("px-4");
  el.classList.add("border-slate-600");
  parent.appendChild(el);
  if (rounded) {
    el.textContent = Math.trunc(content * 10_000) / 10_000;
  } else {
    el.textContent = content;
  }
  return el;
};

for (
  let cycle = 0;
  cycle < config.data.cycles - config.proto.consensus_rights_delay - 3;
  cycle++
) {
  let new_row = document.createElement("tr");
  new_row.classList.add("hover:bg-gray-200");

  let new_cell = (content) => new_cell_for(new_row, content);

  decorate_row(new_cell(cycle), cycle);

  let first_block = 1 + config.proto.blocks_per_cycle * cycle;
  let last_block = first_block + config.proto.blocks_per_cycle - 1;

  new_cell(first_block);
  new_cell(last_block);

  new_cell(config.chain.get_total_supply(cycle));
  new_cell(config.chain.get_total_delegated(cycle));
  new_cell(config.chain.get_total_frozen_stake(cycle));

  new_cell(simulator.get_staked_ratio(cycle));
  new_cell(simulator.get_min_ratio(cycle));
  new_cell(simulator.get_max_ratio(cycle));

  new_cell(simulator.get_static_rate(cycle));
  new_cell(simulator.get_bonus_rate(cycle));

  new_cell(simulator.get_coeff(cycle));
  new_cell(simulator.get_current_yearly_rate_value(cycle));
  new_cell(simulator.get_attestation_reward_per_slot(cycle));
  new_cell(simulator.get_baking_reward_fixed_portion(cycle));
  new_cell(simulator.get_baking_reward_bonus_per_slot(cycle));
  new_cell(simulator.get_seed_nonce_revelation_tip(cycle));
  new_cell(simulator.get_vdf_revelation_tip(cycle));

  //

  new_cell(config.delegate_policy.fee);
  new_cell(config.delegate_policy.edge_of_baking_over_staking);
  new_cell(config.delegate_policy.limit_of_staking_over_baking);

  //

  new_cell(simulator.get_delegate_own_staked_balance(cycle));
  new_cell(simulator.get_delegate_third_party_staked_balance(cycle));
  new_cell(simulator.get_delegate_considered_staked_balance(cycle));
  new_cell(simulator.get_delegate_over_staked_balance(cycle));
  new_cell(simulator.get_delegate_available_staked_balance(cycle));

  new_cell(simulator.get_delegate_spendable_balance(cycle));
  new_cell(simulator.get_delegate_third_party_delegated_balance(cycle));
  new_cell(simulator.get_delegate_considered_delegated_balance(cycle));
  new_cell(simulator.get_delegate_over_delegated_balance(cycle));
  new_cell(simulator.get_delegate_available_delegated_balance(cycle));

  new_cell(simulator.get_delegate_baking_power(cycle));

  new_cell(simulator.get_estimated_number_of_blocks_baked(cycle));
  new_cell(simulator.get_estimated_number_of_attestations(cycle));

  new_cell(simulator.get_estimated_rewards_for_fixed_portion_baking(cycle));
  new_cell(simulator.get_estimated_rewards_for_baking_bonus(cycle));
  new_cell(simulator.get_estimated_rewards_for_nonce_revelation(cycle));
  new_cell(simulator.get_estimated_rewards_for_vdf_revelation(cycle));
  new_cell(simulator.get_estimated_rewards(cycle));

  new_cell(simulator.get_rewards_ratio_for_staking(cycle));
  new_cell(simulator.get_estimated_rewards_for_staking(cycle));

  new_cell(simulator.get_rewards_ratio_for_delegating(cycle));
  new_cell(simulator.get_estimated_rewards_for_delegating(cycle));
  new_cell(simulator.get_delegate_rewards_baking_fee(cycle));

  tableBody.appendChild(new_row);
}
