use revm::{
    ExecuteCommitEvm, MainBuilder, MainContext,
    context::{Context, TxEnv},
    database::CacheDB,
    database_interface::EmptyDB,
};
use tezos_smart_rollup::entrypoint;
use tezos_smart_rollup::inbox::ExternalMessageFrame;
use tezos_smart_rollup::inbox::InboxMessage;
use tezos_smart_rollup::michelson::MichelsonUnit;
use tezos_smart_rollup::prelude::*;

/// `exec` is a handles what to do with a successfully parsed external framed message
/// # Returns
/// whether more input is present in the inbox
fn get_inbox_message(host: &mut impl Runtime) -> Option<TxEnv> {
    // loop until a valid response
    loop {
        match host.read_input() {
            Ok(Some(message)) => {
                // Parse the payload of the message. Use `MichelsonUnit` as we aren't concerned with
                // internal messages here
                match InboxMessage::<MichelsonUnit>::parse(message.as_ref()) {
                    Ok((_remaining, InboxMessage::External(bytes))) =>
                    //debug_assert!(remaining.is_empty());
                    {
                        match ExternalMessageFrame::parse(bytes) {
                            Ok(frame) => match frame {
                                ExternalMessageFrame::Targetted { address, contents } => {
                                    let metadata = host.reveal_metadata();
                                    let rollup_address = metadata.address();
                                    if &rollup_address != address.hash() {
                                        debug_msg!(
                                            host,
                                            "Skipping message: External message targets another rollup. Expected: {}. Found: {}\n",
                                            rollup_address,
                                            address.hash()
                                        );
                                        continue;
                                    } else {
                                        let tx: TxEnv = bincode::deserialize(contents).ok()?;
                                        //.expect("Failed to parse bytes as TxEnv")?;
                                        return Some(tx);
                                    }
                                }
                            },
                            Err(_) => {
                                debug_msg!(host, "Failed to parse the external message frame\n");
                                continue;
                            }
                        }
                    }
                    Ok(_) => {
                        // Ignore any other message
                        debug_msg!(host, "ignore internal message \n");
                        continue;
                    }
                    Err(_) =>
                    // Error parsing the message. This could happen when parsing a message
                    // sent to a different rollup, which might have a different Michelson type.
                    {
                        continue;
                    }
                }
            }
            Ok(None) =>
            // Exit loop when there are no more messages to read.
            {
                return None;
            }
            Err(_) =>
            // An error here would most likely indicate a malformed message, ignore.
            {
                continue;
            }
        }
    }
}

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    let mut evm = Context::mainnet()
        .with_db(CacheDB::<EmptyDB>::default())
        .build_mainnet();

    while let Some(tx) = get_inbox_message(host) {
        match evm.transact_commit(tx) {
            Ok(_foo) => {
                debug_msg!(host, "Successful transaction\n");
            }
            Err(_bar) => {
                debug_msg!(host, "Unsuccessful transaction\n");
            }
        }
    }

    // Drain the inbox, making the sandbox stop. This command should not be
    // reachable from both the rollup node and the sandbox. It is needed as a
    // temporary workaround for RV-540: Divergence between rollup node and
    // sandbox behaviour.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
