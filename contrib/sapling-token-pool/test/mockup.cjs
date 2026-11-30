// SPDX-License-Identifier: MIT
// All manager operations below target a new isolated Octez mockup. No RPC URL
// or user manager key is accepted by this test runner.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');
const { Parser } = require('@taquito/michel-codec');
const { generate, packRecipient } = require('../client.cjs');
const execute = promisify(execFile);
const example = path.resolve(__dirname, '..');
const repository = path.resolve(example, '../..');
const fixtures = path.join(repository, 'src/proto_alpha/lib_protocol/test/integration/michelson/contracts');
const client = process.env.OCTEZ_CLIENT || 'octez-client';
const params = process.env.SAPLING_PARAMS_DIR;
const owner = 'tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx';
const parser = new Parser();
const compact = (text) => text.replace(/\s+/g, ' ');
const key = (address) => '0x' + packRecipient('fa2', address).subarray(6).toString('hex');

async function main() {
  if (!params) throw new Error('set SAPLING_PARAMS_DIR to the directory containing the two Sapling parameter files');
  const variants = (process.env.SAPLING_TEST_VARIANTS || 'fa1.2,fa2,ticket').split(',');
  assert.ok(variants.length && variants.every((variant) => ['fa1.2', 'fa2', 'ticket'].includes(variant)), 'SAPLING_TEST_VARIANTS must list fa1.2,fa2,ticket');
  const local = path.join(example, '.local');
  await fs.mkdir(local, { recursive: true });
  const temporary = await fs.mkdtemp(path.join(local, 'mockup-'));
  assert.equal(path.dirname(temporary), local);
  const base = path.join(temporary, 'state');
  const xdg = path.join(temporary, 'xdg');
  const nativeParams = path.join(xdg, 'zcash-params');
  await fs.mkdir(nativeParams, { recursive: true });
  for (const file of ['sapling-spend.params', 'sapling-output.params']) {
    await fs.copyFile(path.join(params, file), path.join(nativeParams, file));
  }
  const environment = { ...process.env, XDG_DATA_HOME: xdg, XDG_DATA_DIRS: xdg };
  const mnemonicFile = path.join(temporary, 'public-test-mnemonic.txt');
  // Public test mnemonic. It is never a default for the generate-only CLI.
  await fs.writeFile(mnemonicFile, 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about\n', { mode: 0o600 });
  const octez = async (args, success = true, directory = base) => {
    try {
      const { stdout } = await execute(client, ['--base-dir', directory, '--mode', 'mockup', ...args], { maxBuffer: 128 * 1024 * 1024, env: environment });
      assert.ok(success, 'operation unexpectedly succeeded');
      return stdout;
    } catch (error) {
      if (success || !error.stderr) throw error;
      return error.stdout + error.stderr;
    }
  };
  const rpc = async (route) => JSON.parse(await octez(['rpc', 'get', route]));
  const known = async (alias) => (await octez(['show', 'known', 'contract', alias])).trim();
  const originate = async (alias, file, storage) => {
    await octez(['originate', 'contract', alias, 'transferring', '0', 'from', 'bootstrap1', 'running', path.resolve(fixtures, file), '--init', storage, '--burn-cap', '100']);
    return known(alias);
  };
  const transfer = (alias, argument, entrypoint, success = true, directory = base) => {
    const args = ['transfer', '0', 'from', 'bootstrap1', 'to', alias, '--arg', argument, '--burn-cap', '100'];
    if (entrypoint) args.push('--entrypoint', entrypoint);
    return octez(args, success, directory);
  };
  const storage = async (address) => rpc(`/chains/main/blocks/head/context/contracts/${address}/storage`);
  const balance = async (variant, token, address) => {
    const view = variant === 'fa1.2' ? 'getBalance' : 'balance_of';
    const input = variant === 'fa1.2' ? `"${address}"` : `{Pair "${address}" 0}`;
    const result = parser.parseMichelineExpression((await octez(['run', 'tzip4', 'view', view, 'on', 'contract', token, 'with', 'input', input])).trim());
    return BigInt(variant === 'fa1.2' ? result.int : result[0].args[1].int);
  };
  const proof = async (variant, pool, action, recipient, amount = '1') => generate({
    variant, pool, action, recipient, amount,
    paramsDir: params, mnemonicFile, octezClient: client, baseDir: base, mode: 'mockup',
  });
  const submit = async (variant, poolAlias, minterAlias, pool, proofs, paid = '0', success = true, directory = base) => {
    const list = `{ ${proofs.map((item) => '0x' + item.transaction).join(' ; ')} }`;
    if (variant !== 'ticket') return transfer(poolAlias, list, undefined, success, directory);
    if (paid !== '0') return transfer(minterAlias, `Pair "${pool}" ${list} ${paid}`, undefined, success, directory);
    return transfer(poolAlias, `Pair None ${list}`, undefined, success, directory);
  };
  try {
    await octez(['--protocol', 'ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK', 'create', 'mockup']);
    for (const variant of variants) {
      const suffix = variant.replace(/[^a-z0-9]/g, '');
      const tokenAlias = 'token_' + suffix;
      const poolAlias = 'pool_' + suffix;
      let token;
      let pool;
      let recipient;
      if (variant === 'fa1.2') {
        token = await originate(tokenAlias, 'fa_1_2.tz', `Pair {} {} "${owner}" 0`);
        pool = await originate(poolAlias, 'sapling_contract_fa_1_2.tz', `Pair {} "${token}"`);
        await transfer(tokenAlias, `Pair 4 "${owner}"`, 'mintOrBurn');
        await transfer(tokenAlias, `Pair "${pool}" 2`, 'approve');
        recipient = token;
      } else if (variant === 'fa2') {
        token = await originate(tokenAlias, 'fa2_fungible_archetype.tz', `Pair "${owner}" "${owner}" None False { Elt 0 (Pair 0 {}) } { Elt "${owner}" 100 } {} { Elt "" 0x }`);
        pool = await originate(poolAlias, 'sapling_contract_fa_2.tz', `Pair {} "${token}" 0`);
        await transfer(tokenAlias, `{Left (Pair "${owner}" "${pool}" 0)}`, 'update_operators');
        recipient = token;
      } else {
        token = await originate(tokenAlias, 'sapling_ticket_minter.tz', 'Unit');
        pool = await originate(poolAlias, 'sapling_contract_tickets.tz', `Pair {} None (Pair "${token}" (Pair 0 None))`);
        const receiverSource = await fs.readFile(path.join(fixtures, 'sapling_ticket_receiver.tz'), 'utf8');
        assert.equal(receiverSource.split('%receive ').length, 2);
        const complexReceiver = path.join(temporary, 'receiver_percent.tz');
        await fs.writeFile(complexReceiver, receiverSource.replace('%receive ', '%receive%part '));
        const receiver = await originate('receiver_ticket', complexReceiver, 'None');
        recipient = receiver + '%receive%part';
      }
      const initial = await proof(variant, pool, 'shield', undefined, '2');
      assert.equal(initial.publicBalance, '-2');
      console.log(`PASS ${variant}: generated shield proof from pinned published packages and local adapter`);
      const fork = path.join(temporary, 'fresh-root-' + suffix);
      await fs.cp(base, fork, { recursive: true });
      await submit(variant, poolAlias, tokenAlias, pool, [initial], '2');
      console.log(`PASS ${variant}: real shield applied to native mockup`);
      const withdrawal = await proof(variant, pool, 'unshield', recipient);
      assert.equal(withdrawal.publicBalance, '1');
      if (variant === 'ticket') {
        assert.equal(withdrawal.boundData, packRecipient('ticket', recipient).toString('hex'));
        assert.equal(Buffer.from(withdrawal.boundData, 'hex').subarray(28).toString('utf8'), 'receive%part');
      }
      assert.notEqual(withdrawal.root, initial.root);
      const forkDiff = JSON.parse(await octez(['rpc', 'get', `/chains/main/blocks/head/context/contracts/${pool}/single_sapling_get_diff`], true, fork));
      assert.equal(forkDiff.root, initial.root);
      assert.equal(forkDiff.commitments_and_ciphertexts.length, 0);
      // The second proof is accepted below against persisted state. In the
      // original empty fork, its intermediate root is not yet visible inside
      // one call, even after that call verifies the shielding transaction.
      const rejected = await submit(variant, poolAlias, tokenAlias, pool, [initial, withdrawal], '2', false, fork);
      assert.match(rejected, /FAILWITH/);
      await submit(variant, poolAlias, tokenAlias, pool, [withdrawal]);
      console.log(`PASS ${variant}: fresh-root rejection and persisted-root withdrawal positive control`);
      if (variant === 'ticket') {
        const receiver = recipient.split('%')[0];
        const held = await storage(receiver);
        assert.deepEqual(held, { prim: 'Some', args: [{ prim: 'Pair', args: [
          { string: token }, { prim: 'Pair', args: [{ int: '0' }, { prim: 'None' }] }, { int: '1' },
        ] }] });
        console.log('PASS ticket: real Sapling withdrawal preserves receive%part and delivers the exact issuer/contents/amount ticket');
      } else {
        assert.equal(await balance(variant, token, pool), 1n);
        assert.equal(await balance(variant, token, recipient), 1n);
      }
      if (variant === 'fa2') await transfer(tokenAlias, 'Unit', 'pause');
      const privateTransfer = await proof(variant, pool, 'transfer', initial.recipient);
      assert.equal(privateTransfer.publicBalance, '0');
      const privateReceipt = await submit(variant, poolAlias, tokenAlias, pool, [privateTransfer]);
      if (variant !== 'ticket') assert.doesNotMatch(privateReceipt, /Entrypoint: transfer/);
      if (variant === 'fa2') await transfer(tokenAlias, 'Unit', 'unpause');
      if (variant === 'ticket') {
        recipient = (await originate('receiver_ticket_mixed', 'sapling_ticket_receiver.tz', 'None')) + '%receive';
      }
      const outgoing = await proof(variant, pool, 'unshield', recipient);
      const incoming = await proof(variant, pool, 'shield');
      if (variant === 'fa1.2') {
        await transfer(tokenAlias, `Pair "${pool}" 0`, 'approve');
        const beforeDiff = await rpc(`/chains/main/blocks/head/context/contracts/${pool}/single_sapling_get_diff`);
        const beforeBalances = await Promise.all([owner, pool, recipient].map((address) => balance(variant, token, address)));
        const failed = await submit(variant, poolAlias, tokenAlias, pool, [outgoing, incoming], '1', false);
        assert.match(failed, /with "NotEnoughAllowance"/);
        assert.deepEqual(await rpc(`/chains/main/blocks/head/context/contracts/${pool}/single_sapling_get_diff`), beforeDiff);
        assert.deepEqual(await Promise.all([owner, pool, recipient].map((address) => balance(variant, token, address))), beforeBalances);
        await transfer(tokenAlias, `Pair "${pool}" 1`, 'approve');
        console.log('PASS fa1.2: external allowance failure during simulation leaves Sapling diff and token balances unchanged; retrying identical proofs');
      }
      const receipt = compact(await submit(variant, poolAlias, tokenAlias, pool, [outgoing, incoming], '1'));
      if (variant === 'fa1.2') {
        const deposit = `Parameter: (Pair ${key(owner)} (Pair ${key(pool)} 1))`;
        const exit = `Parameter: (Pair ${key(pool)} (Pair ${key(recipient)} 1))`;
        assert.ok(receipt.indexOf(deposit) >= 0 && receipt.indexOf(exit) > receipt.indexOf(deposit), receipt);
        assert.equal(await balance(variant, token, pool), 1n);
        assert.equal(await balance(variant, token, recipient), 2n);
      } else if (variant === 'fa2') {
        assert.ok(receipt.includes(`Parameter: { Pair ${key(owner)} { Pair ${key(pool)} (Pair 0 1) } ; Pair ${key(pool)} { Pair ${key(recipient)} (Pair 0 1) } }`), receipt);
        assert.equal(await balance(variant, token, pool), 1n);
        assert.equal(await balance(variant, token, recipient), 2n);
      } else {
        const held = await storage(pool);
        assert.equal(held.args[1].prim, 'Some');
        assert.equal(held.args[1].args[0].args[2].int, '1');
        assert.equal(held.args[2].string, token);
      }
      console.log(`PASS ${variant}: shield, fresh-root rejection with persisted positive control, private transfer, recipient payout, mixed batch`);
    }
    console.log(`All selected mockup checks passed (${variants.join(',')}). Solvent mixed batches assert order; they do not claim deposit-dependent liquidity.`);
  } finally {
    if (process.env.KEEP_MOCKUP === '1') console.log('Kept local test artifacts:', temporary);
    else {
      assert.equal(path.dirname(temporary), local);
      await fs.rm(temporary, { recursive: true, force: true });
    }
  }
}

main().catch((error) => { console.error(error.stack || error.message); process.exitCode = 1; });
