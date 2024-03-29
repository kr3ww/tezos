// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

const path = require('node:path')
module.exports = { print_analysis }
const utils = require("./utils")
const OUTPUT_STORE = 'queue_storing_data.csv'
const OUTPUT_READ = 'block_in_progress_reading_data.csv'
const READ_UPPER_BOUND = 500_000_000
const STORE_UPPER_BOUND = 1_100_000_000

function print_analysis(infos, dir = "analysis_result") {
    const read_data = infos.runs_infos.filter((d) => !!d.block_in_progress_read);
    let mlr_read = utils.make_lr(read_data, (x) => x.block_in_progress_read, (y) => y.block_in_progress_read_ticks)
    console.log(`[read] Computed LR: ${utils.print_lr(mlr_read)} `)
    let error_read = utils.print_summary_errors(read_data, datum => { return datum.block_in_progress_read_ticks - READ_UPPER_BOUND }, "[read]")

    utils.print_csv(dir, OUTPUT_READ, read_data, ["benchmark_name", "block_in_progress_read", "block_in_progress_read_ticks"])

    const store_data = infos.runs_infos.filter((d) => !!d.block_in_progress_store);
    let mlr_store = utils.make_lr(store_data, (x) => x.block_in_progress_store, (y) => y.block_in_progress_store_ticks)
    console.log(`[store] Computed LR: ${utils.print_lr(mlr_store)} `)
    let error_store = utils.print_summary_errors(store_data, datum => { return datum.block_in_progress_store_ticks - STORE_UPPER_BOUND }, "[store]")

    utils.print_csv(dir, OUTPUT_STORE, store_data, ["benchmark_name", "block_in_progress_store", "block_in_progress_store_ticks"])

    return error_read + error_store;
}
