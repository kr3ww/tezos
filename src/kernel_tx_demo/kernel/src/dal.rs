// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Utility functions for handling DAL slots.
//!
//! This is currently **experimental** and should be used with caution.
#![cfg(feature = "dal")]

extern crate alloc;
extern crate tezos_crypto_rs as crypto;

use tezos_smart_rollup_core::supports_dal_with_lag;
use tezos_smart_rollup_host::path::{OwnedPath, RefPath};

#[cfg(feature = "debug")]
use tezos_smart_rollup_debug::debug_msg;

use tezos_smart_rollup_host::runtime::Runtime;

/// Storage path for the current protocol name.
const PROTOCOL_PATH: RefPath = RefPath::assert_from(b"/kernel/protocol");

/// Check if the current protocol supports reveal_dal_page_with_lag.
fn protocol_supports_dal_with_lag(host: &impl Runtime) -> bool {
    match host.store_read_all(&PROTOCOL_PATH) {
        Ok(data) => {
            let protocol = core::str::from_utf8(&data).unwrap_or("");
            supports_dal_with_lag(protocol)
        }
        Err(_) => false, // No protocol stored yet, use legacy
    }
}

/// Store the protocol name from a ProtocolMigration message.
pub(crate) fn store_protocol(host: &mut impl Runtime, protocol: &str) {
    let path: OwnedPath = PROTOCOL_PATH.into();
    if let Err(_e) = host.store_write(&path, protocol.as_bytes(), 0) {
        #[cfg(feature = "debug")]
        debug_msg!(host, "Failed to store protocol: {:?}\n", _e);
    } else {
        #[cfg(feature = "debug")]
        debug_msg!(host, "Protocol migration detected: {}\n", protocol);
    }
}

#[allow(dead_code)]
pub(crate) fn store_dal_slot(
    host: &mut impl Runtime,
    published_level: i32,
    num_pages: usize,
    page_size: usize,
    slot_index: u8,
    attestation_lag: u8,
    path_to_store: OwnedPath,
) {
    let use_lag = protocol_supports_dal_with_lag(host);

    let mut buffer = vec![0u8; page_size];
    for page_index in 0..(num_pages as i16) {
        let result = if use_lag {
            host.reveal_dal_page_with_lag(
                published_level,
                slot_index,
                page_index,
                attestation_lag,
                &mut buffer,
            )
        } else {
            host.reveal_dal_page(published_level, slot_index, page_index, &mut buffer)
        };

        match result {
            Ok(size) => {
                #[cfg(feature = "debug")]
                debug_msg!(host, "Revealed dal page with size {size}\n");
                if size == 0 {
                    return;
                }
                host.store_write(&path_to_store, &buffer, (page_index as usize) * page_size)
                    .map_err(|_| "Error writing to storage".to_string())
                    .unwrap_or_default();
            }
            Err(_e) => {
                #[cfg(feature = "debug")]
                debug_msg!(host, "Failed to reveal dal page. Error: {:?}", _e);
                // Stop fetching pages on error
                return;
            }
        }
    }
}
