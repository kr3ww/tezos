// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

// usage: node benchmarks/bench_erc1155.js

const utils = require('./utils');
const { contracts_directory, compile_contract_file, find_contract } = require("../lib/contract");
const path = require("path");
let faucet = require('./players/faucet.json');
let player1 = require('./players/player1.json');

// Using `calculator`
let contracts = compile_contract_file(contracts_directory, 'michelson.sol');
let contract = find_contract(contracts, "counter_michelson");
let create_data = contract.bytecode;

// Safe margin to ensure the scenario still works with changes in the gas
// accounting of the kernel
let gasLimit = 3_000_000;

let txs = [];
txs.push(utils.transfer(faucet, player1, 100000000000));
let create = utils.create(player1, 0, create_data, { gasLimit });
txs.push(create.tx);


// Call the contract with a miscelania of operations
{
    let contract_data =
        contract.interface.encodeFunctionData(
            "call_contract",
            [
                "increment",
                "30",
            ]);

    txs.push(utils.send(player1, create.addr, 0, contract_data, { gasLimit }));
}
{
    let contract_data =
        contract.interface.encodeFunctionData(
            "call_contract",
            [
                "increment",
                "10",
            ]);

    txs.push(utils.send(player1, create.addr, 0, contract_data, { gasLimit }));
}
{
    let contract_data =
        contract.interface.encodeFunctionData(
            "call_contract",
            [
                "decrement",
                "5",
            ]);

    txs.push(utils.send(player1, create.addr, 0, contract_data, { gasLimit }));
}
{
    let contract_data =
        contract.interface.encodeFunctionData(
            "call_contract",
            [
                "decrement",
                "3",
            ]);

    txs.push(utils.send(player1, create.addr, 0, contract_data, { gasLimit }));
}

let mode = utils.bench_args(process.argv);

utils.print_bench([txs], mode);