// SPDX-License-Identifier: MIT
const test = require('node:test');
const assert = require('node:assert/strict');
const { b58Encode, PrefixV2 } = require('@taquito/utils');
const { amountInBaseUnits, packRecipient, formatParameters, snapshot, generate } = require('../client.cjs');
const implicit = 'tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx';
const originated = 'KT1RJ6PbjHpwc3M5rw5s2Nbmefwbuwbdxton';

test('local builder changes only reviewed interop paths from the pinned artifact', () => {
  const { adaptedBuilder } = require('../tools/vendor-builder.cjs');
  const { readFileSync } = require('node:fs');
  const path = require('node:path');
  assert.equal(readFileSync(path.join(__dirname, '../vendor/sapling-transactions-builder.cjs'), 'utf8'), adaptedBuilder());
});

test('FA payloads use canonical packed address for both owner kinds', () => {
  for (const variant of ['fa1.2', 'fa2']) {
    for (const recipient of [implicit, originated]) {
      const packed = packRecipient(variant, recipient);
      assert.equal(packed.length, 28);
      assert.equal(packed.subarray(0, 6).toString('hex'), '050a00000016');
    }
    assert.throws(() => packRecipient(variant, originated + '%receive'), /default entrypoint/);
    assert.throws(() => packRecipient(variant, implicit + '%receive'), /default entrypoint/);
  }
  const families = [PrefixV2.Ed25519PublicKeyHash, PrefixV2.Secp256k1PublicKeyHash,
    PrefixV2.P256PublicKeyHash, PrefixV2.BLS12_381PublicKeyHash, PrefixV2.MLDSA44PublicKeyHash];
  for (const [tag, prefix] of families.entries()) {
    const address = b58Encode(new Uint8Array(20), prefix);
    assert.equal(packRecipient('fa2', address).toString('hex'), '050a0000001600' + tag.toString(16).padStart(2, '0') + '00'.repeat(20));
  }
});

test('ticket payload preserves the named receiving entrypoint', () => {
  const packed = packRecipient('ticket', originated + '%receive');
  assert.equal(packed.subarray(-7).toString(), 'receive');
  assert.equal(packed.length, 35);
  for (const suffix of ['', 'a'.repeat(32), 'é'.repeat(16)]) {
    assert.throws(() => packRecipient('ticket', originated + '%' + suffix), /31 UTF-8 bytes/);
  }
  assert.throws(() => packRecipient('ticket', originated + '%default'), /bare address/);
  assert.equal(packRecipient('ticket', originated + '%receive%part').toString('hex'),
    '050a0000002201b752c7f3de31759bce246416a6823e86b9756c6c00726563656976652570617274');
  assert.equal(packRecipient('ticket', originated + '%abc%foo').subarray(28).toString(), 'abc%foo');
  assert.throws(() => packRecipient('ticket', implicit + '%receive'), /implicit ticket recipients.*default/);
  assert.equal(packRecipient('ticket', originated + '%' + 'a'.repeat(31)).length, 59);
});

test('ticket entrypoint encoding rejects malformed Unicode without normalizing valid names', () => {
  for (const suffix of ['\ud800', '\udc00', 'receive\ud800part', '\ud800\ud800']) {
    assert.throws(() => packRecipient('ticket', originated + '%' + suffix), /unpaired UTF-16 surrogates/);
  }
  const paired = 'receive\ud83d\ude00';
  assert.equal(packRecipient('ticket', originated + '%' + paired).subarray(28).toString('utf8'), paired);
  assert.notDeepEqual(packRecipient('ticket', originated + '%é'), packRecipient('ticket', originated + '%e\u0301'));
});

test('base units remain exact and reject fractional/overflow inputs', () => {
  assert.equal(amountInBaseUnits('9007199254740993').toFixed(), '9007199254740993');
  for (const invalid of ['0', '-1', '1.5', '1e6', '01', '9223372036854775808', 1, Number.MAX_SAFE_INTEGER + 1, 1n, null, undefined]) {
    assert.throws(() => amountInBaseUnits(invalid));
  }
});

test('public balance limit is checked before loading state or proving parameters', async () => {
  for (const variant of ['fa1.2', 'fa2', 'ticket']) {
    for (const action of ['shield', 'unshield']) {
      await assert.rejects(generate({ variant, action, amount: '2100000000000001' }), /public Sapling balance exceeds/);
      await assert.rejects(generate({ variant, action, amount: '2100000000000000' }), /params-dir and --mnemonic-file are required/);
    }
    await assert.rejects(generate({ variant, action: 'transfer', amount: '9007199254740993' }), /params-dir and --mnemonic-file are required/);
  }
});

test('ticket ingress is explicitly separate from a serializable pool call', () => {
  const ingress = formatParameters('ticket', 'shield', originated, 'abcd', '15');
  assert.equal(ingress.poolParameter, null);
  assert.deepEqual(ingress.testMinterParameter.args[2], { int: '15' });
  const exit = formatParameters('ticket', 'unshield', originated, 'abcd', '15');
  assert.deepEqual(exit.poolParameter.args[0], { prim: 'None' });
  assert.deepEqual(exit.poolParameter.args[1], [{ bytes: 'abcd' }]);
});

test('pool domain is a bare KT1 before any snapshot is read', async () => {
  await assert.rejects(snapshot({ pool: originated + '%receive', diffFile: 'missing.json', chainId: 'Net...' }), /bare KT1/);
});

test('online tz5 withdrawal preflight requires an explicitly enabled protocol', async () => {
  const originalFetch = global.fetch;
  const recipient = b58Encode(new Uint8Array(20), PrefixV2.MLDSA44PublicKeyHash);
  const options = { pool: originated, action: 'unshield', recipient, rpc: 'https://example.invalid' };
  const diff = { root: '00'.repeat(32), commitments_and_ciphertexts: [], nullifiers: [] };
  try {
    for (const enabled of [false, undefined, true]) {
      const requests = [];
      global.fetch = async (url) => {
        requests.push(url);
        const value = url.endsWith('/chain_id') ? 'Net-test'
          : url.endsWith('/hash') ? 'BLockGenesisGenesisGenesisGenesisGenesisCCCCCeZiLHU'
          : url.endsWith('/constants') ? { tz5_account_enable: enabled } : diff;
        return { ok: true, json: async () => value };
      };
      if (enabled === true) assert.deepEqual((await snapshot(options)).diff, diff);
      else {
        await assert.rejects(snapshot(options), /does not enable tz5_account_enable/);
        assert.equal(requests.length, 3, 'reject before requesting a Sapling snapshot or proving');
      }
      const contextRequests = requests.filter((url) => /\/context\//.test(url));
      assert.ok(contextRequests.every((url) => url.includes('/blocks/BLockGenesisGenesisGenesisGenesisGenesisCCCCCeZiLHU/')),
        'constants and Sapling diff must use the resolved hash, never a moving head alias');
    }
    await assert.rejects(snapshot({ ...options, rpc: undefined, diffFile: 'unread.json', chainId: 'Net-test' }), /offline tz5 withdrawals/);
  } finally { global.fetch = originalFetch; }
});
