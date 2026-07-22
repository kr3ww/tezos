// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use evm_inspectors::TracerInspector;
use revm::{context::ContextTr, primitives::Log};
use tezos_smart_rollup_host::storage::StorageV1;
use tezosx_interfaces::Registry;

use crate::{database::EtherlinkVMDB, journal::Journal};

pub fn log<'j, Host, R, CTX>(context: &mut CTX, log: Log)
where
    Host: StorageV1 + 'j,
    R: Registry + 'j,
    CTX: ContextTr<Db = EtherlinkVMDB<'j, Host, R>, Journal = Journal<'j, Host, R>>,
{
    // Forward at emission through the dedicated tracer entry point — not the
    // `Inspector::log` hook, which is reserved for revm's own journal-diff
    // replay when a precompile frame resolves. The replay would deliver a
    // nested precompile's logs (and everything else journaled during the
    // precompile's execution window, e.g. a re-entrant leg's own logs) a
    // second time, attributed to the caller's frame; the call tracer
    // ignores it and every log attaches exactly once, when emitted.
    TracerInspector.precompile_log(context, log.clone());
    context.journal_mut().log(log);
}

pub mod change_sequencer_key;
pub mod constants;
pub mod initializer;
pub mod provider;
pub mod runtime_gateway;
pub mod send_outbox_message;

mod global_counter;
mod guard;
mod panic;
mod table;
mod verify_tezos_signature;
