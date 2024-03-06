import bigRat from "big-rational";
import bigInt from "big-integer";

const clip = (number, min, max) => Math.max(min, Math.min(number, max));

// Constants

const seconds_per_day = bigRat(60 * 60 * 24); // 86400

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

const storage_issuance_static = Array(1000).fill(0);
const storage_issuance_bonus = Array(1000).fill(0);
const storage_issuance_coeff = Array(1000).fill(bigRat.one);
const storage_staked_ratio = Array(1000).fill(0);

const storage_min_ratio = Array(1000).fill(0);
const storage_max_ratio = Array(1000).fill(0);

const storage_baking_reward_fixed_portion = Array(1000).fill(0);
const storage_baking_reward_bonus_per_slot = Array(1000).fill(0);
const storage_attestation_reward_per_slot = Array(1000).fill(0);
const storage_seed_nonce_revelation_tip = Array(1000).fill(0);
const storage_vdf_revelation_tip = Array(1000).fill(0);

const storage_estimated_number_of_blocks_baked = Array(1000).fill(0);
const storage_estimated_number_of_attestations = Array(1000).fill(0);
const storage_estimated_rewards_for_fixed_portion_baking = Array(1000).fill(0);
const storage_estimated_rewards_for_baking_bonus = Array(1000).fill(0);
const storage_estimated_rewards_for_nonce_revelation = Array(1000).fill(0);
const storage_estimated_rewards_for_vdf_revelation = Array(1000).fill(0);
const storage_estimated_rewards = Array(1000).fill(0);

const storage_baking_power = Array(1000).fill(0);
const storage_rewards_ratio_for_delegating = Array(1000).fill(1);
const storage_rewards_ratio_for_staking = Array(1000).fill(1);

const storage_delegate_spendable_balance = Array(1000).fill(0);
const storage_delegate_third_party_delegated_balance = Array(1000).fill(0);
const storage_delegate_own_staked_balance = Array(1000).fill(0);
const storage_delegate_third_party_staked_balance = Array(1000).fill(0);

const storage_delegate_considered_staked_balance = Array(1000).fill(0);
const storage_delegate_considered_delegated_balance = Array(1000).fill(0);
const storage_delegate_over_staked_balance = Array(1000).fill(0);
const storage_delegate_over_delegated_balance = Array(1000).fill(0);

const storage_delegate_available_staked_balance = Array(1000).fill(0);

const storage_delegate_available_delegated_balance = Array(1000).fill(0);

const storage_delegate_rewards_baking_fee = Array(1000).fill(0);

const storage_current_yearly_rate_value = Array(1000).fill(0);

const storage_estimated_rewards_for_staking = Array(1000).fill(0);

const storage_estimated_rewards_for_delegating = Array(1000).fill(0);

// Getters.

const get_coeff = (c) => bigRat(storage_issuance_coeff[c]);

const get_staked_ratio = (c) => bigRat(storage_staked_ratio[c]);

const get_static_rate = (c) => bigRat(storage_issuance_static[c]);

const get_bonus_rate = (c) => bigRat(storage_issuance_bonus[c]);

const get_min_ratio = (c) => bigRat(storage_min_ratio[c]);

const get_max_ratio = (c) => bigRat(storage_max_ratio[c]);

const get_delegate_spendable_balance = (c) =>
  storage_delegate_spendable_balance[c];

const get_delegate_third_party_delegated_balance = (c) =>
  storage_delegate_third_party_delegated_balance[c];

const get_delegate_own_staked_balance = (c) =>
  storage_delegate_own_staked_balance[c];

const get_delegate_third_party_staked_balance = (c) =>
  storage_delegate_third_party_staked_balance[c];

const get_delegate_baking_power = (c) => storage_baking_power[c];

const get_rewards_ratio_for_delegating = (c) =>
  storage_rewards_ratio_for_delegating[c];

const get_rewards_ratio_for_staking = (c) =>
  storage_rewards_ratio_for_staking[c];

const get_delegate_over_staked_balance = (c) =>
  storage_delegate_over_staked_balance[c];

const get_delegate_over_delegated_balance = (c) =>
  storage_delegate_over_delegated_balance[c];

