// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use tezos_smart_rollup::{core_unsafe::PREIMAGE_HASH_SIZE, entrypoint, prelude::Runtime};

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    host.write_debug("Starting Dummy SDK Kernel\n");

    // TODO: The below reveals are being implemented / updated
    // track with the following linear project:
    // https://linear.app/tezos/project/reveal-support-4855d60e4e4f

    // Reveal metadata: implemented (not by pointing at reveal raw yet, so will be updated, but doesn't currently panic.)
    host.write_debug("Reveal metadata, expected to succeed...\n");
    let result = host.reveal_metadata();
    host.write_debug(&format!("Rollup address: {:?}\n", result));

    // Reveal Preimage: unimplemented.
    host.write_debug("Reveal preimage, expected error: \"Err(RevealErr(UnsupportedReveal))\"...\n");

    let hash = [0u8; PREIMAGE_HASH_SIZE];
    let mut buffer = [0u8];
    let result = host.reveal_preimage(&hash, &mut buffer[..]);
    host.write_debug(&format!("\nPreimage: {:?}\n", result));

    // Drain the inbox, making the sandbox stop.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
