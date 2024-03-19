// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

const path = require('node:path')
module.exports = { print_analysis }
const utils = require("./utils")
const OUTPUT = 'hashing.csv'

function print_analysis(infos, dir = "analysis_result") {
    // prepare data
    let data = infos.transaction
    utils.print_csv(dir, OUTPUT, data, ["benchmark_name", "hashing_ticks", "data_size"]);

    let mlr = utils.make_lr(data, (x) => x.data_size, (y) => y.hashing_ticks)
    console.log(`Linear Regression: ${utils.print_lr(mlr, "data_size")} `)

    return 0 //utils.print_summary_errors(infos.fetch_data, datum => { return datum.ticks - UPPER_BOUND })
}
