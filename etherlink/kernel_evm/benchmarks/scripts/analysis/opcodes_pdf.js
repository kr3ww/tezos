// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

const fs = require('fs')
const tmp = require("tmp");
const { ChartJSNodeCanvas } = require('chartjs-node-canvas');
const PDFDocument = require('pdfkit');
const utils = require('./utils.js');

function apply_model(model, gas, delta) {
    let coef = !!model.weights[0][0] ?  model.weights[0][0] : 0;
    let intercept = !!model.weights[1][0] ?  model.weights[1][0] : 0;
    let applied = coef * gas + intercept + delta;
    // console.log(`applied: ${coef} * ${gas} + ${intercept} + ${delta} = ${applied}`);
    return applied
}

function model_with_delta(model, delta) {
    if (!!model) {
        let coef = !!model.weights[0][0] ? model.weights[0][0].toFixed() : 0;
        let intercept = !!model.weights[1][0] ? model.weights[1][0].toFixed() : 0;
        return `${coef} * gas + ${intercept} + ${delta.toFixed()}`;
    } else {
        return "no linear regression available"
    }
}

function upperbound_with_delta(analysis) {
    return analysis.max_ticks.ticks + analysis.ticks_standard_deviation * 2;
}

function draw_graph(doc, analysis, data, model) {
    const width = 1000; //px
    const height = 1000; //px
    const backgroundColour = 'white'; // Uses https://www.w3schools.com/tags/canvas_fillstyle.asp
    const chartJSNodeCanvas = new ChartJSNodeCanvas({
        width, height, backgroundColour
    });

    let converted = data.map(function (res) {
        return ({ x: res.gas, y: res.ticks })}
    );

    var min_gas = data[0].gas;
    var max_gas = data[0].gas;

    // Iterate over the array to find the minimum x value
    for (var i = 1; i < data.length; i++) {
        if (data[i].gas < min_gas) {
            min_gas = data[i].gas;
        }
        if (data[i].gas > max_gas) {
            max_gas = data[i].gas;
        }
    }

    // console.log(`Opcode: ${analysis.opcode}`);

    let apply = function (gas, delta) {
        let delta2 = !!delta ? delta : 0;
        if (!!model) {
            let res = apply_model(model, gas, delta2);
            // console.log(`gas: ${gas}, delta: ${delta2}, res: ${res}`);
            return res
        }
        else return 0;
    };

    let upperbound = upperbound_with_delta(analysis);

    let datasets = [
        {
            type: 'scatter',
            label: `${analysis.opcode}: ticks consumed per gas`,
            data: converted,
            backgroundColor: 'rgba(255, 99, 132, 1)', // Color of the points
            borderWidth: 1,
            xAxisID: 'x',
            yAxisID: 'y',
        },  {
            type: 'line',
            label: 'Upperbound on ticks consumption',
            data: [{ x: min_gas - 1, y: analysis.max_ticks.ticks }, { x: max_gas + 1, y: analysis.max_ticks.ticks }],
            backgroundColor: 'rgb(255, 0, 0)',
            borderColor: 'rgb(255, 0, 0)',
            xAxisID: 'x', // Specify to which axes to link
            yAxisID: 'y',
            spanGaps: true,
            borderWidth: 2,
        }, {
            type: 'line',
            label: 'Upperbound on ticks consumption with safety margin',
            data: [{ x: min_gas - 1, y: upperbound }, { x: max_gas + 1, y: upperbound }],
            backgroundColor: 'rgb(128, 128, 0)',
            borderColor: 'rgb(128, 128, 0)',
            xAxisID: 'x', // Specify to which axes to link
            yAxisID: 'y',
            spanGaps: true,
            borderWidth: 2,
        }
    ];

    if (!analysis.is_constant_in_gas && !!analysis.lr) {
        let linear_regression_datasets = [
            {
                type: 'line',
                label: 'Predicted model',
                data: [{ x: min_gas - 1, y: apply(min_gas - 1) }, { x: max_gas + 1, y: apply(max_gas + 1) }],
                backgroundColor: 'rgb(0, 0, 255)',
                borderColor: 'rgb(0, 0, 255)',
                xAxisID: 'x', // Specify to which axes to link
                yAxisID: 'y',
                spanGaps: true,
                borderWidth: 2,
            }, {
                type: 'line',
                label: 'Predicted model with delta',
                data: [{ x: min_gas - 1, y: apply(min_gas - 1, analysis.delta) }, { x: max_gas + 1, y: apply(max_gas + 1, analysis.delta) }],
                backgroundColor: 'rgb(0, 128, 128)',
                borderColor: 'rgb(0, 128, 128)',
                xAxisID: 'x', // Specify to which axes to link
                yAxisID: 'y',
                spanGaps: true,
                borderWidth: 2,
            }, {
                type: 'line',
                label: 'Predicted model with delta and security margin',
                data: [{ x: min_gas - 1, y: apply(min_gas - 1, analysis.delta * 1.5) }, { x: max_gas + 1, y: apply(max_gas + 1, analysis.delta * 1.5) }],
                backgroundColor: 'rgb(0, 255, 0)',
                borderColor: 'rgb(0, 255, 0)',
                xAxisID: 'x', // Specify to which axes to link
                yAxisID: 'y',
                spanGaps: true,
                borderWidth: 2,
            }
        ];

        datasets = datasets.concat(linear_regression_datasets)
    }

    const configuration = {
        data: {
            datasets,
        },
        options: {
            scales: {
                x: {
                    id: 'x2',
                    type: 'linear',
                    position: 'bottom'
                },
                y: {
                    id: 'y2',
                    type: 'linear',
                    position: 'left',
                    beginAtZero: true,
                }
            },
            spanGaps: true
        }
    };
    const buffer = chartJSNodeCanvas.renderToBufferSync(configuration);
    const tmp_img = tmp.fileSync({ postfix: ".png" });
    fs.writeFileSync(tmp_img.name, buffer);
    doc.image(tmp_img.name, 0, 250, { width: 500 });
    fs.unlinkSync(tmp_img.name);
}

