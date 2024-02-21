// Implementation of a simple Model View Update

import * as math from 'mathjs';

import Chart from 'chart.js/auto';
import annotationPlugin from 'chartjs-plugin-annotation';
Chart.register(annotationPlugin);

// Helpers

const range = (start, end, step = 1) => {
    let arr = [];
    for (let i = start; i <= end; i = math.floor(i + step, 2)) { arr.push(i) };
    return arr;
}

Math.clip = (number, min, max) => Math.max(min, Math.min(number, max));

const build_data_f = (data, f) => data.map(x => ({x: x, y: f(x)}));

// Protocol constants

const attestation_rewards = 10_240;
const fixed_baking_rewards = 5_120;
const bonus_baking_rewards = 5_120;
const lb_subsidy = 1_280;
const nonce_revelation = 1;
const vdf_tip = 1;

const total_rewards =
      attestation_rewards + fixed_baking_rewards + bonus_baking_rewards +
      lb_subsidy + nonce_revelation + vdf_tip;


// Default model

const ai_activation_cycle = 0;
const minimal_block_time = 10;
const initial_supply = 969_409_614;

const number_of_cycles = 100;

const cycle_idx = range(0, number_of_cycles, 1);

// AI constants

const initial_period = 10;
const transition_period = 50;

const issuance_ratio_initial_min = 4.5/100;
const issuance_ratio_initial_max = 5.5/100;

const issuance_ratio_global_min = 0.25/100;
const issuance_ratio_global_max = 10/100;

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

const total_supply = (c) => c * total_rewards + initial_supply;

// Data making

const supply_data = build_data_f(cycle_idx, (c) => total_supply(c));

// Generate staked ratios
const gen_staked_ratio = (i) => {
    let base = 0.075;
    return (base + i * 0.007)
};

const staked_data = build_data_f(cycle_idx, gen_staked_ratio);

// Formulaes.

const staked_ratio = (c) => {
    let v = staked_data[c];
    return v.y
};

// controls the speed at which the dynamic rate adjusts.
const iota = 0.01;

// minimal and maximal emissions. resp. 0.05% and 5%.
const min_ratio = 0.05/100;
const max_ratio =    5/100;

// the target staked funds ratio 50% and the radius of the interval centered on the target ratio 2%.
const ratio_target = 50/100;
const ratio_radius =  2/100;

// denotes the minimal duration (in days)
// of a Tezos cycle.
const delta = 245760/86400;     // 2.8444..

// denotes the (absolute) distance between the staked funds ratio
// and the interval [ratio_target − ratio_radius, ratio_target + ratio_radius].
const dist = (c) => Math.max(0, Math.abs(staked_ratio(c) - ratio_target) - ratio_radius);

// Static rate.
const compute_static = (c) => (1 / 1600) * (1 / staked_ratio(c) ** 2);

// Dynamic rate.
const compute_dynamic_i = (c) => {
    if (c == ai_activation_cycle) { return 0 }
    else { return Math.sign(ratio_target - staked_ratio(c)) * iota * dist(c) * delta }
};

const compute_dynamic_arr = [];

cycle_idx.reduce((acc, c) => {
    let v = Math.clip(acc + compute_dynamic_i(c), 0, max_ratio - compute_static(c));
    compute_dynamic_arr.push(v);
    return v;
}, 0);

const compute_dynamic = (c) => compute_dynamic_arr[c];

const compute_adaptive = (c) => {
    let v = Math.clip(compute_dynamic(c) + compute_static(c), minimum_ratio(c), maximum_ratio(c));
    return v;
}

// Populate table

const round = (num) => Math.round(num * 1000) / 1000;
const pct = (num) => Math.round(num * 100000) / 1000;

// View

const add_td = (e, v) => {
    let td = document.createElement('td');
    td.textContent = v;
    td.className = 'text-center align-middle';
    e.appendChild(td);
}

let t_body_const = document.querySelector('#tbody-k');
let tr_const = document.createElement('tr');

add_td(tr_const, iota);
add_td(tr_const, ratio_target * 100 + "%");
add_td(tr_const, ratio_radius * 100 + "%");
// add_td(tr_const, min_ratio * 100 + "%"); //
// add_td(tr_const, max_ratio * 100 + "%"); //
t_body_const.appendChild(tr_const);

let t_body_dyn = document.querySelector('#tbody-dyn');

for (let c = 0; c < cycle_idx.length; c++) {
    let tr = document.createElement('tr');

    add_td(tr, c);
    add_td(tr, pct(staked_data[c].y) + "%");
    add_td(tr, pct(compute_static(c)) + "%");
    add_td(tr, round(dist(c)));
    add_td(tr, pct(compute_dynamic_arr[c])  + "%");
    add_td(tr, pct(compute_adaptive(c)) + "%");

    add_td(tr, pct(minimum_ratio(c))  + "%");
    add_td(tr, pct(maximum_ratio(c)) + "%");

    t_body_dyn.appendChild(tr);
}

// data.making

const data_static   = build_data_f(cycle_idx, compute_static);
const data_dynamic  = build_data_f(cycle_idx, compute_dynamic);
const data_adaptive = build_data_f(cycle_idx, compute_adaptive);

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

// Charts

const ai_curve_datasets =
      {
          datasets: [
              {
                  borderColor: 'red',
                  borderWidth: 2,
                  radius: 0,
                  data: data_dynamic,
                  label: 'Dynamic rate'
              },
              {
                  borderColor: 'blue',
                  borderWidth: 2,
                  radius: 0,
                  data: data_static,
                  label: 'Static rate'
              },
              {
                  borderColor: 'green',
                  borderWidth: 3,
                  radius: 0,
                  data: data_adaptive,
                  label: 'Adaptive issuance'
              }
          ]
      };

const ai_curve_chart_config = {
    type: 'line',
    data: ai_curve_datasets,
    options: {
        maintainAspectRatio: true,
        interaction: {
            intersect: false
        },
        plugins: {
            legend: true
        },
        scales: {
            x: {
                type: 'linear'
            }
        }
    }
};

const ai_curve_chart = new Chart(document.getElementById('ai-curve'), ai_curve_chart_config);

// Staked chart

const staked_chart_data = {
    labels: range(0, number_of_cycles, 1),
    datasets: [
        {
            label: 'Stacked ratio',
            data: staked_data,
            backgroundColor: '#333',
            borderColor: 'rgb(255, 99, 132)',
            borderWidth: 0
        }]
};

const staked_chart_config = {
    type: 'bar',
    data: staked_chart_data,
    options: {
        scales: {
            x: {
                stacked: true,
            },
            y: {
                stacked: true,
                beginAtZero: true
            }
        },
    },
};

const staked_chart = new Chart(document.getElementById('staked-chart'), staked_chart_config);
