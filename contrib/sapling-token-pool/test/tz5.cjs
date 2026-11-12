// SPDX-License-Identifier: MIT
// Proof-backed tz5 recipient checks only in a fresh local Alpha mockup.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { promisify } = require('node:util');
const { execFile } = require('node:child_process');
const { Parser } = require('@taquito/michel-codec');
const { generate, packRecipient } = require('../client.cjs');
const execute = promisify(execFile);
const example = path.resolve(__dirname, '..');
const fixtures = path.resolve(example, '../../src/proto_alpha/lib_protocol/test/integration/michelson/contracts');
const client = process.env.OCTEZ_CLIENT || 'octez-client';
const params = process.env.SAPLING_PARAMS_DIR;
const owner = 'tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx';
const parser = new Parser();

async function main() {
  if (!params) throw new Error('set SAPLING_PARAMS_DIR to the two Sapling parameter files directory');
  const local = path.join(example, '.local');
  await fs.mkdir(local, { recursive: true });
  const temporary = await fs.mkdtemp(path.join(local, 'tz5-'));
  const base = path.join(temporary, 'state');
  const xdg = path.join(temporary, 'xdg');
  await fs.mkdir(path.join(xdg, 'zcash-params'), { recursive: true });
  for (const name of ['sapling-spend.params', 'sapling-output.params']) {
    await fs.copyFile(path.join(params, name), path.join(xdg, 'zcash-params', name));
  }
  const environment = { ...process.env, XDG_DATA_HOME: xdg, XDG_DATA_DIRS: xdg };
  const octez = async (...args) => (await execute(client,
    ['--base-dir', base, '--mode', 'mockup', ...args],
    { env: environment, maxBuffer: 128 * 1024 * 1024 })).stdout;
  const transfer = (to, arg, entrypoint) => octez('transfer', '0', 'from', 'bootstrap1', 'to', to,
    '--arg', arg, '--burn-cap', '100', ...(entrypoint ? ['--entrypoint', entrypoint] : []));
  const originate = async (alias, file, storage) => {
    await octez('originate', 'contract', alias, 'transferring', '0', 'from', 'bootstrap1',
      'running', path.join(fixtures, file), '--init', storage, '--burn-cap', '100');
    return (await octez('show', 'known', 'contract', alias)).trim();
  };
  const balance = async (variant, token, address) => {
    const result = parser.parseMichelineExpression((await octez('run', 'tzip4', 'view',
      variant === 'fa1.2' ? 'getBalance' : 'balance_of', 'on', 'contract', token, 'with', 'input',
      variant === 'fa1.2' ? `"${address}"` : `{Pair "${address}" 0}`)).trim());
    return BigInt(variant === 'fa1.2' ? result.int : result[0].args[1].int);
  };
  try {
    const constants = path.join(temporary, 'enabled.json');
    await fs.writeFile(constants, JSON.stringify({ tz5_account_enable: true }));
    await octez('--protocol', 'ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK',
      'create', 'mockup', '--protocol-constants', constants);
    await octez('gen', 'keys', 'tz5_receiver', '--sig', 'mldsa44');
    const recipient = (await octez('show', 'address', 'tz5_receiver')).match(/^Hash: (tz5\S+)/m)?.[1];
    assert.ok(recipient);
    const native = (await octez('hash', 'data', JSON.stringify(recipient), 'of', 'type', 'address'))
      .match(/Raw packed data: 0x([0-9a-f]+)/)?.[1];
    assert.equal(packRecipient('ticket', recipient).toString('hex'), native);
    // This is a recipient test: the outer manager remains public bootstrap1.
    const mnemonicFile = path.join(temporary, 'public-test-mnemonic.txt');
    await fs.writeFile(mnemonicFile, 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about\n', { mode: 0o600 });
    for (const variant of ['fa1.2', 'fa2', 'ticket']) {
      const name = variant.replace(/[^a-z0-9]/g, '');
      let token;
      let pool;
      if (variant === 'fa1.2') {
        token = await originate('token_' + name, 'fa_1_2.tz', `Pair {} {} "${owner}" 0`);
        pool = await originate('pool_' + name, 'sapling_contract_fa_1_2.tz', `Pair {} "${token}"`);
        await transfer(token, `Pair 1 "${owner}"`, 'mintOrBurn');
        await transfer(token, `Pair "${pool}" 1`, 'approve');
      } else if (variant === 'fa2') {
        token = await originate('token_' + name, 'fa2_fungible_archetype.tz', `Pair "${owner}" "${owner}" None False { Elt 0 (Pair 0 {}) } { Elt "${owner}" 100 } {} { Elt "" 0x }`);
        pool = await originate('pool_' + name, 'sapling_contract_fa_2.tz', `Pair {} "${token}" 0`);
        await transfer(token, `{Left (Pair "${owner}" "${pool}" 0)}`, 'update_operators');
      } else {
        token = await originate('token_' + name, 'sapling_ticket_minter.tz', 'Unit');
        pool = await originate('pool_' + name, 'sapling_contract_tickets.tz', `Pair {} None (Pair "${token}" (Pair 0 None))`);
      }
      const proof = (action) => generate({ variant, action, pool, amount: '1',
        ...(action === 'unshield' ? { recipient } : {}), paramsDir: params,
        mnemonicFile, octezClient: client, baseDir: base, mode: 'mockup' });
      const shield = await proof('shield');
      const list = (transaction) => `{ 0x${transaction} }`;
      await transfer(variant === 'ticket' ? token : pool, variant === 'ticket'
        ? `Pair "${pool}" ${list(shield.transaction)} 1` : list(shield.transaction));
      const unshield = await proof('unshield');
      assert.equal(unshield.boundData, native);
      assert.equal(unshield.publicBalance, '1');
      await transfer(pool, variant === 'ticket' ? `Pair None ${list(unshield.transaction)}` : list(unshield.transaction));
      if (variant === 'ticket') {
        const held = await octez('get', 'ticket', 'balance', 'for', recipient, 'with', 'ticketer', token,
          'and', 'type', '(pair nat (option bytes))', 'and', 'content', '(Pair 0 None)');
        assert.equal(held.trim(), '1');
        const storage = JSON.parse(await octez('rpc', 'get', `/chains/main/blocks/head/context/contracts/${pool}/storage`));
        assert.equal(storage.args[1].prim, 'None');
      } else {
        assert.equal(await balance(variant, token, recipient), 1n);
        assert.equal(await balance(variant, token, pool), 0n);
      }
      console.log(`PASS ${variant}: real shield/unshield proofs, exact tz5 boundData and payout quantity, empty public pool reserve`);
    }
    console.log('PASS tz5 recipient matrix with feature enabled; this does not test an ML-DSA44 manager source or make Sapling post-quantum.');
  } finally {
    if (process.env.KEEP_MOCKUP === '1') console.log('Kept local test artifacts:', temporary);
    else {
      assert.equal(path.dirname(temporary), local);
      await fs.rm(temporary, { recursive: true, force: true });
    }
  }
}
main().catch((error) => { console.error(error.stack || error.message); process.exitCode = 1; });
