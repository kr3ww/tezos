// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

const path = require('node:path')
module.exports = { print_analysis }
const utils = require("./utils")
const OUTPUT = 'stage_one.csv'
//const UPPER_BOUND = 1_000_000_000
const MODEL_BP = {
    intercept:27_000_000 ,
    coef: 25_000_000
}
const MODEL_DELAYED = {
    intercept: 1_800_000,
    coef: 1_380_000
}

function analyse_blueprints(data){

    let mlr = utils.make_lr(data, (x) => x.nb_chunks, (y) => y.ticks)
    console.log(`[Blueprint] Linear Regression: ${utils.print_lr(mlr, "nb_chunks")}`)

    let max_for_1 = data.filter((row) => row.nb_chunks === 1).reduce((acc,row) => Math.max(acc,row.ticks), 0)
    let min_for_1 = data.filter((row) => row.nb_chunks === 1).reduce((acc,row) => Math.min(acc,row.ticks), 1000000000)
    console.log(`maximum nb of ticks for 1 chunk: ${max_for_1}`)
    console.log(`minimum nb of ticks for 1 chunk: ${min_for_1}`)

    let errors = utils.print_summary_errors(data,
        datum => {
            return datum.ticks - utils.predict_linear_model(MODEL_BP, datum.nb_chunks)
        }
        , "[Blueprint]"
    );

    return errors;
}

function analyse_delayed(data){
    let mlr = utils.make_lr(data, (x) => x.nb_msg, (y) => y.ticks)
    console.log(`[Delayed] Linear Regression: ${utils.print_lr(mlr, "nb_msg")}`)

    let errors = utils.print_summary_errors(data,
        datum => {
            return datum.ticks - utils.predict_linear_model(MODEL_DELAYED, datum.nb_msg)
        }
        , "[Delayed]"
    );

    return errors;

}

function print_analysis(infos, dir = "analysis_result") {
    // prepare data
    let data = infos.stage_one_data.filter((row) => !isNaN(row.nb_chunks) || !isNaN(row.nb_msg))

    utils.print_csv(dir, OUTPUT, data, ["benchmark_name", "nb_chunks", "nb_msg", "delayed_inputs",  "ticks"])

    let errors_bp = analyse_blueprints(data.filter(datum => datum.nb_chunks > 0))
    let errors_delayed = analyse_delayed(data.filter(datum => datum.nb_chunks === 0))

    return errors_bp + errors_delayed
}
