// SPDX-License-Identifier: MIT
const { Buffer } = require('node:buffer');
const { readFile } = require('node:fs/promises');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');
const path = require('node:path');
const BigNumber = require('bignumber.js');
const { packDataBytes } = require('@taquito/michel-codec');
const { validateAddress, ValidationResult, b58DecodeAddress } = require('@taquito/utils');
// These distributed implementation modules are version-pinned by package-lock.
// They let us sign the actual address payload without overriding SDK validators
// or substituting a dummy implicit destination into a tez-only wallet method.
const sapling = require('@taquito/sapling');
const { SaplingForger } = require('@taquito/sapling/dist/lib/sapling-forger/sapling-forger');
const { SaplingTransactionBuilder } = require('./vendor/sapling-transactions-builder.cjs');
const { initSapling } = require('@taquito/sapling/dist/lib/sapling-params-loader');
const { convertValueToBigNumber } = require('@taquito/sapling/dist/lib/sapling-tx-viewer/helpers');
const execute = promisify(execFile);
const LIMIT = (1n << 63n) - 1n;
const PUBLIC_BALANCE_LIMIT = 2100000000000000n;
const VARIANTS = new Set(['fa1.2', 'fa2', 'ticket']);

function amountInBaseUnits(value) {
  if (typeof value !== 'string' || !/^[1-9][0-9]*$/.test(value)) {
    throw new Error('amount must be a positive integer decimal string in token base units');
  }
  if (BigInt(value) > LIMIT) throw new Error('amount exceeds the Sapling signed 64-bit range');
  return new BigNumber(value);
}

function packRecipient(variant, recipient) {
  if (!VARIANTS.has(variant)) throw new Error('variant must be fa1.2, fa2, or ticket');
  const base = recipient?.split('%')[0];
  if (!base || !/^(tz[1-5]|KT1)/.test(base) || validateAddress(base) !== ValidationResult.VALID) {
    throw new Error('recipient must be a valid implicit or KT1 address');
  }
  if (variant !== 'ticket' && recipient.includes('%')) {
    throw new Error('FA recipients must use the default entrypoint (no % suffix)');
  }
  const separator = recipient.indexOf('%');
  let entrypoint = '';
  if (separator !== -1) {
    entrypoint = recipient.slice(separator + 1);
    if (!base.startsWith('KT1')) throw new Error('implicit ticket recipients require the default entrypoint');
    if (!entrypoint.isWellFormed()) {
      throw new Error('named entrypoint must not contain unpaired UTF-16 surrogates');
    }
    if (!entrypoint || Buffer.byteLength(entrypoint, 'utf8') > 31) {
      throw new Error('named entrypoint must contain between one and 31 UTF-8 bytes');
    }
    if (entrypoint === 'default') throw new Error('write the bare address for the default entrypoint');
  }
  // Canonical address values are a Micheline bytes node containing a 22-byte
  // destination plus the entrypoint suffix. The pinned codec's address helper
  // omits tz4 and truncates multiple '%' suffixes, so decode the validated base
  // with utils and construct that bytes node explicitly. PACK contains no type
  // tag: PACK these bytes is byte-identical to canonical PACK address.
  const destination = Buffer.from(b58DecodeAddress(base, 'array'));
  if (destination.length !== 22) throw new Error('unexpected destination encoding; review protocol compatibility');
  const addressBytes = Buffer.concat([destination, Buffer.from(entrypoint, 'utf8')]);
  const packed = packDataBytes({ bytes: addressBytes.toString('hex') }, { prim: 'bytes' }).bytes;
  if (variant !== 'ticket' && packed.length !== 56) {
    throw new Error('FA default-address encoding does not match the pinned 28-byte contract guard');
  }
  return Buffer.from(packed, 'hex');
}

