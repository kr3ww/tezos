--------------------------------------------------------
-- SPDX-License-Identifier: MIT                       --
-- Copyright (c) 2026 Functori <contact@functori.com> --
--------------------------------------------------------

-- One row per Layer 1 block in which the node saw the NDS signal.
CREATE TABLE nds_signals (
  block_hash VARCHAR(51) PRIMARY KEY,
  block_level INTEGER NOT NULL,
  signal_level INTEGER NOT NULL
);