const get_delegate_considered_staked_balance = (c) =>
  storage_delegate_considered_staked_balance[c];

const get_delegate_considered_delegated_balance = (c) =>
  storage_delegate_considered_delegated_balance[c];

const get_delegate_available_staked_balance = (c) =>
  storage_delegate_available_staked_balance[c];

const get_delegate_available_delegated_balance = (c) =>
  storage_delegate_available_delegated_balance[c];

const get_delegate_rewards_baking_fee = (c) =>
  storage_delegate_rewards_baking_fee[c];

const get_current_yearly_rate_value = (c) =>
  storage_current_yearly_rate_value[c];

const get_baking_reward_fixed_portion = (c) =>
  storage_baking_reward_fixed_portion[c];

const get_baking_reward_bonus_per_slot = (c) =>
  storage_baking_reward_bonus_per_slot[c];

const get_attestation_reward_per_slot = (c) =>
  storage_attestation_reward_per_slot[c];

const get_seed_nonce_revelation_tip = (c) =>
  storage_seed_nonce_revelation_tip[c];

const get_vdf_revelation_tip = (c) => storage_vdf_revelation_tip[c];

const get_estimated_rewards = (c) => storage_estimated_rewards[c];

const get_estimated_rewards_for_staking = (c) =>
  storage_estimated_rewards_for_staking[c];

const get_estimated_rewards_for_delegating = (c) =>
  storage_estimated_rewards_for_delegating[c];

const get_estimated_number_of_blocks_baked = (c) =>
  storage_estimated_number_of_blocks_baked[c];

const get_estimated_number_of_attestations = (c) =>
  storage_estimated_number_of_attestations[c];

const get_estimated_rewards_for_fixed_portion_baking = (c) =>
  storage_estimated_rewards_for_fixed_portion_baking[c];

const get_estimated_rewards_for_baking_bonus = (c) =>
  storage_estimated_rewards_for_baking_bonus[c];

const get_estimated_rewards_for_nonce_revelation = (c) =>
  storage_estimated_rewards_for_nonce_revelation[c];

const get_estimated_rewards_for_vdf_revelation = (c) =>
  storage_estimated_rewards_for_vdf_revelation[c];

// Export