function formatParameters(variant, action, pool, transaction, amount) {
  const transactions = [{ bytes: transaction }];
  if (variant !== 'ticket') return { poolParameter: transactions };
  if (action !== 'shield') {
    return { poolParameter: { prim: 'Pair', args: [{ prim: 'None' }, transactions] } };
  }
  return {
    poolParameter: null,
    ticketIngress: 'A real ticket must accompany this proof through the configured ticketer/adapter.',
    // Only for the explicitly test-only sapling_ticket_minter.tz fixture.
    testMinterParameter: { prim: 'Pair', args: [{ string: pool }, transactions, { int: amount }] },
  };
}

async function snapshot(options) {
  if (!options.pool || !options.pool.startsWith('KT1') || options.pool.includes('%') || validateAddress(options.pool) !== ValidationResult.VALID) {
    throw new Error('pool must be a valid bare KT1 address');
  }
  const sources = [options.rpc, options.octezClient, options.diffFile].filter(Boolean);
  if (sources.length !== 1) throw new Error('choose exactly one of --rpc, --octez-client, or --diff-file');
  let chainId;
  let diff;
  if (options.diffFile) {
    if (options.action === 'unshield' && options.recipient?.startsWith('tz5')) {
      throw new Error('offline tz5 withdrawals cannot verify protocol activation; use --rpc or --octez-client');
    }
    if (!options.chainId) throw new Error('--diff-file requires --chain-id');
    chainId = options.chainId;
    diff = JSON.parse(await readFile(options.diffFile, 'utf8'));
  } else {
    const get = async (route) => {
      if (options.rpc) {
        const url = new URL(options.rpc);
        if (!['http:', 'https:'].includes(url.protocol)) throw new Error('RPC must use HTTP or HTTPS');
        const response = await fetch(options.rpc.replace(/\/$/, '') + route);
        if (!response.ok) throw new Error(`RPC ${route} returned ${response.status}`);
        return response.json();
      }
      const args = [];
      if (options.baseDir) args.push('--base-dir', options.baseDir);
      args.push('--mode', options.mode || 'mockup', 'rpc', 'get', route);
      const { stdout } = await execute(options.octezClient, args, { maxBuffer: 128 * 1024 * 1024 });
      return JSON.parse(stdout);
    };
    chainId = await get('/chains/main/chain_id');
    const requestedBlock = options.block || 'head';
    const localMockup = options.octezClient && (options.mode || 'mockup') === 'mockup';
    let block;
    if (localMockup) {
      // Mockup exposes one mutable context, not a historical block store. Its
      // reported genesis hash does not freeze that context. Callers must give
      // this process exclusive access to the selected local base directory.
      if (requestedBlock !== 'head') throw new Error('mockup snapshots support only head; historical block pinning requires an RPC node');
      block = 'head';
    } else {
      const hash = await get(`/chains/main/blocks/${encodeURIComponent(requestedBlock)}/hash`);
      if (typeof hash !== 'string' || !/^B[1-9A-HJ-NP-Za-km-z]+$/.test(hash)) {
        throw new Error('node did not return a block hash for the selected snapshot');
      }
      block = encodeURIComponent(hash);
    }
    if (options.action === 'unshield' && options.recipient?.startsWith('tz5')) {
      const constants = await get(`/chains/main/blocks/${block}/context/constants`);
      if (constants.tz5_account_enable !== true) {
        throw new Error('destination protocol does not enable tz5_account_enable; refusing to generate an unusable withdrawal');
      }
    }
    diff = await get(`/chains/main/blocks/${block}/context/contracts/${options.pool}/single_sapling_get_diff`);
  }
  if (!/^[0-9a-f]{64}$/i.test(diff.root || '') || !Array.isArray(diff.commitments_and_ciphertexts) || !Array.isArray(diff.nullifiers)) {
    throw new Error('invalid Sapling diff snapshot');
  }
  // Freeze one complete snapshot, so proof root and input selection agree even
  // if the RPC head advances while cryptographic work is in progress.
  return {
    chainId,
    diff,
    provider: {
      getChainId: async () => chainId,
      getSaplingDiffByContract: async (contract) => {
        if (contract !== options.pool) throw new Error('unexpected Sapling pool request');
        return diff;
      },
    },
  };
}

