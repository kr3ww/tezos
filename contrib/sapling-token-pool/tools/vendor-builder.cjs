// SPDX-License-Identifier: MIT
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const source = require.resolve('@taquito/sapling/dist/lib/sapling-tx-builder/sapling-transactions-builder');
const expectedHash = '280993b18e876e8696d91224516c96212bf3dedf564cc2c9eb2874e0bd0e8ec9';

function adaptedBuilder() {
  let text = fs.readFileSync(source, 'utf8');
  if (createHash('sha256').update(text).digest('hex') !== expectedHash) {
    throw new Error('Pinned upstream builder changed; review the adapter before regenerating');
  }
  // Correct only the emitted CommonJS default import and relocate unchanged
  // sibling imports. No validation, proving, signing or ciphertext logic changes.
  text = text.replaceAll('blakejs_1.default.blake2b', 'blakejs_1.blake2b');
  for (const sibling of ['constants', 'sapling-tx-viewer/helpers', 'sapling-state/sapling-state', 'sapling-module-wrapper']) {
    text = text.replaceAll(`require("../${sibling}")`, `require("@taquito/sapling/dist/lib/${sibling}")`);
  }
  return '// SPDX-License-Identifier: Apache-2.0\n'
    + '// Derived from @taquito/sapling 25.1.1; see README.md and NOTICE.\n'
    + '// Changed: CommonJS blakejs import interop and sibling module paths only.\n'
    + text;
}

if (require.main === module) {
  fs.writeFileSync(path.join(__dirname, '../vendor/sapling-transactions-builder.cjs'), adaptedBuilder());
}
module.exports = { adaptedBuilder, expectedHash };
