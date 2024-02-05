//   Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>
//   Copyright (c) 2024 Trilitech <contact@trili.tech>
//
// Permission is hereby granted, free of charge, to any person obtaining a
// copy of this software and associated documentation files (the "Software"),
// to deal in the Software without restriction, including without limitation
// the rights to use, copy, modify, merge, publish, distribute, sublicense,
// and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included
// in all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
// THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
// FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
// DEALINGS IN THE SOFTWARE.

const { Common } = require('@ethereumjs/common');
const { TransactionFactory } = require('@ethereumjs/tx');
const { bytesToHex, stripHexPrefix } = require('@ethereumjs/util');

let gas_for_fees = Math.ceil(150 * 2_000_000_000_000 / 21000);
let gas_limit = 21000 + gas_for_fees;

for (let i = 0; i < 100; i++) {

    let input = {
        to: "0xB53dc01974176E5dFf2298C5a94343c2585E3c54",
        value: "0xde0b6b3a7640000",
        gasLimit: `0x${gas_limit.toString(16)}`,
        gasPrice: "0x5208",
        nonce: i,
        data: "",
        chainId: "0x539"
    };
    const tx = TransactionFactory.fromTxData(input, { common : Common.custom({ chainId: "0x539" }) });
    const privateKey = Buffer.from("9722f6cc9ff938e63f8ccb74c3daa6b45837e5c5e3835ac08c44c50ab5f39dc0", 'hex');

    const signed = tx.sign(privateKey);
    const hash = signed.hash();

    console.log(`${stripHexPrefix(bytesToHex(tx.sign(privateKey).serialize()))} ${bytesToHex(hash)}`);
}
