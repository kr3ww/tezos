// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

const path = require('node:path')
module.exports = { print_analysis }
const utils = require("./utils")
const OUTPUT = 'stage_one.csv'
//const UPPER_BOUND = 1_000_000_000

function print_analysis(infos, dir = "analysis_result") {
    // prepare data
    let data = infos.stage_one_data.filter((row) => !isNaN(row.nb_chunks) || !isNaN(row.nb_msg))
    utils.print_csv(dir, OUTPUT, data, ["benchmark_name", "nb_chunks", "nb_msg", "ticks"])

    let mlr = utils.make_lr(data, (x) => x.nb_chunks, (y) => y.ticks)
    console.log(`Linear Regression: ${utils.print_lr(mlr, "nb_chunks")} `)

    let max_for_1 = data.filter((row) => row.nb_chunks === 1).reduce((acc,row) => Math.max(acc,row.ticks), 0)
    let min_for_1 = data.filter((row) => row.nb_chunks === 1).reduce((acc,row) => Math.min(acc,row.ticks), 1000000000)
    console.log(`maximum for 1 chunk: ${max_for_1}`)
    console.log(`minimum for 1 chunk: ${min_for_1}`)
    // compute errors
    //console.log(`current model: Y = ${UPPER_BOUND}`)
    return 0 //utils.print_summary_errors(infos.fetch_data, datum => { return datum.ticks - UPPER_BOUND })
}
