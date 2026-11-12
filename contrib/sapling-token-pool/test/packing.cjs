// SPDX-License-Identifier: MIT
// Compare the canonical encoder with the caller-selected native protocol client.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { promisify } = require('node:util');
const { execFile } = require('node:child_process');
const { b58Encode, PrefixV2 } = require('@taquito/utils');
const { packDataBytes } = require('@taquito/michel-codec');
const { packRecipient } = require('../client.cjs');
const execute = promisify(execFile);

async function main() {
  const local = path.resolve(__dirname, '../.local');
  await fs.mkdir(local, { recursive: true });
  const directory = await fs.mkdtemp(path.join(local, 'packing-'));
  const client = process.env.OCTEZ_CLIENT || 'octez-client';
  const cli = async (...args) => (await execute(client, ['--base-dir', path.join(directory, 'enabled'), '--mode', 'mockup', ...args])).stdout;
  try {
    console.log((await execute(client, ['--version'])).stdout.trim());
    const enabled = path.join(directory, 'enabled.json');
    await fs.writeFile(enabled, JSON.stringify({ tz5_account_enable: true, zk_rollup_enable: true }));
    await cli('--protocol', 'ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK', 'create', 'mockup', '--protocol-constants', enabled);
    const families = [PrefixV2.Ed25519PublicKeyHash, PrefixV2.Secp256k1PublicKeyHash,
      PrefixV2.P256PublicKeyHash, PrefixV2.BLS12_381PublicKeyHash, PrefixV2.MLDSA44PublicKeyHash];
    const addresses = families.map((prefix) => b58Encode(new Uint8Array(20), prefix));
    const originated = 'KT1RJ6PbjHpwc3M5rw5s2Nbmefwbuwbdxton';
    const complexEntrypoint = originated + '%receive%part';
    addresses.push(originated, originated + '%receive', complexEntrypoint);
    for (const address of addresses) {
      const result = await cli('hash', 'data', JSON.stringify(address), 'of', 'type', 'address');
      const native = result.match(/Raw packed data: 0x([0-9a-f]+)/)?.[1];
      assert.ok(native, result);
      const variants = address.includes('%') ? ['ticket'] : ['fa1.2', 'fa2', 'ticket'];
      for (const variant of variants) assert.equal(packRecipient(variant, address).toString('hex'), native);
      // Preserve existing tz1/default-KT1/named-KT1 byte behavior exactly.
      if (address.startsWith('tz1') || address.startsWith('KT1')) {
        const legacy = packDataBytes({ string: address }, { prim: 'address' }).bytes;
        if (address === complexEntrypoint) {
          assert.notEqual(legacy, native, 'the pinned SDK helper truncates this valid entrypoint name');
        } else assert.equal(legacy, native);
      }
      console.log(`PASS native PACK address ${address}: ${native}`);
    }
    // These protocol destination families are outside the portable builder's
    // supported recipients. Check their encoding separately: the contract's
    // 28-byte default-entrypoint guard also applies to native rollup addresses.
    const rollupData = (tag, entrypoint) => {
      const destination = Buffer.alloc(22);
      destination[0] = tag;
      return Buffer.concat([destination, Buffer.from(entrypoint, 'utf8')]);
    };
    for (const [family, tag] of [['sr1', 3], ['zk1', 4]]) {
      for (const entrypoint of ['', 'receive%part']) {
        const data = rollupData(tag, entrypoint);
        const result = await cli('hash', 'data', '0x' + data.toString('hex'), 'of', 'type', 'address');
        const native = result.match(/Raw packed data: 0x([0-9a-f]+)/)?.[1];
        assert.ok(native, result);
        const length = Buffer.alloc(4);
        length.writeUInt32BE(data.length);
        assert.equal(native, Buffer.concat([Buffer.from([5, 10]), length, data]).toString('hex'));
        assert.equal(native.length / 2, 28 + Buffer.byteLength(entrypoint, 'utf8'));
        console.log(`PASS native ${family}/${entrypoint || 'default'} PACK framing and length`);
      }
    }
    const disabledDirectory = path.join(directory, 'disabled');
    const disabled = path.join(directory, 'disabled.json');
    await fs.writeFile(disabled, JSON.stringify({ tz5_account_enable: false, zk_rollup_enable: false }));
    const off = (...args) => execute(client, ['--base-dir', disabledDirectory, '--mode', 'mockup', ...args]);
    await off('--protocol', 'ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK', 'create', 'mockup', '--protocol-constants', disabled);
    const optimizedTz5 = '0x' + packRecipient('ticket', addresses[4]).subarray(6).toString('hex');
    for (const data of [JSON.stringify(addresses[4]), optimizedTz5]) {
      await assert.rejects(off('hash', 'data', data, 'of', 'type', 'address'),
        (error) => /Tz5_account_disabled/.test(error.stdout + error.stderr));
    }
    // The flag disables tz5 rather than address parsing generally.
    await off('hash', 'data', JSON.stringify(addresses[0]), 'of', 'type', 'address');
    for (const entrypoint of ['', 'receive%part']) {
      await assert.rejects(off('hash', 'data', '0x' + rollupData(4, entrypoint).toString('hex'), 'of', 'type', 'address'),
        (error) => /Zk_rollup_disabled/.test(error.stdout + error.stderr));
    }
    await off('hash', 'data', '0x' + rollupData(3, '').toString('hex'), 'of', 'type', 'address');
    console.log('PASS all native packing comparisons (tz1..tz5, default KT1, named ticket KT1 including receive%part); disabled readable/optimized tz5 rejects with Tz5_account_disabled and tz1 remains accepted.');
    console.log('PASS native rollup packing controls; disabled zk1 rejects with Zk_rollup_disabled and sr1 remains accepted. These checks make no rollup custody or receiver claim.');
  } finally {
    assert.equal(path.dirname(directory), local);
    await fs.rm(directory, { recursive: true, force: true });
  }
}
main().catch((error) => { console.error(error.stack || error.message); process.exitCode = 1; });