async function generate(options) {
  if (!VARIANTS.has(options.variant)) throw new Error('variant must be fa1.2, fa2, or ticket');
  if (!['shield', 'transfer', 'unshield'].includes(options.action)) throw new Error('action must be shield, transfer, or unshield');
  const amount = amountInBaseUnits(options.amount);
  if (options.action !== 'transfer' && BigInt(options.amount) > PUBLIC_BALANCE_LIMIT) {
    throw new Error('public Sapling balance exceeds 2100000000000000 token base units; split the shield or unshield into smaller transactions');
  }
  if (!options.paramsDir || !options.mnemonicFile) throw new Error('--params-dir and --mnemonic-file are required');
  const memo = options.memo || '';
  if (Buffer.byteLength(memo, 'utf8') > 8) throw new Error('memo exceeds the reference pool memo size of eight bytes');
  const boundData = options.action === 'unshield'
    ? packRecipient(options.variant, options.recipient)
    : Buffer.alloc(0);
  const state = await snapshot(options);
  // Configure the same loader used by the distributed low-level builder,
  // rather than the root bundle's separate copy of its configuration state.
  await initSapling({ params: {
    spendParamsPath: path.join(options.paramsDir, 'sapling-spend.params'),
    outputParamsPath: path.join(options.paramsDir, 'sapling-output.params'),
    spendParamsSha256: '8e48ffd23abb3a5fd9c5589204f32d9c31285a04b78096ba40a79b75677efc13',
    outputParamsSha256: '2f0ebbcbb9bb0bcffe95a397e7eba89c29eb4dde6191c339db88570e3f3fb0e4',
  } });
  const mnemonic = (await readFile(options.mnemonicFile, 'utf8')).trim();
  const signer = await sapling.InMemorySpendingKey.fromMnemonic(mnemonic);
  const viewingKey = await signer.getSaplingViewingKeyProvider();
  const ownAddress = (await viewingKey.getAddress()).address;
  const recipient = options.action === 'unshield' ? options.recipient : (options.recipient || ownAddress);
  const forger = new SaplingForger();
  const builder = new SaplingTransactionBuilder(
    { saplingSigner: signer }, forger,
    { contractAddress: options.pool, memoSize: 8 }, state.provider
  );
  let description;
  if (options.action === 'shield') {
    description = await builder.createShieldedTx([{ to: recipient, amount: amount.toFixed(), memo }], amount, boundData);
  } else {
    const viewer = new sapling.SaplingTransactionViewer(viewingKey, { contractAddress: options.pool }, state.provider);
    const { incoming } = await viewer.getIncomingAndOutgoingTransactionsRaw();
    const chosen = { inputsToSpend: [], sumSelectedInputs: new BigNumber(0) };
    for (const input of incoming) {
      if (input.isSpent || chosen.sumSelectedInputs.gte(amount)) continue;
      const { isSpent, ...spendable } = input;
      const value = convertValueToBigNumber(input.value);
      if (value.isZero()) continue;
      chosen.inputsToSpend.push(spendable);
      chosen.sumSelectedInputs = chosen.sumSelectedInputs.plus(value);
    }
    if (chosen.sumSelectedInputs.lt(amount)) throw new Error('insufficient unspent shielded balance');
    const outputs = options.action === 'transfer' ? [{ to: recipient, amount: amount.toFixed(), memo }] : [];
    description = await builder.createSaplingTx(outputs, amount, boundData, chosen);
  }
  const transaction = forger.forgeSaplingTransaction({ ...description, root: state.diff.root, boundData }).toString('hex');
  return {
    variant: options.variant, action: options.action, pool: options.pool,
    chainId: state.chainId, root: state.diff.root,
    amount: amount.toFixed(), recipient,
    publicBalance: description.balance.toFixed(), boundData: boundData.toString('hex'),
    transaction,
    ...formatParameters(options.variant, options.action, options.pool, transaction, amount.toFixed()),
  };
}

module.exports = { amountInBaseUnits, packRecipient, formatParameters, snapshot, generate };
