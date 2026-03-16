// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use tezos_smart_rollup_host::path::OwnedPath;

#[derive(Debug, Default, PartialEq, Eq)]
pub struct MichelsonJournal {
    pub storage_snapshot_path: Option<OwnedPath>,
}

impl MichelsonJournal {
    pub fn new() -> Self {
        Self {
            storage_snapshot_path: None,
        }
    }
}
