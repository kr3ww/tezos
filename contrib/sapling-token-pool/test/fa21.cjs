// SPDX-License-Identifier: MIT
// Actual SDK proofs and native CLST export/import, only in a fresh mockup.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { promisify } = require('node:util');
const { execFile } = require('node:child_process');
const { generate } = require('../client.cjs');
const execute = promisify(execFile);
const example = path.resolve(__dirname, '..');
const fixtures = path.resolve(example, '../../src/proto_alpha/lib_protocol/test/integration/michelson/contracts');
const client = process.env.OCTEZ_CLIENT || 'octez-client';
const params = process.env.SAPLING_PARAMS_DIR;
const owner = 'tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx';

async function main() {
  const mode = process.argv.slice(2);
  if (mode.length > 1 || (mode.length === 1 && mode[0] !== '--tz5')) {
    throw new Error('supported local test option: --tz5');
  }
  const tz5Beneficiary = mode[0] === '--tz5';
  if (!params) throw new Error('set SAPLING_PARAMS_DIR to the directory containing the two verified Sapling parameter files');
  const local = path.join(example, '.local');
  await fs.mkdir(local, { recursive: true });
  const temporary = await fs.mkdtemp(path.join(local, 'fa21-'));
  const base = path.join(temporary, 'state');
  const xdg = path.join(temporary, 'xdg');
  await fs.mkdir(path.join(xdg, 'zcash-params'), { recursive: true });
  for (const name of ['sapling-spend.params', 'sapling-output.params']) {
    await fs.copyFile(path.join(params, name), path.join(xdg, 'zcash-params', name));
  }
  const environment = { ...process.env, XDG_DATA_HOME: xdg, XDG_DATA_DIRS: xdg };
  const octezAt = async (clientBase, ...args) => (await execute(client,
    ['--base-dir', clientBase, '--mode', 'mockup', ...args],
    { env: environment, maxBuffer: 128 * 1024 * 1024 })).stdout;
  const octez = (...args) => octezAt(base, ...args);
  const rpc = async (route) => JSON.parse(await octez('rpc', 'get', route));
  const storage = (address) => rpc(`/chains/main/blocks/head/context/contracts/${address}/storage`);
  const ledger = async (address) => BigInt(await rpc(`/chains/main/blocks/head/context/contracts/${address}/stez_balance`));
  const tickets = async (address) => BigInt(await rpc(`/chains/main/blocks/head/context/contracts/${address}/stez_ticket_balance`));
  const supply = async () => BigInt(await rpc('/chains/main/blocks/head/context/stez/total_supply'));
  const transfer = (destination, argument, entrypoint, tez = '0') => octez('transfer', tez,
    'from', 'bootstrap1', 'to', destination, '--arg', argument, '--burn-cap', '100',
    ...(entrypoint ? ['--entrypoint', entrypoint] : []));
  const originate = async (alias, file, initial) => {
    await octez('originate', 'contract', alias, 'transferring', '0', 'from', 'bootstrap1',
      'running', path.join(fixtures, file), '--init', initial, '--burn-cap', '100');
    return (await octez('show', 'known', 'contract', alias)).trim();
  };
  try {
    const constants = path.join(temporary, 'enabled.json');
    await fs.writeFile(constants, JSON.stringify({ native_contracts_enable: true,
      ...(tz5Beneficiary ? { tz5_account_enable: true } : {}) }));
    await octez('--protocol', 'ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK',
      'create', 'mockup', '--protocol-constants', constants);
    const issuer = await rpc('/chains/main/blocks/head/context/stez/contract_hash');
    if (tz5Beneficiary) {
      assert.equal((await rpc('/chains/main/blocks/head/context/constants')).tz5_account_enable, true);
      await octez('gen', 'keys', 'fa21_tz5_beneficiary', '--sig', 'mldsa44');
    }
    const beneficiaryAlias = tz5Beneficiary ? 'fa21_tz5_beneficiary' : 'bootstrap2';
    const beneficiary = (await octez('show', 'address', beneficiaryAlias)).match(/^Hash: (tz\S+)/m)?.[1];
    assert.ok(beneficiary, 'mockup beneficiary key did not expose its implicit address');
    if (tz5Beneficiary) assert.match(beneficiary, /^tz5/);
    await transfer(issuer, 'Unit', 'deposit', '0.000030');
    assert.equal(await ledger(owner), 30n);
    assert.equal(await supply(), 30n);
    const pool = await originate('pool', 'sapling_contract_tickets.tz', `Pair {} None (Pair "${issuer}" (Pair 0 None))`);
    if (tz5Beneficiary) {
      const disabledBase = path.join(temporary, 'disabled-state');
      const disabledConstants = path.join(temporary, 'disabled.json');
      await fs.writeFile(disabledConstants, JSON.stringify({ native_contracts_enable: true, tz5_account_enable: false }));
      await octezAt(disabledBase, '--protocol', 'ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK',
        'create', 'mockup', '--protocol-constants', disabledConstants);
      const disabledValues = JSON.parse(await octezAt(disabledBase, 'rpc', 'get', '/chains/main/blocks/head/context/constants'));
      assert.equal(disabledValues.tz5_account_enable, false);
      await assert.rejects(octezAt(disabledBase, 'originate', 'contract', 'disabled_egress',
        'transferring', '0', 'from', 'bootstrap1', 'running', path.join(fixtures, 'sapling_fa21_egress.tz'),
        '--init', `Pair "${pool}" (Pair "${issuer}" (Pair 0 None)) "${beneficiary}"`, '--burn-cap', '100'),
      (error) => /Tz5_account_disabled/.test(error.stdout + error.stderr));
      console.log('PASS disabled tz5 context rejects the actual immutable egress beneficiary during origination before proving');
    }
    const mnemonicFile = path.join(temporary, 'public-test-mnemonic.txt');
    await fs.writeFile(mnemonicFile, 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about\n', { mode: 0o600 });
    const options = { variant: 'ticket', pool, amount: '15', paramsDir: params,
      mnemonicFile, octezClient: client, baseDir: base, mode: 'mockup' };
    const shield = await generate({ ...options, action: 'shield' });
    const ingress = await originate('ingress', 'sapling_fa21_ingress.tz',
      `Pair "${pool}" (Pair "${issuer}" (Pair 0 None)) 0x${shield.transaction} False`);
    const egress = await originate('egress', 'sapling_fa21_egress.tz',
      `Pair "${pool}" (Pair "${issuer}" (Pair 0 None)) "${beneficiary}"`);
    const originalIngress = await storage(ingress);
    const originalEgress = await storage(egress);
    assert.deepEqual(originalEgress, { prim: 'Pair', args: [
      { string: pool }, { prim: 'Pair', args: [{ string: issuer }, { int: '0' }, { prim: 'None' }] },
      { string: beneficiary },
    ] });
    const exportToIngress = (quantity) => transfer(issuer,
      `{ Pair None { Pair "${ingress}" { Pair "${owner}" 0 ${quantity} } } }`, 'export_ticket');
    const snapshot = async () => ({
      pool: await storage(pool), ingress: await storage(ingress), egress: await storage(egress),
      diff: await rpc(`/chains/main/blocks/head/context/contracts/${pool}/single_sapling_get_diff`),
      ledger: await Promise.all([owner, beneficiary].map(ledger)),
      tickets: await Promise.all([owner, beneficiary, pool, ingress, egress].map(tickets)),
      supply: await supply(),
    });
    const before = await snapshot();
    await assert.rejects(exportToIngress('1'), (error) => /FAILWITH/.test(error.stdout + error.stderr));
    assert.deepEqual(await snapshot(), before);
    console.log('PASS real underpaid export is rejected during simulation; one-shot storage, Sapling state and CLST accounting unchanged');
    await exportToIngress('15');
    const usedIngress = await storage(ingress);
    assert.equal(usedIngress.args[3].prim, 'True');
    assert.deepEqual(usedIngress.args.slice(0, 3), originalIngress.args.slice(0, 3));
    assert.equal(await ledger(owner), 15n);
    assert.equal(await tickets(pool), 15n);
    assert.equal(await supply(), 30n);
    console.log('PASS identical stored SDK proof succeeds with 15 real CLST tickets; immutable ingress consumed exactly once');
    const afterShield = await snapshot();
    await assert.rejects(exportToIngress('15'), (error) => /FA21_INGRESS_USED/.test(error.stdout + error.stderr));
    assert.deepEqual(await snapshot(), afterShield);
    const unshield = await generate({ ...options, action: 'unshield', recipient: egress });
    await transfer(pool, `Pair None { 0x${unshield.transaction} }`);
    assert.equal(await ledger(owner), 15n);
    assert.equal(await ledger(beneficiary), 15n);
    assert.equal(await supply(), 30n);
    for (const address of [owner, beneficiary, pool, ingress, egress]) assert.equal(await tickets(address), 0n);
    assert.deepEqual(await storage(egress), originalEgress);
    const empty = await storage(pool);
    assert.equal(empty.args[1].prim, 'None');
    assert.equal(empty.args[2].string, issuer);
    assert.equal(empty.args[3].int, '0');
    assert.equal(empty.args[4].prim, 'None');
    console.log('PASS SDK proof -> native CLST export -> shield -> address-bound immutable egress -> native import; exact 15-unit payout, empty ticket reserve, unchanged total supply');
    if (tz5Beneficiary) console.log('PASS combined FA2.1 + tz5 beneficiary route; this does not test an ML-DSA44 manager source or recipient spending');
    console.log('This runner rejects failed calls during simulation. The OCaml adapter regression separately finalizes applied failures and checks persisted rollback.');
  } finally {
    if (process.env.KEEP_MOCKUP === '1') console.log('Kept local test artifacts:', temporary);
    else {
      assert.equal(path.dirname(temporary), local);
      await fs.rm(temporary, { recursive: true, force: true });
    }
  }
}
main().catch((error) => { console.error(error.stack || error.message); process.exitCode = 1; });