module.exports = (config) => {
  const sum_weight =
    config.proto.attestation_rewards +
    config.proto.fixed_baking_rewards +
    config.proto.bonus_baking_rewards +
    config.proto.nonce_revelation +
    config.proto.vdf_tip;

  const is_ai_activated = (cycle) => config.chain.ai_activation_cycle <= cycle;

  const in_initial_period = (cycle) => {
    let l = config.chain.ai_activation_cycle < cycle;
    let r = cycle <= initial_period + config.chain.ai_activation_cycle;
    return l && r;
  };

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
    let base_rewards = rewards.divide(d);
    return mul_ratio_z(base_rewards, num, den);
  };

  const compute_baking_reward_bonus_per_slot = (c) => {
    let coeff = get_coeff(c);
    let bonus_committee_size =
      config.proto.consensus_committee_size - config.proto.consensus_threshold;
    if (bonus_committee_size == 0) {
      return 0;
    }
    let res = reward_from_constants(
      coeff,
      config.proto.bonus_baking_rewards,
      bonus_committee_size,
    );
    storage_baking_reward_bonus_per_slot[c] = res;
  };

  const current_rewards_per_minute = (c) => {
    return bigRat(get_coeff(c)).times(
      config.proto.base_total_issued_per_minute,
    );
  };

  const compute_current_yearly_rate_value = (c) => {
    let min_per_year = 525600;
    let total_supply = config.chain.get_total_supply(c);
    let f = current_rewards_per_minute(c);
    f = f.divide(total_supply); // issuance rate per minute
    f = f.times(min_per_year); // issuance rate per year
    let res = f.times(100);
    storage_current_yearly_rate_value[c] = res;
  };

  const compute_attestation_reward_per_slot = (c) => {
    let coeff = get_coeff(c);
    let res = reward_from_constants(
      coeff,
      config.proto.attestation_rewards,
      config.proto.consensus_committee_size,
    );
    storage_attestation_reward_per_slot[c] = res;
  };

  const compute_seed_nonce_revelation_tip = (c) => {
    let coeff = get_coeff(c);
    let res = reward_from_constants(
      coeff,
      config.proto.nonce_revelation * config.proto.blocks_per_commitment,
    );
    storage_seed_nonce_revelation_tip[c] = res;
  };

  const compute_baking_reward_fixed_portion = (c) => {
    let coeff = get_coeff(c);
    let res = reward_from_constants(coeff, config.proto.fixed_baking_rewards);
    storage_baking_reward_fixed_portion[c] = res;
  };

  const compute_vdf_revelation_tip = (c) => {
    let coeff = get_coeff(c);
    let res = reward_from_constants(
      coeff,
      config.proto.vdf_tip * config.proto.blocks_per_commitment,
    );
    storage_vdf_revelation_tip[c] = res;
  };

  const compute_static = (staked_ratio) => {
    let res = bigRat(1600).multiply(staked_ratio.pow(2)).reciprocate();
    return res;
  };

  const compute_bonus = (
    issuance_ratio_max,
    staked_ratio,
    seconds_per_cycle,
    base_reward_coeff_ratio,
    previous_bonus,
  ) => {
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
    return Math.min(new_bonus, max_new_bonus);
    // Issuance_bonus_repr.of_Q ~max_bonus new_bonus
  };

  const compute_coeff = (
    issuance_ratio_max,
    issuance_ratio_min,
    base_reward_coeff_ratio,
    total_supply,
    bonus,
  ) => {
    let min_per_year = 525_600;
    if (config.proto.base_total_issued_per_minute == 0) {
      return 1;
    } else {
      let f1 = bigRat(base_reward_coeff_ratio).add(bonus);
      let f2 = clip(f1, issuance_ratio_min, issuance_ratio_max);
      let f3 = bigRat(f2).divide(min_per_year);
      let f4 = f3.multiply(total_supply);
      let f5 = f4.divide(config.proto.base_total_issued_per_minute);
      return f5;
    }
  };

  const compute_reward_coeff = (current_cycle) => {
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
      let base_reward_coeff_ratio = compute_static(staked_ratio);
      storage_issuance_static[new_cycle] = base_reward_coeff_ratio;
      base_reward_coeff_ratio = clip(
        base_reward_coeff_ratio,
        issuance_ratio_min,
        issuance_ratio_max,
      );
      let bonus = compute_bonus(
        issuance_ratio_max,
        staked_ratio,
        seconds_per_cycle,
        base_reward_coeff_ratio,
        previous_bonus,
      );
      let coeff = compute_coeff(
        issuance_ratio_max,
        issuance_ratio_min,
        base_reward_coeff_ratio,
        total_supply,
        bonus,
      );

      storage_issuance_bonus[for_cycle] = bonus;
      storage_issuance_coeff[for_cycle] = coeff;
    }
  };

  const compute_delegate_baking_power = (cycle) => {
    let own_staked = bigInt(get_delegate_own_staked_balance(cycle));

    let third_party_staked = bigInt(
      get_delegate_third_party_staked_balance(cycle),
    );

    let max_third_party_staked = own_staked.times(
      Math.min(
        config.delegate_policy.limit_of_staking_over_baking,
        config.proto.max_limit_of_staking_over_baking,
      ),
    );

    let over_staked = third_party_staked.gt(max_third_party_staked)
      ? third_party_staked.minus(max_third_party_staked)
      : bigInt.zero;

    storage_delegate_over_staked_balance[cycle] = over_staked;

    let considered_staked = own_staked
      .add(third_party_staked)
      .minus(over_staked);

    storage_delegate_considered_staked_balance[cycle] = considered_staked;

    let available_staked = third_party_staked.gt(max_third_party_staked)
      ? bigInt.zero
      : max_third_party_staked.minus(third_party_staked);

    storage_delegate_available_staked_balance[cycle] = available_staked;

    let own_delegated = bigInt(get_delegate_spendable_balance(cycle));

    let third_party_delegated = bigInt(
      get_delegate_third_party_delegated_balance(cycle),
    );

    let extended_delegated = own_delegated
      .add(third_party_delegated)
      .add(over_staked);

    let max_delegated = considered_staked.times(9);

    let over_delegated = extended_delegated.gt(max_delegated)
      ? extended_delegated.minus(max_delegated)
      : bigInt.zero;

    storage_delegate_over_delegated_balance[cycle] = over_delegated;

    let available_delegated = extended_delegated.gt(max_delegated)
      ? bigInt.zero
      : max_delegated.minus(extended_delegated);

    storage_delegate_available_delegated_balance[cycle] = available_delegated;

    let considered_delegated = extended_delegated.minus(over_delegated);

    storage_delegate_considered_delegated_balance[cycle] = considered_delegated;

    let ratio_for_staking = bigRat(considered_staked.times(2)).divide(
      considered_staked.times(2).add(considered_delegated),
    );

    let ratio_for_delegating = bigRat(considered_delegated).divide(
      considered_staked.times(2).add(considered_delegated),
    );

    storage_rewards_ratio_for_staking[
      cycle + config.proto.consensus_rights_delay + 2
    ] = ratio_for_staking;

    storage_rewards_ratio_for_delegating[
      cycle + config.proto.consensus_rights_delay + 2
    ] = ratio_for_delegating;

    let total_staked = bigInt(config.chain.get_total_frozen_stake(cycle));
    let total_delegated = bigInt(config.chain.get_total_delegated(cycle));

    let baking_power = bigRat(
      considered_staked.times(2).add(considered_delegated),
    ).divide(total_staked.times(2).add(total_delegated));

    storage_baking_power[cycle + config.proto.consensus_rights_delay + 2] =
      baking_power;
  };

  const compute_estimated_rewards = (cycle) => {
    let estimated_number_of_blocks_baked = bigRat(config.proto.blocks_per_cycle)
      .times(get_delegate_baking_power(cycle))
      .floor();

    let estimated_rewards_for_fixed_portion_baking =
      estimated_number_of_blocks_baked
        .times(get_baking_reward_fixed_portion(cycle))
        .floor();

    let bonus_committee_size =
      config.proto.consensus_committee_size - config.proto.consensus_threshold;

    let estimated_rewards_for_baking_bonus = estimated_number_of_blocks_baked
      .times(get_baking_reward_bonus_per_slot(cycle))
      .times(bonus_committee_size);

    let estimated_number_of_attestations = bigRat(config.proto.blocks_per_cycle)
      .times(config.proto.consensus_committee_size)
      .times(get_delegate_baking_power(cycle))
      .floor();

    let estimated_rewards_for_attestations =
      estimated_number_of_attestations.times(
        get_attestation_reward_per_slot(cycle),
      );

    let estimated_rewards_for_nonce_revelation =
      cycle == 0
        ? bigInt.zero
        : get_estimated_number_of_blocks_baked(cycle - 1).times(
            get_seed_nonce_revelation_tip(cycle),
          );

    let estimated_rewards_for_vdf_revelation = bigInt(
      config.proto.blocks_per_cycle,
    )
      .divide(config.proto.blocks_per_commitment)
      .times(get_vdf_revelation_tip(cycle));

    let estimated_rewards = estimated_rewards_for_fixed_portion_baking
      .add(estimated_rewards_for_baking_bonus)
      .add(estimated_rewards_for_attestations)
      .add(estimated_rewards_for_nonce_revelation)
      .add(estimated_rewards_for_vdf_revelation);

    storage_estimated_number_of_blocks_baked[cycle] =
      estimated_number_of_blocks_baked;

    storage_estimated_number_of_attestations[cycle] =
      estimated_number_of_attestations;

    storage_estimated_rewards_for_fixed_portion_baking[cycle] =
      estimated_rewards_for_fixed_portion_baking;

    storage_estimated_rewards_for_baking_bonus[cycle] =
      estimated_rewards_for_baking_bonus;

    storage_estimated_rewards_for_nonce_revelation[cycle] =
      estimated_rewards_for_nonce_revelation;

    storage_estimated_rewards_for_vdf_revelation[cycle] =
      estimated_rewards_for_vdf_revelation;

    storage_estimated_rewards[cycle] = estimated_rewards;
  };

  const compute_estimated_rewards_for_staking = (c) => {
    let res = bigRat(get_rewards_ratio_for_staking(c))
      .times(get_estimated_rewards(c))
      .round();
    storage_estimated_rewards_for_staking[c] = res;
  };

  const compute_estimated_rewards_for_delegating = (c) => {
    let res = bigRat(get_rewards_ratio_for_delegating(c))
      .times(get_estimated_rewards(c))
      .round();
    storage_estimated_rewards_for_delegating[c] = res;
  };

  let compute_estimated_rewards_from_fees = (c) => {
    let res = bigRat(get_estimated_rewards_for_delegating(c))
      .times(config.delegate_policy.fee)
      .round();
    storage_delegate_rewards_baking_fee[c] = res;
  };

  const compute_delegate_own_spendable_balance = (cycle) => {
    let rewards_from_delegating = get_estimated_rewards_for_delegating(
      cycle - 1,
    );

    let own_rewards_from_delegating_fees = rewards_from_delegating
      .times(config.delegate_policy.fee)
      .round();

    let rewards_from_delegating_stripped = rewards_from_delegating.minus(
      own_rewards_from_delegating_fees,
    );

    let num = get_delegate_spendable_balance(cycle - 1);

    let den =
      get_delegate_spendable_balance(cycle - 1) +
      get_delegate_third_party_delegated_balance(cycle - 1);

    let ratio = bigRat(num).divide(den);

    let own_rewards_from_delegating_stripped = rewards_from_delegating_stripped
      .times(ratio)
      .round();

    storage_delegate_spendable_balance[cycle] =
      storage_delegate_spendable_balance[cycle - 1] +
      own_rewards_from_delegating_stripped +
      own_rewards_from_delegating_fees;
  };

  const compute_delegate_third_party_delegated_balance = (cycle) => {
    let rewards_from_delegating_stripped = get_estimated_rewards_for_delegating(
      cycle - 1,
    ).times(1 - config.delegate_policy.fee);

    let num = get_delegate_third_party_delegated_balance(cycle - 1);

    let den =
      get_delegate_spendable_balance(cycle - 1) +
      get_delegate_third_party_delegated_balance(cycle - 1);

    let ratio = bigRat(num).divide(den);

    let third_party_rewards_from_delegating_stripped =
      rewards_from_delegating_stripped.times(ratio).round();

    storage_delegate_third_party_delegated_balance[cycle] =
      storage_delegate_third_party_delegated_balance[cycle - 1] +
      third_party_rewards_from_delegating_stripped;
  };

  const compute_delegate_own_staked_balance = (cycle) => {
    let rewards_from_staking = get_estimated_rewards_for_staking(cycle - 1);

    let own_rewards_from_staking_edge = rewards_from_staking
      .times(config.delegate_policy.edge_of_baking_over_staking)
      .round();

    let rewards_from_staking_stripped = rewards_from_staking.minus(
      own_rewards_from_staking_edge,
    );

    let num = get_delegate_own_staked_balance(cycle - 1);

    let den =
      get_delegate_own_staked_balance(cycle - 1) +
      get_delegate_third_party_staked_balance(cycle - 1);

    let ratio = bigRat(num).divide(den);

    let own_rewards_from_staking_stripped = rewards_from_staking_stripped
      .times(ratio)
      .round();

    storage_delegate_own_staked_balance[cycle] =
      storage_delegate_own_staked_balance[cycle - 1] +
      own_rewards_from_staking_stripped +
      own_rewards_from_staking_edge;
  };

  const compute_delegate_third_party_staked_balance = (cycle) => {
    let rewards_from_staking = get_estimated_rewards_for_staking(cycle - 1);

    let own_rewards_from_staking_edge = rewards_from_staking
      .times(config.delegate_policy.edge_of_baking_over_staking)
      .round();

    let rewards_from_staking_stripped = rewards_from_staking.minus(
      own_rewards_from_staking_edge,
    );

    let num = get_delegate_third_party_staked_balance(cycle - 1);

    let den =
      get_delegate_own_staked_balance(cycle - 1) +
      get_delegate_third_party_staked_balance(cycle - 1);

    let ratio = bigRat(num).divide(den);

    let third_party_rewards_from_staking_stripped =
      rewards_from_staking_stripped.times(ratio).round();

    storage_delegate_third_party_staked_balance[cycle] =
      storage_delegate_third_party_staked_balance[cycle - 1] +
      third_party_rewards_from_staking_stripped;
  };

  const storage_set_handler = (f, store, n, g) => {
    f(n) == -1 ? g(n) : (store[n] = f(n));
  };

  const compute_balances = (cycle) => {
    if (cycle == 0) {
      storage_set_handler(
        config.chain.get_delegate_spendable_balance,
        storage_delegate_spendable_balance,
        0,
        (_) => 0,
      );
      storage_set_handler(
        config.chain.get_delegate_third_party_delegated_balance,
        storage_delegate_third_party_delegated_balance,
        0,
        (_) => 0,
      );
      storage_set_handler(
        config.chain.get_delegate_own_staked_balance,
        storage_delegate_own_staked_balance,
        0,
        (_) => 0,
      );
      storage_set_handler(
        config.chain.get_delegate_third_party_staked_balance,
        storage_delegate_third_party_staked_balance,
        0,
        (_) => 0,
      );
    } else if (cycle > 0) {
      storage_set_handler(
        config.chain.get_delegate_spendable_balance,
        storage_delegate_spendable_balance,
        cycle,
        compute_delegate_own_spendable_balance,
      );
      storage_set_handler(
        config.chain.get_delegate_third_party_delegated_balance,
        storage_delegate_third_party_delegated_balance,
        cycle,
        compute_delegate_third_party_delegated_balance,
      );
      storage_set_handler(
        config.chain.get_delegate_own_staked_balance,
        storage_delegate_own_staked_balance,
        cycle,
        compute_delegate_own_staked_balance,
      );
      storage_set_handler(
        config.chain.get_delegate_third_party_staked_balance,
        storage_delegate_third_party_staked_balance,
        cycle,
        compute_delegate_third_party_staked_balance,
      );
    }
  };

  for (
    let cycle = 0;
    cycle < config.data.cycles - config.proto.consensus_rights_delay - 3;
    cycle++
  ) {
    compute_reward_coeff(cycle);

    compute_seed_nonce_revelation_tip(cycle);
    compute_vdf_revelation_tip(cycle);
    compute_attestation_reward_per_slot(cycle);
    compute_baking_reward_fixed_portion(cycle);
    compute_baking_reward_bonus_per_slot(cycle);

    compute_estimated_rewards(cycle);

    compute_balances(cycle);
    compute_delegate_baking_power(cycle);
    compute_current_yearly_rate_value(cycle);
    compute_estimated_rewards_for_staking(cycle);
    compute_estimated_rewards_for_delegating(cycle);
    compute_estimated_rewards_from_fees(cycle);
  }

  return {
    is_ai_activated,

    in_initial_period,

    in_transition_period,

    in_after_period,

    get_coeff,

    get_staked_ratio,

    get_static_rate,

    get_bonus_rate,

    get_min_ratio,

    get_max_ratio,

    get_delegate_spendable_balance,

    get_delegate_third_party_delegated_balance,

    get_delegate_own_staked_balance,

    get_delegate_third_party_staked_balance,

    get_delegate_baking_power,

    get_rewards_ratio_for_delegating,

    get_rewards_ratio_for_staking,

    get_delegate_over_staked_balance,

    get_delegate_over_delegated_balance,

    get_delegate_considered_staked_balance,

    get_delegate_considered_delegated_balance,

    get_delegate_available_staked_balance,

    get_delegate_available_delegated_balance,

    get_delegate_rewards_baking_fee,

    get_current_yearly_rate_value,

    get_baking_reward_fixed_portion,

    get_baking_reward_bonus_per_slot,

    get_attestation_reward_per_slot,

    get_seed_nonce_revelation_tip,

    get_vdf_revelation_tip,

    get_estimated_rewards,

    get_estimated_rewards_for_staking,

    get_estimated_rewards_for_delegating,

    get_estimated_number_of_blocks_baked,

    get_estimated_number_of_attestations,

    get_estimated_rewards_for_fixed_portion_baking,

    get_estimated_rewards_for_baking_bonus,

    get_estimated_rewards_for_nonce_revelation,

    get_estimated_rewards_for_vdf_revelation,
  };
};
