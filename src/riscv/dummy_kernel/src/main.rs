mod sbi_crypto;

use tezos_smart_rollup::entrypoint;
use tezos_smart_rollup::inbox::InboxMessage;
use tezos_smart_rollup::inbox::InternalInboxMessage;
use tezos_smart_rollup::michelson::MichelsonUnit;
use tezos_smart_rollup::prelude::*;

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    while let Some(msg) = host.read_input().expect("Want message") {
        let (_, msg) = InboxMessage::<MichelsonUnit>::parse(msg.as_ref())
            .expect("Failed to parse inbox message");
        match msg {
            // When running a rollup node with this kernel through Tezt tests
            // `InfoPerlevel` messages are not identical for each run. This can
            // result is slight changes to the number of ticks used to
            // format them, which causes regression tests to fail.
            InboxMessage::Internal(InternalInboxMessage::InfoPerLevel(_)) => {
                debug_msg!(host, "Internal(InforPerLevel)\n")
            }
            msg => debug_msg!(host, "{:#?}\n", msg),
        }
    }

    // Drain the inbox, making the sandbox stop.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