function output_raw_data(doc, analysis) {
    doc.fontSize(11);
    let is_constant_in_gas = analysis.is_constant_in_gas ? 'true' : 'false';
    let lr = utils.print_lr(analysis.lr, "gas");
    let lr_delta = model_with_delta(analysis.lr, analysis.delta * 1.5);
    let upperbound = upperbound_with_delta(analysis);

    let linear_regression = !analysis.is_constant_in_gas ? [
        `Linear regression on gas: ${lr}`,
        `Delta on linear regression: ${analysis.delta}`,
        `Linear regression with delta: ${lr_delta}`,
    ] : [
        `No linear regression when gas is constant`
    ];

    doc.list(
        [
            `Constant gas consumption: ${is_constant_in_gas}`,
            `Average ticks: ${analysis.average_ticks}`,
            `Max ticks: ${analysis.max_ticks.ticks}`,
            `Ticks standard deviation: ${analysis.ticks_standard_deviation}`,
            `Upperbound on ticks consumption + 2 standard deviations: ${upperbound}`
        ].concat(linear_regression));
}

function create_page(doc, analysis, data) {
    doc.addPage();

    doc.fontSize(25).text(`Results for opcode ${opcode}`, 100, 80);

    output_raw_data(doc, analysis);

    draw_graph(doc, analysis, data, analysis.lr);
}

function sorted_keys(full_analysis) {
    var keys = Object.keys(full_analysis);
    keys.sort((a, b) => {
        // Convert hexadecimal strings to numeric representation for comparison
        var opcodeA = parseInt(a, 16);
        var opcodeB = parseInt(b, 16);

        // Compare the opcodes
        if (opcodeA < opcodeB) {
            return -1;
        }
        if (opcodeA > opcodeB) {
            return 1;
        }
        return 0;
    });

    return keys;
}


function create_pdf(full_analysis, filename) {
    const doc = new PDFDocument();

    let keys = sorted_keys(full_analysis);

    for (opcode of keys) {
        create_page(doc, full_analysis[opcode].analysis, full_analysis[opcode].data);
    };

    doc.pipe(fs.createWriteStream(filename)); // write to PDF
    doc.end();
}

exports.create_pdf = create_pdf;
