import bigRat from "big-rational";
import bigInt from "big-integer";

const seconds_per_day = bigRat(60 * 60 * 24); // 86400

Math.clip = (number, min, max) => Math.max(min, Math.min(number, max));

const initial_period = 10; // in cycles
const transition_period = 50; // in cycles

const consensus_rights_delay = 3; // config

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
var storage_issuance_coeff = Array(1000).fill({ n: 1, d: 1 });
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

var storage_delegate_spendable_balance = Array(1000).fill(1);
var storage_delegate_third_party_delegated_balance = Array(1000).fill(1);
var storage_delegate_own_staked_balance = Array(1000).fill(1);
var storage_delegate_third_party_staked_balance = Array(1000).fill(1);

module.exports = (config) => {
  const get_coeff = (c) => {
    let coeff = storage_issuance_coeff[c];
    return bigRat(coeff.n, coeff.d);
  };
  const get_staked_ratio = (c) => {
    return bigRat(storage_staked_ratio[c]);
  };
  const get_static_rate = (c) => {
    return bigRat(storage_issuance_static[c]);
  };
  const get_bonus_rate = (c) => {
    return bigRat(storage_issuance_bonus[c]);
  };
  const get_min_ratio = (c) => {
    let coeff = storage_min_ratio[c];
    return coeff;
  };
  const get_max_ratio = (c) => {
    let coeff = storage_max_ratio[c];
    return coeff;
  };

  const sum_weight =
    config.attestation_rewards +
    config.fixed_baking_rewards +
    config.bonus_baking_rewards +
    config.nonce_revelation +
    config.vdf_tip;

  const is_ai_activated = (cycle) => {
    return config.ai_activation_cycle <= cycle;
  };

  const in_initial_period = (cycle) => {
    return cycle <= initial_period + config.ai_activation_cycle;
  };

  const in_transition_period = (cycle) => {
    let l = initial_period + config.ai_activation_cycle <= cycle;
    let r =
      cycle <= initial_period + transition_period + config.ai_activation_cycle;
    return l && r;
  };

  const mul_ratio_z = (tez, n, d) => {
    return bigInt(tez).multiply(n).divide(d);
  };

  const compute_extremum = (c, init, fin) => {
    console.log("compute_extremum : cycle " + c);
    console.log("compute_extremum : init " + init.toString());
    console.log("compute_extremum : fin " + fin.toString());
    let trans = transition_period + 1;
    console.log("compute_extremum : trans " + trans.toString());
    let t1 = config.ai_activation_cycle + initial_period;
    console.log("compute_extremum : t1 " + t1.toString());
    let t2 = t1 + trans;
    console.log("compute_extremum : t2 " + t2.toString());
    if (c <= t1) {
      console.log(
        "compute_extremum : first branch, return init = " + init.toString(),
      );
      return init;
    } else if (c >= t2) {
      console.log(
        "compute_extremum : second branch, return fin = " + fin.toString(),
      );
      return fin;
    } else {
      console.log("compute_extremum : third branch");
      let t = bigRat(c - t1);
      console.log("compute_extremum : third branch, t = " + t.toString());
      let res = t
        .multiply(fin - init)
        .divide(trans)
        .add(init);
      console.log(
        "compute_extremum : third branch, return res = " + res.toString(),
      );
      return res;
    }
  };

  const minimum_ratio = (c) => {
    console.log("minimum_ratio : cycle " + c);
    let res = compute_extremum(
      c,
      issuance_ratio_initial_min,
      issuance_ratio_global_min,
    );
    storage_min_ratio[c] = res;
    return res;
  };

  const maximal_ratio = (c) => {
    console.log("maximum_ratio : cycle " + c);
    let res = compute_extremum(
      c,
      issuance_ratio_initial_max,
      issuance_ratio_global_max,
    );
    storage_max_ratio[c] = res;
    return res;
  };

  // init storage
  storage_delegate_spendable_balance[0] = config.delegate_spendable_balance;
  storage_delegate_third_party_delegated_balance[0] =
    config.delegate_third_party_delegated_balance;
  storage_delegate_own_staked_balance[0] = config.delegate_own_staked_balance;
  storage_delegate_third_party_staked_balance[0] =
    config.delegate_third_party_staked_balance;

  const get_delegate_spendable_balance = (c) =>
    storage_delegate_spendable_balance[c];
  const get_delegate_third_party_delegated_balance = (c) =>
    storage_delegate_third_party_delegated_balance[c];
  const get_delegate_own_staked_balance = (c) =>
    storage_delegate_own_staked_balance[c];
  const get_delegate_third_party_staked_balance = (c) =>
    storage_delegate_third_party_staked_balance[c];
  const get_delegate_baking_power = (c) => storage_baking_power[c];

  return {
    // ai period helpers
    is_ai_activated: is_ai_activated,
    in_initial_period: in_initial_period,
    in_transition_period: in_transition_period,

    // getters
    get_coeff: get_coeff,
    get_staked_ratio: get_staked_ratio,
    get_static_rate: get_static_rate,
    get_bonus_rate: get_bonus_rate,

    get_min_ratio: get_min_ratio,
    get_max_ratio: get_max_ratio,

    get_delegate_spendable_balance: get_delegate_spendable_balance,
    get_delegate_third_party_delegated_balance:
      get_delegate_third_party_delegated_balance,
    get_delegate_own_staked_balance: get_delegate_own_staked_balance,
    get_delegate_third_party_staked_balance:
      get_delegate_third_party_staked_balance,

    get_delegate_baking_power: get_delegate_baking_power,

    // simulation functions
    tez_from_weights: function (weight) {
      let num = bigInt(weight).multiply(config.minimal_block_delay);
      let den = bigInt(sum_weight).multiply(60);
      let res = mul_ratio_z(config.base_total_issued_per_minute, num, den);
      return res;
    },

    reward_from_constants: function (coeff, weight, d = 1) {
      let rewards = this.tez_from_weights(weight);
      console.log("reward_from_constants: rewards = " + rewards.toString());
      if (d == 1) {
        let res = mul_ratio_z(rewards, coeff.numerator, coeff.denominator);
        console.log("reward_from_constants: res = " + res.toString());
        return res;
      } else {
        let base_rewards = rewards.divide(d);
        console.log(
          "reward_from_constants: base_rewards = " + rewards.toString(),
        );
        let res = mul_ratio_z(base_rewards, coeff.numerator, coeff.denominator);
        console.log("reward_from_constants: res = " + res.toString());
        return res;
      }
    },

    baking_reward_fixed_portion: function (c) {
      let coeff = get_coeff(c);
      let res = this.reward_from_constants(coeff, config.fixed_baking_rewards);
      console.log("baking_reward_fixed_portion: " + res.toString());
      storage_baking_reward_fixed_portion[c] = res;
      return res;
    },

    baking_reward_bonus_per_slot: function (c) {
      let coeff = get_coeff(c);
      let bonus_committee_size =
        config.consensus_committee_size - config.consensus_threshold;
      if (bonus_committee_size == 0) {
        return 0;
      }
      let res = this.reward_from_constants(
        coeff,
        config.bonus_baking_rewards,
        bonus_committee_size,
      );
      console.log("baking_reward_bonus_per_slot: " + res.toString());
      storage_baking_reward_bonus_per_slot[c] = res;
      return res;
    },

    attestation_reward_per_slot: function (c) {
      let coeff = get_coeff(c);
      let res = this.reward_from_constants(
        coeff,
        config.attestation_rewards,
        config.consensus_committee_size,
      );
      console.log("attestation_reward_per_slot: " + res.toString());
      storage_attestation_reward_per_slot[c] = res;
      return res;
    },

    seed_nonce_revelation_tip: function (c) {
      let coeff = get_coeff(c);
      let res = this.reward_from_constants(
        coeff,
        bigInt(config.nonce_revelation).multiply(config.blocks_per_commitment),
      );
      console.log("seed_nonce_revelation_tip: " + res.toString());
      storage_seed_nonce_revelation_tip[c] = res;
      return res;
    },

    vdf_revelation_tip: function (c) {
      let coeff = get_coeff(c);
      let res = this.reward_from_constants(
        coeff,
        bigInt(config.vdf_tip).multiply(config.blocks_per_commitment),
      );
      console.log("vdf_revelation_tip: " + res.toString());
      storage_vdf_revelation_tip[c] = res;
      return res;
    },

    //

    compute_static: function (c, staked_ratio, issuance_min, issuance_max) {
      let den = bigRat(1600).multiply(staked_ratio.pow(2));
      let res = den.reciprocate();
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
        config.max_bonus,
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
      console.log("compute_coeff: min_per_year = " + min_per_year);
      console.log("compute_coeff: total supply = " + total_supply);
      console.log(
        "compute_coeff: base_total_issued_per_minute = " +
          config.base_total_issued_per_minute,
      );
      if (config.base_total_issued_per_minute == 0) {
        return 1;
      } else {
        let f1 = bigRat(base_reward_coeff_ratio).add(bonus);
        console.log("compute_coeff: f1 = " + f1.toString());
        let f2 = Math.clip(f1, issuance_ratio_min, issuance_ratio_max);
        console.log("compute_coeff: f2 = " + f2.toString());
        let f3 = bigRat(f2).divide(min_per_year);
        console.log("compute_coeff: f3 = " + f3.toString());
        let f4 = f3.multiply(total_supply);
        console.log("compute_coeff: f4 = " + f4.toString());
        let f5 = f4.divide(config.base_total_issued_per_minute);
        console.log("compute_coeff: f5 = " + f5.toString());
        return f5;
      }
    },

    compute_reward_coeff: function (current_cycle) {
      console.log("compute_reward_coeff: current_cycle = " + current_cycle);
      let new_cycle = current_cycle + 1;
      console.log("compute_reward_coeff: new_cycle = " + new_cycle);
      let for_cycle = new_cycle + consensus_rights_delay;
      console.log("compute_reward_coeff: for_cycle = " + for_cycle);
      let before_for_cycle = for_cycle - 1;
      let total_supply = config.get_total_supply(current_cycle);
      console.log("compute_reward_coeff: total_supply = " + total_supply);
      let total_frozen_stake = config.get_total_frozen_stake(for_cycle);
      console.log(
        "compute_reward_coeff: total_frozen_stake = " + total_frozen_stake,
      );
      let staked_ratio = bigRat(total_frozen_stake).divide(total_supply);
      console.log(
        "compute_reward_coeff: staked_ratio = " + staked_ratio.toString(),
      );
      storage_staked_ratio[new_cycle] = staked_ratio;
      if (current_cycle < config.ai_activation_cycle) {
        return 1;
      } else {
        console.log("compute_reward_coeff: before_cycle = " + before_for_cycle);
        let previous_bonus = bigRat(storage_issuance_bonus[before_for_cycle]);
        console.log("compute_reward_coeff: previous_bonus = " + previous_bonus);
        let seconds_per_cycle =
          config.blocks_per_cycle * config.minimal_block_delay;
        console.log(
          "compute_reward_coeff: seconds_per_cycle = " + seconds_per_cycle,
        );
        let issuance_ratio_min = minimum_ratio(new_cycle);
        console.log(
          "compute_reward_coeff: issuance_ratio_min = " +
            issuance_ratio_min.toString(),
        );
        let issuance_ratio_max = maximal_ratio(new_cycle);
        console.log(
          "compute_reward_coeff: issuance_ratio_max = " +
            issuance_ratio_max.toString(),
        );
        let base_reward_coeff_ratio = this.compute_static(
          new_cycle,
          staked_ratio,
          issuance_ratio_min,
          issuance_ratio_max,
        );
        console.log(
          "compute_reward_coeff: base_reward_coeff_ratio = " +
            base_reward_coeff_ratio.toString(),
        );
        let bonus = this.compute_bonus(
          issuance_ratio_max,
          staked_ratio,
          seconds_per_cycle,
          base_reward_coeff_ratio,
          previous_bonus,
        );
        console.log("compute_reward_coeff: bonus = " + bonus);
        let coeff = this.compute_coeff(
          issuance_ratio_max,
          issuance_ratio_min,
          base_reward_coeff_ratio,
          total_supply,
          bonus,
        );
        console.log("compute_reward_coeff: coeff = " + coeff.toString());
        storage_issuance_bonus[for_cycle] = bonus;
        storage_issuance_coeff[for_cycle] = { n: coeff.num, d: coeff.denom };
      }
    },

    compute_new_delegate_spendable_balance: function (cycle, total_rewards) {
      let rwd_from_baking = bigRat(
        this.get_rewards_ratio_for_delegating(cycle - 1),
      )
        .times(total_rewards)
        .times(config.delegate_policy.fee)
        .round();

      let rwd_from_staking = bigRat(
        this.get_rewards_ratio_for_staking(cycle - 1),
      )
        .times(total_rewards)
        .times(config.delegate_policy.edge_of_baking_over_staking)
        .round();

      if (cycle > 0) {
        storage_delegate_spendable_balance[cycle] =
          storage_delegate_spendable_balance[cycle - 1] +
          rwd_from_baking +
          rwd_from_staking;
      }
    },

    compute_new_delegate_third_party_delegated_balance: function (
      cycle,
      total_rewards,
    ) {
      let rewards = bigRat(this.get_rewards_ratio_for_staking(cycle - 1))
        .times(total_rewards)
        .times(1 - config.delegate_policy.fee)
        .round();

      if (cycle > 0) {
        storage_delegate_third_party_delegated_balance[cycle] =
          storage_delegate_third_party_delegated_balance[cycle - 1] + rewards;
      }
    },

    compute_new_delegate_own_staked_balance: function (cycle, total_rewards) {
      let rewards = bigRat(this.get_rewards_ratio_for_staking(cycle - 1)).times(
        total_rewards,
      );

      let rewards_m = rewards.minus(
        rewards.times(config.delegate_policy.edge_of_baking_over_staking),
      );

      let num = this.get_delegate_own_staked_balance(cycle - 1);
      let den =
        this.get_delegate_own_staked_balance(cycle - 1) +
        this.get_delegate_third_party_staked_balance(cycle - 1);

      let coeff = bigRat(num).divide(den);
      let rewards_res = rewards_m.times(coeff).round();

      config.delegate_policy.edge_of_baking_over_staking;
      if (cycle > 0) {
        storage_delegate_own_staked_balance[cycle] =
          storage_delegate_own_staked_balance[cycle - 1] + rewards_res;
      }
    },

    compute_new_delegate_third_party_staked_balance: function (
      cycle,
      total_rewards,
    ) {
      let rewards = bigRat(this.get_rewards_ratio_for_staking(cycle - 1)).times(
        total_rewards,
      );

      let rewards_m = rewards.minus(
        rewards.times(config.delegate_policy.edge_of_baking_over_staking),
      );

      let num = this.get_delegate_third_party_staked_balance(cycle - 1);
      let den =
        this.get_delegate_own_staked_balance(cycle - 1) +
        this.get_delegate_third_party_staked_balance(cycle - 1);

      let coeff = bigRat(num).divide(den);
      let rewards_res = rewards_m.times(coeff).round();

      if (cycle > 0) {
        storage_delegate_third_party_staked_balance[cycle] =
          storage_delegate_own_staked_balance[cycle - 1] + rewards_res;
      }
    },

    compute_new_balances: function (cycle) {
      let total_rewards = this.get_total_estimated_rewards(cycle);

      if (cycle > 0) {
        this.compute_new_delegate_spendable_balance(cycle, total_rewards);
        this.compute_new_delegate_third_party_delegated_balance(
          cycle,
          total_rewards,
        );
        this.compute_new_delegate_own_staked_balance(cycle, total_rewards);
        this.compute_new_delegate_third_party_staked_balance(
          cycle,
          total_rewards,
        );
      }
    },

    compute_delegate_baking_power: function (cycle) {
      let delegated = bigInt(
        this.get_delegate_third_party_delegated_balance(cycle),
      );
      let own_staked = bigInt(this.get_delegate_own_staked_balance(cycle));
      let delegator_staked = bigInt(
        this.get_delegate_third_party_staked_balance(cycle),
      );
      let staked = own_staked.add(delegator_staked);
      let total_staked = bigInt(config.get_total_frozen_stake(cycle));
      let total_delegated = bigInt(config.get_total_delegated(cycle));
      let res = bigRat(staked.times(2).add(delegated)).divide(
        total_staked.times(2).add(total_delegated),
      );
      storage_baking_power[cycle + consensus_rights_delay + 2] = res;
      return res;
    },

    compute_rewards_ratio_for_delegating: function (cycle) {
      let own_delegated = bigInt(this.get_delegate_spendable_balance(cycle));
      let third_party_delegated = bigInt(
        this.get_delegate_third_party_delegated_balance(cycle),
      );
      let delegated = own_delegated.add(third_party_delegated);
      console.log("rewards_ratio_for_delegating: delegated = " + delegated);
      let own_stake = this.get_delegate_own_staked_balance(cycle);
      console.log("rewards_ratio_for_delegating: own_stake = " + own_stake);
      let third_party_stake =
        this.get_delegate_third_party_staked_balance(cycle);
      console.log(
        "rewards_ratio_for_delegating: third party stake = " +
          third_party_stake,
      );
      let staked = bigInt(third_party_stake).add(own_stake);
      console.log("rewards_ratio_for_delegating: staked = " + staked);
      let res = bigRat(delegated).divide(staked.times(2).add(delegated));
      console.log("rewards_ratio_for_delegating: res = " + res);
      storage_rewards_ratio_for_delegating[cycle + consensus_rights_delay + 2] =
        res;
      return res;
    },

    compute_rewards_ratio_for_staking: function (cycle) {
      let own_delegated = bigInt(this.get_delegate_spendable_balance(cycle));
      let third_party_delegated = bigInt(
        this.get_delegate_third_party_delegated_balance(cycle),
      );
      let delegated = own_delegated.add(third_party_delegated);
      console.log("rewards_ratio_for_staking: delegated = " + delegated);
      let own_stake = this.get_delegate_own_staked_balance(cycle);
      console.log("rewards_ratio_for_staking: own_stake = " + own_stake);
      let third_party_stake =
        this.get_delegate_third_party_staked_balance(cycle);
      console.log(
        "rewards_ratio_for_staking: third party stake = " + third_party_stake,
      );
      let staked = bigInt(third_party_stake).add(own_stake);
      console.log("rewards_ratio_for_staking: staked = " + staked);
      let res = bigRat(staked).times(2).divide(staked.times(2).add(delegated));
      console.log("rewards_ratio_for_staking: res = " + res);
      storage_rewards_ratio_for_staking[cycle + consensus_rights_delay + 2] =
        res;
      return res;
    },

    get_rewards_ratio_for_delegating: function (cycle) {
      return storage_rewards_ratio_for_delegating[cycle];
    },

    get_rewards_ratio_for_staking: function (cycle) {
      return storage_rewards_ratio_for_staking[cycle];
    },

    get_total_estimated_rewards: function (cycle) {
      let coeff = get_coeff(cycle);

      let total_blocks = bigInt(this.baking_reward_fixed_portion(cycle)).times(
        config.blocks_per_cycle,
      );
      let total_bonus = bigInt(
        this.baking_reward_bonus_per_slot(cycle, config.bonus_baking_rewards),
      ).times(config.blocks_per_cycle);
      let total_attestations = bigInt(
        this.reward_from_constants(coeff, config.attestation_rewards),
      ).times(config.blocks_per_cycle);

      let total_rewards = total_blocks
        .add(total_bonus)
        .add(total_attestations)
        .add(this.attestation_reward_per_slot(cycle))
        .add(this.vdf_revelation_tip(cycle));

      let res = bigRat(total_rewards).times(get_delegate_baking_power(cycle));
      storage_estimated_rewards[cycle] = res;
      return res.round();
    },

    get_estimated_rewards_for_staking: function (cycle) {
      let res = bigRat(this.get_rewards_ratio_for_staking(cycle)).times(
        this.get_total_estimated_rewards(cycle),
      );
      return res.round();
    },

    get_estimated_rewards_for_delegating: function (cycle) {
      let res = bigRat(this.get_rewards_ratio_for_delegating(cycle)).times(
        this.get_total_estimated_rewards(cycle),
      );
      return res.round();
    },
  };
};
