// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

#[derive(Debug)]
pub enum Protocol {
    S023,
    T024,
}

#[cfg(test)]
pub const TARGET_TEZOS_PROTOCOL: Protocol = Protocol::S023;
