// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

fn main() {
    // Sets the `pvm_kind` cfg, which selects the host-function bindings that
    // the SDK compiles.
    tezos_smart_rollup_build_utils::generate_cfg_aliases();
}
