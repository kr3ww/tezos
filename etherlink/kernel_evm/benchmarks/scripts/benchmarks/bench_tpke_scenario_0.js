const utils = require('./utils');
const fs = require('fs');
const path = require('path');

let faucet = require('./players/faucet.json');
let player1 = require('./players/player1.json');
let player2 = require('./players/player2.json');

let txs = [];

let bundlePath = path.join(__dirname, '../../../threshold_encryption/tests/mock_data/bundle_0');
let bundle = fs.readFileSync(bundlePath);

txs.push(utils.transfer(faucet, player1, 100000000000))
txs.push(utils.transfer(faucet, player2, 100000000000))
txs.push(bundle)

utils.print_bench([txs])
