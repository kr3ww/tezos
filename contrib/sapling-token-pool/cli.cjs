#!/usr/bin/env node
// SPDX-License-Identifier: MIT
const { parseArgs } = require('node:util');
const { generate } = require('./client.cjs');

async function main() {
  const { values, positionals } = parseArgs({ allowPositionals: true, options: {
    help: { type: 'boolean' }, variant: { type: 'string' }, pool: { type: 'string' },
    amount: { type: 'string' }, recipient: { type: 'string' }, memo: { type: 'string' },
    rpc: { type: 'string' }, block: { type: 'string' },
    'octez-client': { type: 'string' }, 'base-dir': { type: 'string' }, mode: { type: 'string' },
    'diff-file': { type: 'string' }, 'chain-id': { type: 'string' },
    'params-dir': { type: 'string' }, 'mnemonic-file': { type: 'string' },
  } });
  if (values.help) {
    console.log('Usage: node cli.cjs shield|transfer|unshield --variant fa1.2|fa2|ticket --pool KT1... --amount BASE_UNITS --params-dir DIR --mnemonic-file FILE [--recipient ADDRESS] (--rpc URL | --octez-client BINARY [--base-dir DIR --mode mockup] | --diff-file FILE --chain-id Net...)');
    console.log('Generates JSON only. No command signs or injects a manager operation. See README.md.');
    return;
  }
  if (positionals.length !== 1) throw new Error('provide exactly one action; use --help');
  const result = await generate({
    ...values, action: positionals[0], octezClient: values['octez-client'],
    baseDir: values['base-dir'], diffFile: values['diff-file'], chainId: values['chain-id'],
    paramsDir: values['params-dir'], mnemonicFile: values['mnemonic-file'],
  });
  process.stdout.write(JSON.stringify(result, null, 2) + '\n');
}

main().catch((error) => { console.error(error.message); process.exitCode = 1; });
