// The following code is based on two Nomadic Labs blog posts:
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

// Liquidity Baking subsidy.
const lb_subsidy = 1_280;

// Nonce revelation tip.
const nonce_revelation = 1;

// VDF tip.
const vdf_tip = 1;

// Total sum of all weights.
const total_rewards =
      attestation_rewards + fixed_baking_rewards + bonus_baking_rewards +
      lb_subsidy + nonce_revelation + vdf_tip;

// This sum is expected to be 21762.
console.assert(total_rewards === 21762, "unexpected total reward sum of all weights.",);

// TBD. The first cycle where Adaptive Issuance is active.
const ai_activation_cycle = 0;

// As defined in the next protocol.
const minimal_block_time = 10;

// TBD. The initial supply at ai_activation_cycle. Should correspond to
// https://gitlab.com/tezos/tezos/-/merge_requests/11996/diffs#f0fe2bdc157b1b877f016cbdc1330398675b8632_225_230
const initial_supply = 969_409_614;

// AI constants

const initial_period = 10;      // in cycles
const transition_period = 50;   // in cycles

const issuance_ratio_initial_min = 4.5/100; // 4.5%
const issuance_ratio_initial_max = 5.5/100; // 5.5%

const issuance_ratio_global_min = 0.25/100; // 0.25%
const issuance_ratio_global_max = 10/100;   // 10%

const kmin = (issuance_ratio_initial_min - issuance_ratio_global_min) / transition_period;

const kmax = (issuance_ratio_global_max - issuance_ratio_initial_max) / transition_period;

const transition_min = (c) =>
      issuance_ratio_initial_min - kmin * (c - ai_activation_cycle - initial_period);

const transition_max = (c) =>
      issuance_ratio_initial_max + kmax * (c - ai_activation_cycle - initial_period);

const minimum_ratio = (c) => {
    if (c <= ai_activation_cycle + initial_period)
    { return issuance_ratio_initial_min }
    else if (c <= ai_activation_cycle + initial_period + transition_period)
    { return transition_min(c) }
    else
    { return issuance_ratio_global_min }
};

const maximum_ratio = (c) => {
    if (c <= ai_activation_cycle + initial_period)
    { return issuance_ratio_initial_max }
    else if (c <= ai_activation_cycle + initial_period + transition_period)
    { return transition_max(c) }
    else
    { return issuance_ratio_global_max }
};

const total_supply = (c) => {
    if (c == ai_activation_cycle) { return initial_supply; }
    else {return (c * total_rewards + total_supply(c - 1)) }
};

// Controls the speed at which the dynamic rate adjusts.
const iota = 0.01;

// The target staked funds ratio 50% and the radius of the interval centered on the target ratio 2%.
const ratio_target = 50/100;
const ratio_radius =  2/100;

// Denotes the minimal duration (in days) of a Tezos cycle.
// Fixme. We need to update the blogpost ?
// (blocks_per_cycle * minimal_block_time) / seconds per day
const delta = (24576 * minimal_block_time) / 86400;

// Denotes the (absolute) distance between the staked funds ratio
// and the interval [ratio_target − ratio_radius, ratio_target + ratio_radius].
const dist = (c) => Math.max(0, Math.abs(staked_ratio(c) - ratio_target) - ratio_radius);

// Compute static ratio.
const compute_static = (c) => (1 / 1600) * (1 / staked_ratio(c) ** 2);

// Compute dynamic ratio.
// Later we will use an array to allow memoization for the compute_dynamic function.
const compute_dynamic = (c) => {
    if (c == ai_activation_cycle) { return 0 }
    else {
        let x = Math.sign(ratio_target - staked_ratio(c)) * iota * dist(c) * delta;
        let y = compute_dyn(c - 1);
        Math.clip(x + y, 0, maximum_ratio(c) - compute_static(c));
    }
};

const compute_adaptive = (c) => {
    let v = Math.clip(compute_dynamic(c) + compute_static(c), minimum_ratio(c), maximum_ratio(c));
    return v;
};

// Adaptive Issuance per block

const maximum_number_of_blocks = (365 * 24 * 60 * 60) / minimal_block_time;

const fixed_baking_rewards_ratio = fixed_baking_rewards / total_rewards;
const bonus_baking_rewards_ratio = bonus_baking_rewards / total_rewards;

const issuance_block = (c) => adaptive(c) / maximum_number_of_blocks * total_supply(c - 5);

const reward_fixed_baking = (c) => fixed_baking_rewards_ratio * issuance_block(c);
const reward_bonus_baking = (c) => bonus_baking_rewards_ratio * issuance_block(c);

const attestation_baking_rewards_ratio = attestation_rewards / total_rewards;

const reward_attestation = (c) => attestation_baking_rewards_ratio * issuance_block(c);

const tip_vdf_ratio = vdf_tip / total_rewards;
const tip_vdf = (c) => 128 * tip_vdf_ratio * issuance_block(c);

const tip_nr_ratio = nonce_revelation / total_rewards;
const tip_nr = (c) => 128 * tip_vdf_ratio * issuance_block(c);

const subsidy_lb_ratio = lb_subsidy / total_rewards;
const subsidy_lb = (c) => subsidy_lb_ratio * issuance_block(c);
