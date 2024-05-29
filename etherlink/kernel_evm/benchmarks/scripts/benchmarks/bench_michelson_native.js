const utils = require('./utils');
let faucet = require('./players/faucet.json');
let player1 = require('./players/player1.json');

let txs = [];

txs.push(utils.transfer(faucet, player1, 100000000))

let deployer_precompile_address = "0000000000000000000000000000000000000003"

function build_precompile_call(address, input) {
    return utils.send(player1, address, 0, input)
}

function createBuffer(x, y) {
    const xBytes = toUtf8Bytes(x);
    const yBytes = toUtf8Bytes(y);
    const xLength = xBytes.length;
    const yLength = yBytes.length;

    // Create a buffer to hold the lengths and the UTF-8 bytes
    const buffer = new ArrayBuffer(4 + xLength + 4 + yLength);
    const view = new DataView(buffer);

    let offset = 0;

    // Write the length of x in 4 bytes
    view.setUint32(offset, xLength, true); // true for little-endian
    offset += 4;

    // Write the UTF-8 bytes of x
    new Uint8Array(buffer, offset, xLength).set(xBytes);
    offset += xLength;

    // Write the length of y in 4 bytes
    view.setUint32(offset, yLength, true);
    offset += 4;

    // Write the UTF-8 bytes of y
    new Uint8Array(buffer, offset, yLength).set(yBytes);

    return buffer;
}

let abs_add_code = `parameter int;
            storage nat;
            code {
                UNPAIR;
                ABS;
                ADD;
                NIL operation ;
                PAIR
            }`;

let initial_storage = "7";

let input_deployer = createBuffer(abs_add_code, initial_storage);

txs.push(build_precompile_call(ecadd_precompile_address, input_deployer));

let mode = utils.bench_args(process.argv);

utils.print_bench([txs], mode)
