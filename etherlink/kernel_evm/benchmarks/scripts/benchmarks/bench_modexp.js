const utils = require('./utils');
const {ethers} = require('ethers');
let faucet = require('./players/faucet.json');
let player1 = require('./players/player1.json');

let txs = [];

txs.push(utils.transfer(faucet, player1, 100000000))

let modexp_address = "0000000000000000000000000000000000000005"

let abi = ethers.AbiCoder.defaultAbiCoder();

function build_modexp_call(bsize, esize, msize, b, e, m) {
  return utils.send(
    player1,
    modexp_address,
    0,
    abi.encode(
      ['uint', 'uint', 'uint', 'bytes', 'bytes', 'bytes'],
      [bsize, esize, msize, b, e, m]))
}

for(var bs = 1; bs < 5; bs ++) {
  for(var es = 1; es < 5; es ++) {
    for(var ms = 1; ms < 5; ms ++) {
      var b = "0x" + "88".repeat(bs);
      var e = "0x" + "89".repeat(es);
      var m = "0x" + "84".repeat(ms);

      txs.push(build_modexp_call(bs, es, ms, b, e, m));
    }
  }
}

utils.print_bench([txs]);


