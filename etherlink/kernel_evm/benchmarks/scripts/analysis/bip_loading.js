// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

const path = require('node:path')
module.exports = { print_analysis }
const utils = require("./utils")
const OUTPUT = 'bip_loading.csv'

function print_analysis(infos, dir = "analysis_result") {
    // prepare data
    let data = infos.bip_loading
    utils.print_csv(dir, OUTPUT, data, ["benchmark_name", "next_bip_ticks", "bip_size", "chunks_in_bip", "txs_in_bip"])

    let mlr = utils.make_lr(data, (x) => x.bip_size, (y) => y.next_bip_ticks)
    console.log(`Linear Regression: ${utils.print_lr(mlr, "bip_size")} `)

    return 0 //utils.print_summary_errors(infos.fetch_data, datum => { return datum.ticks - UPPER_BOUND })
}
