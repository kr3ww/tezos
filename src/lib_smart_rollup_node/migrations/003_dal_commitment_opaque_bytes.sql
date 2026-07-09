-- SPDX-License-Identifier: MIT
-- SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>

-- ZODA node migration (KZG to ZODA): the rollup node now stores the DAL slot
-- commitment as a crypto-agnostic opaque byte blob (the commitment serialization
-- of the active protocol) instead of a b58check KZG commitment string. The node
-- never interprets the commitment cryptographically, so opaque bytes work for
-- any DAL scheme.
--
-- Recreate the table with a BLOB slot_commitment column and drop any stale rows:
-- pre-cutover rows hold KZG b58check commitments that are meaningless to a ZODA
-- node and cannot be re-decoded. There is no back-fill -- DAL slot headers get
-- rebuilt from L1 as blocks are processed.
DROP TABLE dal_slots_headers;

CREATE TABLE dal_slots_headers (
  block_hash VARCHAR(51) NOT NULL,
  slot_index INTEGER NOT NULL,
  published_level INTEGER NOT NULL,
  slot_commitment BLOB NOT NULL,
  PRIMARY KEY(block_hash, slot_index)
);
