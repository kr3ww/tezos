use revm::{
    ExecuteCommitEvm, ExecuteEvm, MainBuilder, MainContext,
    context::{Context, TxEnv},
    context_interface::result::{ExecutionResult, Output},
    database::CacheDB,
    database_interface::EmptyDB,
};
//use bincode::{decode_from_slice, encode_to_vec};
use tezos_smart_rollup::entrypoint;
use tezos_smart_rollup::inbox::ExternalMessageFrame;
use tezos_smart_rollup::inbox::InboxMessage;
use tezos_smart_rollup::michelson::MichelsonUnit;
use tezos_smart_rollup::prelude::*;

// Returns whether more input is present
fn handle_inbox_message<A, B>(
    host: &mut impl Runtime,
    mut exec: impl FnMut(TxEnv) -> Result<A, B>,
) -> bool {
    match host.read_input() {
        Ok(Some(message)) => {
            // Parse the payload of the message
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
                                } else {
                                    let tx: TxEnv = bincode::deserialize(&contents).unwrap();
                                    // For verbose debugging
                                    // debug_msg!(host, "Received transaction: \n{:#?}\n", tx);
                                    //match evm.transact_commit(tx) {
                                    match exec(tx) {
                                        Ok(_foo) => {
                                            debug_msg!(host, "Successful transaction\n");
                                        }
                                        Err(_bar) => {
                                            debug_msg!(host, "Unsuccessful transaction\n");
                                        }
                                    }
                                }
                                true
                            }
                        },
                        Err(_) => {
                            debug_msg!(host, "Failed to parse the external message frame\n");
                            true
                        }
                    }
                }
                Ok(_) => {
                    // Ignore any other message
                    debug_msg!(host, "ignore other message \n");
                    true
                }
                Err(_) =>
                // Error parsing the message. This could happen when parsing a message
                // sent to a different rollup, which might have a different Michelson type.
                {
                    true
                }
            }
        }
        Ok(None) =>
        // Exit loop when there are no more messages to read.
        {
            false
        }
        Err(_) =>
        // An error here would most likely indicate a malformed message, ignore.
        {
            true
        }
    }
}

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    let mut evm = Context::mainnet()
        .with_db(CacheDB::<EmptyDB>::default())
        .build_mainnet();

    while handle_inbox_message(host, |tx| evm.transact_commit(tx)) {}

    // Drain the inbox, making the sandbox stop. This command should not be
    // reachable from both the rollup node and the sandbox. It is needed as a
    // temporary workaround for RV-540: Divergence between rollup node and
    // sandbox behaviour.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
