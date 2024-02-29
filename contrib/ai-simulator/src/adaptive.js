import bigRat from "big-rational";
import bigInt from "big-integer";

const seconds_per_day = bigRat(60 * 60 * 24); // 86400

Math.clip = (number, min, max) => Math.max(min, Math.min(number, max));

const initial_period = 10; // in cycles
const transition_period = 50; // in cycles

const issuance_ratio_initial_min = bigRat(45, 1000); // 4.5%
const issuance_ratio_initial_max = bigRat(55, 1000); // 5.5%

const issuance_ratio_global_min = bigRat(25, 10000); // 0.25%
const issuance_ratio_global_max = bigRat(10, 100); // 10%

const growth_rate = bigRat(1, 100);
const ratio_target = bigRat(50, 100);
const ratio_radius = bigRat(2, 100);

// Storage

var storage_issuance_static = Array(1000).fill(0);
var storage_issuance_bonus = Array(1000).fill(0);
var storage_issuance_coeff = Array(1000).fill(bigRat.one);
var storage_staked_ratio = Array(1000).fill(0);
var storage_min_ratio = Array(1000).fill(0);
var storage_max_ratio = Array(1000).fill(0);
var storage_baking_power = Array(1000).fill(0);
var storage_rewards_ratio_for_delegating = Array(1000).fill(0);
var storage_rewards_ratio_for_staking = Array(1000).fill(0);
var storage_baking_reward_fixed_portion = Array(1000).fill(0);
var storage_baking_reward_bonus_per_slot = Array(1000).fill(0);
var storage_attestation_reward_per_slot = Array(1000).fill(0);
var storage_seed_nonce_revelation_tip = Array(1000).fill(0);
var storage_vdf_revelation_tip = Array(1000).fill(0);
var storage_estimated_rewards = Array(1000).fill(0);

//

const get_coeff = (c) => {
  let coeff = storage_issuance_coeff[c];
  return coeff;
};

//

const get_staked_ratio = (c) => bigRat(storage_staked_ratio[c]);

const get_static_rate = (c) => bigRat(storage_issuance_static[c]);

const get_bonus_rate = (c) => bigRat(storage_issuance_bonus[c]);

const get_min_ratio = (c) => bigRat(storage_min_ratio[c]);

const get_max_ratio = (c) => bigRat(storage_max_ratio[c]);

//

const get_total_estimated_rewards = (c) => storage_estimated_rewards[c];

//

