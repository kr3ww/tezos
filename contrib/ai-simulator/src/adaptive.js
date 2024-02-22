// The following code is based on two Nomadic Labs posts:
// - Adaptive Issuance and Staking.
// https://research-development.nomadic-labs.com/adaptive-issuance.html
// - [Draft] Adaptive Issuance - Progressive min max.
// https://docs.google.com/document/d/1vqAhfAICAtJCui8vrNn-8B-Z_qB3OUOMrbFwIdEypJY/edit#heading=h.cij2wsmiacen

Math.clip = (number, min, max) => Math.max(min, Math.min(number, max));

// The Oxford proposal defines the weights for participation
// rewards and the LB subsidy as follows.

// Attestation (formerly, endorsing) rewards.
const attestation_rewards = 10_240;

// Fixed baking reward.
const fixed_baking_rewards = 5_120;

// Bonus baking reward
const bonus_baking_rewards = 5_120;

// Nonce revelation tip.
const nonce_revelation = 1;

// VDF tip.
const vdf_tip = 1;

// Total sum of all weights.
const total_rewards =
  attestation_rewards +
  fixed_baking_rewards +
  bonus_baking_rewards +
  nonce_revelation +
  vdf_tip;

// This sum is expected to be 20482.
console.assert(
  total_rewards === 20482,
  "unexpected total reward sum of all weights.",
);

// As defined in protocol P.
const minimal_block_time = 10;
const blocks_per_cycle = 24576;

// TBD. The initial supply.
const initial_supply = 992_695_499;
const initial_supply_cycle = 707;

const total_supply = (c) => {
  if (c <= initial_supply_cycle) {
    return initial_supply;
  } else {
    return (c - initial_supply_cycle) * total_rewards + initial_supply;
  }
};

// TBD. The first cycle where Adaptive Issuance is active.
const ai_activation_cycle = 717;

// AI constants

const initial_period = 10; // in cycles
const transition_period = 50; // in cycles

const issuance_ratio_initial_min = 4.5 / 100; // 4.5%
const issuance_ratio_initial_max = 5.5 / 100; // 5.5%

const issuance_ratio_global_min = 0.25 / 100; // 0.25%
const issuance_ratio_global_max = 10 / 100; // 10%

const consensus_rights_delay = 2;

const kmin =
  (issuance_ratio_initial_min - issuance_ratio_global_min) / transition_period;
const kmax =
  (issuance_ratio_global_max - issuance_ratio_initial_max) / transition_period;

const transition_min = (c) =>
  issuance_ratio_initial_min -
  kmin * (c - ai_activation_cycle - initial_period);

const transition_max = (c) =>
  issuance_ratio_initial_max +
  kmax * (c - ai_activation_cycle - initial_period);

const minimum_ratio = (c) => {
  if (c <= ai_activation_cycle + initial_period) {
    return issuance_ratio_initial_min;
  } else if (c <= ai_activation_cycle + initial_period + transition_period) {
    return transition_min(c);
  } else {
    return issuance_ratio_global_min;
  }
};

const maximum_ratio = (c) => {
  if (c <= ai_activation_cycle + initial_period) {
    return issuance_ratio_initial_max;
  } else if (c <= ai_activation_cycle + initial_period + transition_period) {
    return transition_max(c);
  } else {
    return issuance_ratio_global_max;
  }
};

// Controls the speed at which the dynamic rate adjusts.

const iota = 0.01;

// The target staked funds ratio 50% and the radius of the interval centered on the target ratio 2%.

const ratio_target = 50 / 100;
const ratio_radius = 2 / 100;

// Adaptive Issuance per block

// Constants
const seconds_per_day = 60 * 60 * 24; // 86400
const delta = (blocks_per_cycle * minimal_block_time) / seconds_per_day;

const maximum_number_of_blocks = (365 * 24 * 60 * 60) / minimal_block_time;

const fixed_baking_rewards_ratio = fixed_baking_rewards / total_rewards;
const bonus_baking_rewards_ratio = bonus_baking_rewards / total_rewards;

const attestation_baking_rewards_ratio = attestation_rewards / total_rewards;
const tip_vdf_ratio = vdf_tip / total_rewards;
const tip_nr_ratio = nonce_revelation / total_rewards;

module.exports = (config) => {
  return {
    minimum_ratio: function (c) {
      if (c <= ai_activation_cycle + initial_period) {
        return issuance_ratio_initial_min;
      } else if (
        c <=
        ai_activation_cycle + initial_period + transition_period
      ) {
        return transition_min(c);
      } else {
        return issuance_ratio_global_min;
      }
    },

    maximum_ratio: function (c) {
      if (c <= ai_activation_cycle + initial_period) {
        return issuance_ratio_initial_max;
      } else if (
        c <=
        ai_activation_cycle + initial_period + transition_period
      ) {
        return transition_max(c);
      } else {
        return issuance_ratio_global_max;
      }
    },

    // Denotes the (absolute) distance between the staked funds ratio
    // and the interval [ratio_target − ratio_radius, ratio_target + ratio_radius].
    dist: function (c) {
      let v = Math.abs(config.staked_ratio(c) - ratio_target) - ratio_radius;
      return Math.max(0, v);
    },

    // Compute static rate.
    compute_static: function (c) {
      return (1 / 1600) * (1 / config.staked_ratio(c) ** 2);
    },

    // Compute dynamic rate. Later we'll use memoization for now let mimick the document.
    compute_dynamic: function (c) {
      if (c <= ai_activation_cycle) {
        return 0;
      } else {
        let s = Math.sign(ratio_target - config.staked_ratio(c));
        let d = s * iota * this.dist(c) * delta;
        let res = d + this.compute_dynamic(c - 1);
        let min = 0;
        let max = maximum_ratio(c) - this.compute_static(c);
        return Math.clip(res, min, max);
      }
    },
    adaptive: function (c) {
      let dr = this.compute_dynamic(c);
      let sr = this.compute_static(c);
      return Math.clip(dr + sr, minimum_ratio(c), maximum_ratio(c));
    },
    issuance_block: function (c) {
      let target_cycle = c - consensus_rights_delay - 1;
      let num = this.compute_adaptive(target_cycle);
      let r = num / maximum_number_of_blocks;
      return r * total_supply(target_cycle);
    },
    tip_nr: function (c) {
      return 192 * tip_nr_ratio * this.issuance_block(c);
    },
    tip_vdf: function (c) {
      return 192 * tip_vdf_ratio * this.issuance_block(c);
    },
    reward_attestation: function (c) {
      return attestation_baking_rewards_ratio * this.issuance_block(c);
    },
    reward_fixed_baking: function (c) {
      return fixed_baking_rewards_ratio * this.issuance_block(c);
    },
    reward_bonus_baking: function (c) {
      return bonus_baking_rewards_ratio * this.issuance_block(c);
    },
  };
};
