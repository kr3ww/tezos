// The following code is based on two Nomadic Labs posts:
// - Adaptive Issuance and Staking.
// https://research-development.nomadic-labs.com/adaptive-issuance.html
// - [Draft] Adaptive Issuance - Progressive min max.
// https://docs.google.com/document/d/1vqAhfAICAtJCui8vrNn-8B-Z_qB3OUOMrbFwIdEypJY/edit#heading=h.cij2wsmiacen

Math.clip = (number, min, max) => Math.max(min, Math.min(number, max));

const staked_ratio_of_cycle = (c) => 16.5/100;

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
      attestation_rewards + fixed_baking_rewards + bonus_baking_rewards +
      nonce_revelation + vdf_tip;

// This sum is expected to be 20482.
console.assert(total_rewards === 20482, "unexpected total reward sum of all weights.",);

// As defined in protocol P.
const minimal_block_time = 10;
const blocks_per_cycle = 24576;

// TBD. The initial supply at ai_activation_cycle.
const initial_supply = 992_695_499;
const initial_supply_cycle = 707;

const total_supply = c => {
    if (c == initial_supply_cycle) { return initial_supply; }
    else {return ((c - ai_activation_cycle) * total_rewards + initial_supply) }
};

// TBD. The first cycle where Adaptive Issuance is active.
const ai_activation_cycle = 717;

// AI constants
const initial_period    = 10;      // in cycles
const transition_period = 50;   // in cycles

const issuance_ratio_initial_min = 4.5/100; // 4.5%
const issuance_ratio_initial_max = 5.5/100; // 5.5%

const issuance_ratio_global_min = 0.25/100; // 0.25%
const issuance_ratio_global_max = 10/100;   // 10%

const consensus_rights_delay = 5;

const kmin = (issuance_ratio_initial_min - issuance_ratio_global_min) / transition_period;

const kmax = (issuance_ratio_global_max - issuance_ratio_initial_max) / transition_period;

const transition_min = c =>
      issuance_ratio_initial_min - kmin * (c - ai_activation_cycle - initial_period);

const transition_max = c =>
      issuance_ratio_initial_max + kmax * (c - ai_activation_cycle - initial_period);

const minimum_ratio = c => {
    if (c <= ai_activation_cycle + initial_period)
    { return issuance_ratio_initial_min }
    else if (c <= ai_activation_cycle + initial_period + transition_period)
    { return transition_min(c) }
    else
    { return issuance_ratio_global_min }
};

const maximum_ratio = c => {
    if (c <= ai_activation_cycle + initial_period)
    { return issuance_ratio_initial_max }
    else if (c <= ai_activation_cycle + initial_period + transition_period)
    { return transition_max(c) }
    else
    { return issuance_ratio_global_max }
};

// Controls the speed at which the dynamic rate adjusts.
const iota = 0.01;

// The target staked funds ratio 50% and the radius of the interval centered on the target ratio 2%.
const ratio_target = 50/100;
const ratio_radius =  2/100;

// Denotes the minimal duration (in days) of a Tezos cycle.
const seconds_per_day = 60 * 60 * 24; // 86400
const delta = (blocks_per_cycle * minimal_block_time) / seconds_per_day;

// Denotes the (absolute) distance between the staked funds ratio
// and the interval [ratio_target − ratio_radius, ratio_target + ratio_radius].
const dist = staked_ratio => Math.max(0, Math.abs(staked_ratio - ratio_target) - ratio_radius);

// Compute static ratio.
const compute_static = staked_ratio => (1 / 1600) * (1 / staked_ratio ** 2);

// Compute dynamic ratio.
// Later we will use an array to allow memoization for the compute_dynamic function.
// Fixme: 'assuming Adaptive Issuance is activated with a dynamic ratio of 0'
const compute_dynamic = (c) => {
    if (c <= ai_activation_cycle) { return 0 }
    else {
        let x = Math.sign(ratio_target - staked_ratio_of_cycle(c)) * iota * dist(staked_ratio_of_cycle(c)) * delta;
        let y = compute_dynamic(c - 1);
        return Math.clip(x + y, 0, maximum_ratio(c) - compute_static(staked_ratio_of_cycle(c)));
    }
};

const compute_adaptive = (c) => {
    let v = compute_dynamic(c) + compute_static(staked_ratio_of_cycle(c));
    return Math.clip(v, minimum_ratio(c), maximum_ratio(c));
};

// Adaptive Issuance per block

// The issuance rate computed at a cycle c defines the issuance rate
// for the cycle c + consensus_rights_delay + 1

const maximum_number_of_blocks = (365 * 24 * 60 * 60) / minimal_block_time;

const fixed_baking_rewards_ratio = fixed_baking_rewards / total_rewards;
const bonus_baking_rewards_ratio = bonus_baking_rewards / total_rewards;

const issuance_block = c => compute_adaptive(c) / maximum_number_of_blocks * total_supply(c - 5);

const reward_fixed_baking = c => fixed_baking_rewards_ratio * issuance_block(c);
const reward_bonus_baking = c => bonus_baking_rewards_ratio * issuance_block(c);

const attestation_baking_rewards_ratio = attestation_rewards / total_rewards;

const reward_attestation = c => attestation_baking_rewards_ratio * issuance_block(c);

const tip_vdf_ratio = vdf_tip / total_rewards;
const tip_vdf = (c) => 128 * tip_vdf_ratio * issuance_block(c);

const tip_nr_ratio = nonce_revelation / total_rewards;
const tip_nr = (c) => 128 * tip_vdf_ratio * issuance_block(c - consensus_rights_delay - 1);

export {
    compute_adaptive,
    reward_attestation,
    reward_fixed_baking,
    reward_bonus_baking,
    issuance_block,
    tip_vdf,
    tip_nr
};