module.exports = (config) => {
  const sum_weight =
    config.proto.attestation_rewards +
    config.proto.fixed_baking_rewards +
    config.proto.bonus_baking_rewards +
    config.proto.nonce_revelation +
    config.proto.vdf_tip;

  const is_ai_activated = (cycle) => config.chain.ai_activation_cycle <= cycle;

  const in_initial_period = (cycle) =>
    cycle <= initial_period + config.chain.ai_activation_cycle;

  const in_transition_period = (cycle) => {
    let l = initial_period + config.chain.ai_activation_cycle <= cycle;
    let r =
      cycle <=
      initial_period + transition_period + config.chain.ai_activation_cycle;
    return l && r;
  };

  const in_after_period = (cycle) =>
    cycle >
    initial_period + transition_period + config.chain.ai_activation_cycle;

  const mul_ratio_z = (tez, n, d) => bigInt(tez).multiply(n).divide(d);

  const compute_extremum = (c, init, fin) => {
    let trans = transition_period + 1;
    let t1 = config.chain.ai_activation_cycle + initial_period;
    let t2 = t1 + trans;
    if (c <= t1) {
      return init;
    } else if (c >= t2) {
      return fin;
    } else {
      let t = bigRat(c - t1);
      let res = t
        .multiply(fin - init)
        .divide(trans)
        .add(init);
      return res;
    }
  };

  const minimum_ratio = (c) => {
    let res = compute_extremum(
      c,
      issuance_ratio_initial_min,
      issuance_ratio_global_min,
    );
    storage_min_ratio[c] = res;
    return res;
  };

  const maximal_ratio = (c) => {
    let res = compute_extremum(
      c,
      issuance_ratio_initial_max,
      issuance_ratio_global_max,
    );
    storage_max_ratio[c] = res;
    return res;
  };

  const tez_from_weights = (weight) => {
    let num = bigInt(weight).multiply(config.proto.minimal_block_delay);
    let den = bigInt(sum_weight).multiply(60);
    let res = mul_ratio_z(config.proto.base_total_issued_per_minute, num, den);
    return res;
  };

  const reward_from_constants = (coeff, weight, d = 1) => {
    let rewards = tez_from_weights(weight);
    let num = coeff.numerator;
    let den = coeff.denominator;
    if (d == 1) {
      let res = mul_ratio_z(rewards, num, den);
      return res;
    } else {
      let base_rewards = rewards.divide(d);
      let res = mul_ratio_z(base_rewards, num, den);
      return res;
    }
  };

  return {
    //

    is_ai_activated: is_ai_activated,

    in_initial_period: in_initial_period,

    in_transition_period: in_transition_period,

    in_after_period: in_after_period,

    //

    get_coeff: get_coeff,

    get_staked_ratio: get_staked_ratio,

    get_static_rate: get_static_rate,

    get_bonus_rate: get_bonus_rate,

    get_total_estimated_rewards: get_total_estimated_rewards,

    get_min_ratio: get_min_ratio,

    get_max_ratio: get_max_ratio,

    //

    baking_reward_fixed_portion: function (c) {
      let coeff = get_coeff(c);
      let res = reward_from_constants(coeff, config.proto.fixed_baking_rewards);
      storage_baking_reward_fixed_portion[c] = res;
      return res;
    },

    baking_reward_bonus_per_slot: function (c) {
      let coeff = get_coeff(c);
      let bonus_committee_size =
        config.proto.consensus_committee_size -
        config.proto.consensus_threshold;
      if (bonus_committee_size == 0) {
        return 0;
      }
      let res = reward_from_constants(
        coeff,
        config.proto.bonus_baking_rewards,
        bonus_committee_size,
      );
      storage_baking_reward_bonus_per_slot[c] = res;
      return res;
    },

    attestation_reward_per_slot: function (c) {
      let coeff = get_coeff(c);
      let res = reward_from_constants(
        coeff,
        config.proto.attestation_rewards,
        config.proto.consensus_committee_size,
      );
      storage_attestation_reward_per_slot[c] = res;
      return res;
    },

    seed_nonce_revelation_tip: function (c) {
      let coeff = get_coeff(c);
      let res = reward_from_constants(
        coeff,
        config.proto.nonce_revelation * config.proto.blocks_per_commitment,
      );
      storage_seed_nonce_revelation_tip[c] = res;
      return res;
    },

    vdf_revelation_tip: function (c) {
      let coeff = get_coeff(c);
      let res = reward_from_constants(
        coeff,
        config.proto.vdf_tip * config.proto.blocks_per_commitment,
      );
      storage_vdf_revelation_tip[c] = res;
      return res;
    },

    //

    compute_static: function (c, staked_ratio, issuance_min, issuance_max) {
      let x = bigRat(1600).multiply(staked_ratio.pow(2));
      let res = x.reciprocate();
      storage_issuance_static[c] = res;
      return Math.clip(res, issuance_min, issuance_max);
    },

    compute_bonus: function (
      issuance_ratio_max,
      staked_ratio,
      seconds_per_cycle,
      base_reward_coeff_ratio,
      previous_bonus,
    ) {
      let base_reward_coeff_dist_to_max = issuance_ratio_max.minus(
        base_reward_coeff_ratio,
      );
      let udist = staked_ratio.minus(ratio_target).abs().minus(ratio_radius);
      let dist = staked_ratio.geq(ratio_target) ? udist.negate() : udist;
      let days_per_cycle = bigRat(seconds_per_cycle).divide(86_400);
      var new_bonus = previous_bonus.add(
        dist.multiply(growth_rate).multiply(days_per_cycle),
      );
      new_bonus = Math.max(new_bonus, bigRat.zero);
      let max_new_bonus = Math.min(
        base_reward_coeff_dist_to_max,
        config.proto.max_bonus,
      );
      new_bonus = Math.min(new_bonus, max_new_bonus);
      return new_bonus;
      // Issuance_bonus_repr.of_Q ~max_bonus new_bonus
    },

    compute_coeff: function (
      issuance_ratio_max,
      issuance_ratio_min,
      base_reward_coeff_ratio,
      total_supply,
      bonus,
    ) {
      let min_per_year = 525_600;
      if (config.proto.base_total_issued_per_minute == 0) {
        return 1;
      } else {
        let f1 = bigRat(base_reward_coeff_ratio).add(bonus);
        let f2 = Math.clip(f1, issuance_ratio_min, issuance_ratio_max);
        let f3 = bigRat(f2).divide(min_per_year);
        let f4 = f3.multiply(total_supply);
        let f5 = f4.divide(config.proto.base_total_issued_per_minute);
        return f5;
      }
    },

    compute_reward_coeff: function (current_cycle) {
      let new_cycle = current_cycle + 1;
      let for_cycle = new_cycle + config.proto.consensus_rights_delay;
      let before_for_cycle = for_cycle - 1;
      let total_supply = config.chain.get_total_supply(current_cycle);
      let total_frozen_stake = config.chain.get_total_frozen_stake(for_cycle);
      let staked_ratio = bigRat(total_frozen_stake).divide(total_supply);
      storage_staked_ratio[new_cycle] = staked_ratio;
      if (current_cycle < config.chain.ai_activation_cycle) {
        return 1;
      } else {
        let previous_bonus = bigRat(storage_issuance_bonus[before_for_cycle]);
        let seconds_per_cycle =
          config.proto.blocks_per_cycle * config.proto.minimal_block_delay;
        let issuance_ratio_min = minimum_ratio(new_cycle);
        let issuance_ratio_max = maximal_ratio(new_cycle);
        let base_reward_coeff_ratio = this.compute_static(
          new_cycle,
          staked_ratio,
          issuance_ratio_min,
          issuance_ratio_max,
        );
        let bonus = this.compute_bonus(
          issuance_ratio_max,
          staked_ratio,
          seconds_per_cycle,
          base_reward_coeff_ratio,
          previous_bonus,
        );
        let coeff = this.compute_coeff(
          issuance_ratio_max,
          issuance_ratio_min,
          base_reward_coeff_ratio,
          total_supply,
          bonus,
        );
        storage_issuance_bonus[for_cycle] = bonus;
        storage_issuance_coeff[for_cycle] = coeff;
      }
    },
  };
};
