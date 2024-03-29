// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

const path = require('node:path')
module.exports = { print_analysis }
const utils = require("./utils")
const OUTPUT = 'stage_one.csv'
//const UPPER_BOUND = 1_000_000_000
const MODEL_BP = {
    intercept: 27_000_000,
    coef: 25_000_000
}
const MODEL_DELAYED = {
    intercept: 1_800_000,
    coef: 1_800_000
}

const tmp = require("tmp");
const { ChartJSNodeCanvas } = require('chartjs-node-canvas');

const fs = require('fs')
function draw(doc, labels, data, model, regression) {

    const width = 500; //px
    const height = 500; //px
    const backgroundColour = 'white'; // Uses https://www.w3schools.com/tags/canvas_fillstyle.asp
    const chartJSNodeCanvas = new ChartJSNodeCanvas({ type: 'png', width, height, backgroundColour });
    let max = data.reduce((acc,d) => Math.max(acc, d.x), 0);
    console.log("max " , max)
    let dataset_model = [
        {x: 0, y:model.intercept}, {x:max, y:model.intercept + max * model.coef}
    ]
    let dataset_regression = [
        {x: 0, y:regression.weights[1][0]}, {x:max, y:regression.weights[1][0] + max * regression.weights[0][0]}
    ]
    console.log(dataset_model)
    console.log(dataset_regression)
    const configuration = {
        data: {
            datasets: [{
                type: 'scatter',
                label: `ticks`,
                data: data,
                backgroundColor: 'rgba(255, 99, 132, 1)', // Color of the points
                borderWidth: 1,
                xAxisID: 'x',
                yAxisID: 'y',
            }, {
                type: 'line',
                label: 'model',
                data:dataset_model,
                backgroundColor: 'rgb(0, 0, 255)',
                borderColor: 'rgb(0, 0, 255)',
                xAxisID: 'x', // Specify to which axes to link
                yAxisID: 'y'
            }, {
                type: 'line',
                label: 'regression',
                data:dataset_regression,
                backgroundColor: 'rgb(0, 255, 0)',
                borderColor: 'rgb(0, 255, 0)',
                xAxisID: 'x', // Specify to which axes to link
                yAxisID: 'y'
            }],
        },
        options: {
            scales: {
                x: {
                    id: 'x2',
                    type: 'linear',
                    position: 'bottom',
                },
                y: {
                    id: 'y2',
                    type: 'linear',
                    position: 'left',
                    beginAtZero: true,
                }
            }
        }
    };

    const buffer = chartJSNodeCanvas.renderToBufferSync(configuration);
    const tmp_img = tmp.fileSync({ postfix: ".png" });
    fs.writeFileSync(tmp_img.name, buffer);
    doc.image(tmp_img.name, 0, 250, { width: 500 });
    console.log(tmp_img.name)
    //fs.unlinkSync(tmp_img.name);
}

function analyse_blueprints(data, doc) {

    let mlr = utils.make_lr(data, (x) => x.nb_chunks, (y) => y.ticks)
    let dataset = data.map((datum) => {return {x: datum.nb_chunks, y: datum.ticks}})
    console.log(dataset)
    doc.addPage();
    draw(doc,
        {title: "Tick model for blueprint reading", x:"nb of bp chunks"},
        dataset,
        MODEL_BP,
        mlr
    );
    console.log(`[Blueprint] Linear Regression: ${utils.print_lr(mlr, "nb_chunks")}`)

    let max_for_1 = data.filter((row) => row.nb_chunks === 1).reduce((acc, row) => Math.max(acc, row.ticks), 0)
    let min_for_1 = data.filter((row) => row.nb_chunks === 1).reduce((acc, row) => Math.min(acc, row.ticks), 1000000000)
    console.log(`maximum nb of ticks for 1 chunk: ${max_for_1}`)
    console.log(`minimum nb of ticks for 1 chunk: ${min_for_1}`)

    let errors = utils.print_summary_errors(data,
        datum => {
            return datum.ticks - utils.predict_linear_model(MODEL_BP, datum.nb_chunks)
        }
        , "[Blueprint]"
        , doc
    );
    return errors;
}

function analyse_delayed(data, doc) {
    let mlr = utils.make_lr(data, (x) => x.nb_msg, (y) => y.ticks)
    console.log(`[Delayed] Linear Regression: ${utils.print_lr(mlr, "nb_msg")}`)

    let errors = utils.print_summary_errors(data,
        datum => {
            return datum.ticks - utils.predict_linear_model(MODEL_DELAYED, datum.nb_msg)
        }
        , "[Delayed]"
        , doc
    );

    return errors;

}

function print_analysis(infos, dir = "analysis_result", doc) {
    // prepare data
    let data = infos.stage_one_data.filter((row) => !isNaN(row.nb_chunks) || !isNaN(row.nb_msg))
    doc.fontSize(25).text("Stage one").fontSize(8);
    utils.print_csv(dir, OUTPUT, data, ["benchmark_name", "nb_chunks", "nb_msg", "delayed_inputs", "ticks"])

    let errors_bp = analyse_blueprints(data.filter(datum => datum.nb_chunks > 0), doc)
    let errors_delayed = analyse_delayed(data.filter(datum => datum.nb_chunks === 0), doc)

    return errors_bp + errors_delayed
}
