// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

const fs = require('fs')
const tmp = require("tmp");
const { ChartJSNodeCanvas } = require('chartjs-node-canvas');
const PDFDocument = require('pdfkit');
const utils = require('./utils.js');

function draw_graph(doc, opcode, data, model) {
    const width = 1000; //px
    const height = 1000; //px
    const backgroundColour = 'white'; // Uses https://www.w3schools.com/tags/canvas_fillstyle.asp
    const chartJSNodeCanvas = new ChartJSNodeCanvas({ width, height, backgroundColour });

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

    let f = function (gas) {

        if (!!model) {
            let res = model.predict([gas]);
            return res
        }
        else return 0;
    };

    const configuration = {
        data: {
            datasets: [{
                type: 'scatter',
                label: `${opcode}: ticks consumed per gas`,
                data: converted,
                backgroundColor: 'rgba(255, 99, 132, 1)', // Color of the points
                borderWidth: 1,
                xAxisID: 'x',
                yAxisID: 'y',
            },{
                type: 'line',
                label: 'Predicated model',
                data: [{ x: min_gas, y: f(min_gas)}, {x : max_gas, y:f(max_gas)}],
                backgroundColor: 'rgb(0, 0, 255)',
                borderColor: 'rgb(0, 0, 255)',
                xAxisID: 'x', // Specify to which axes to link
                yAxisID: 'y'
            }],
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
            }
        }
    };
    const buffer = chartJSNodeCanvas.renderToBufferSync(configuration);
    const tmp_img = tmp.fileSync({ postfix: ".png" });
    fs.writeFileSync(tmp_img.name, buffer);
    doc.image(tmp_img.name, 0, 250, { width: 500 });
    fs.unlinkSync(tmp_img.name);
}

function output_raw_data(doc, analysis) {
    doc.fontSize(12);
    let no_gas_expected = analysis.no_gas_expected ? 'true' : '';
    let lr = utils.print_lr(analysis.lr, "gas");

    doc.list([
        `Expect gas: ${no_gas_expected}`,
        `Linear regression on gas: ${lr}`,
        `Average ticks per gas: ${analysis.average}`,
        `Min ticks per gas: ${analysis.min}`,
        `Max ticks per gas: ${analysis.max}`,
        `Median ticks per gas: ${analysis.median}`,
        `Standard deviation: ${analysis.standard_deviation}`,
        `Average ticks: ${analysis.average_ticks}`,
        `Ticks standard deviation: ${analysis.ticks_standard_deviation}`
    ]);
}

function create_page(doc, analysis, data) {
    doc.addPage();

    doc.fontSize(25).text(`Results for opcode ${opcode}`, 100, 80);

    output_raw_data(doc, analysis);

    draw_graph(doc, analysis.opcode, data, analysis.lr);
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
