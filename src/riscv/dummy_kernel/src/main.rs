use std::vec;

#[cfg(target_os = "linux")]
use alloy_sol_types::{SolCall, sol};
use anyhow::{anyhow, bail};
use revm::{
    ExecuteCommitEvm, ExecuteEvm, MainBuilder, MainContext,
    bytecode::opcode,
    context::{Context, TxEnv, result::ResultAndState},
    context_interface::result::{ExecutionResult, Output},
    database::CacheDB,
    database_interface::EmptyDB,
    handler::EvmTr,
    primitives::{Bytes, TxKind, U256, address, hex},
};
use tezos_crypto_rs::blake2b::digest_256;
use tezos_smart_rollup::entrypoint;
use tezos_smart_rollup::inbox::InboxMessage;
use tezos_smart_rollup::inbox::InternalInboxMessage;
use tezos_smart_rollup::michelson::MichelsonUnit;
use tezos_smart_rollup::prelude::*;
use tezos_smart_rollup::storage::path::OwnedPath;
use tezos_smart_rollup::types::SmartRollupAddress;
use tezos_smart_rollup_constants::core::PREIMAGE_HASH_SIZE;
use tezos_smart_rollup_constants::riscv::SBI_FIRMWARE_TEZOS;
use tezos_smart_rollup_constants::riscv::SBI_TEZOS_REVEAL;
use tezos_smart_rollup_constants::riscv::SbiError;

const GLD_CONTRACT_BYTECODE: &str = include_str!("../contract.bin");
pub const MAGIC_BYTE: u8 = 0x1a;

fn create_operations() -> Option<Vec<TxEnv>> {
    let mut operations = Vec::new();

    // deploy the contract
    let bytecode: Bytes = hex::decode(GLD_CONTRACT_BYTECODE)
        .expect("Failed to decode hex string")
        .into();

    operations.push(TxEnv {
        kind: TxKind::Create,
        data: bytecode,
        ..TxEnv::default()
    });

    let address = address!("Bd770416a3345F91E4B34576cb804a576fa48EB1");
    let alice = address!("647384899878C28EC3F61d100daF4d40471f1852");
    let bob = address!("983267588688C28EC3F61d100daF4d40471f1853");

    // mint coins for alice

    // Generate abi for the function we want to call from the contract
    // Solidity source code from https://github.com/OpenZeppelin/openzeppelin-contracts/blob/v5.3.0/contracts/token/ERC20/IERC20.sol
    // and my extension of the ERC20 contract
    sol! {
        function mint(address to, uint256 amount) pubic onlyOwner;
    }

    let mint_to_alice = mintCall {
        to: alice,
        amount: U256::from(100),
    }
    .abi_encode();

    operations.push(TxEnv {
        kind: TxKind::Call(address),
        data: mint_to_alice.into(),
        //Mint coins if caller ("from" in this case) is Zero
        caller: address!("0000000000000000000000000000000000000001"),
        // "transaction value in wei" Huh what does that mean. Setting gas cost?
        value: U256::from(0),
        ..TxEnv::default()
    });

    // Query Alice's balance

    sol! {
        function balanceOf(address account) external view returns (uint256);
    }

    let query = balanceOfCall { account: alice }.abi_encode();

    operations.push(TxEnv {
        kind: TxKind::Call(address),
        data: query.into(),
        nonce: 1,
        ..TxEnv::default()
    });

    // Transfer from Alice to bob

    //sol! {
    //    function transfer(address to, uint256 value) external returns (bool);
    //}

    //let encoded = transferCall {
    //    to: bob,
    //    value: U256::from(40),
    //}
    //    .abi_encode();
    Some(operations)
}

fn execute_evm(operations: Vec<TxEnv>) -> anyhow::Result<()> {
    let mut evm = Context::mainnet()
        .with_db(CacheDB::<EmptyDB>::default())
        .build_mainnet();

    for tx in operations {
        evm.transact_commit(tx)?;
    }
    Ok(())
}

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    let operations = create_operations().expect("failed to create operations");
    let res = execute_evm(operations);

    host.write_debug(&format!("Result of evm stuff: {:?}\n", res));

    loop {
        match host.read_input() {
            Ok(Some(message)) => {
                // Parse the payload of the message
                match InboxMessage::<MichelsonUnit>::parse(message.as_ref()) {
                    Ok((remaining, InboxMessage::External([MAGIC_BYTE, data @ ..]))) => {
                        // Only process external messages that begin with the magic byte
                        // that we have defined for this rollup.
                        debug_assert!(remaining.is_empty());
                        let message = String::from_utf8_lossy(data);
                        debug_msg!(host, "External message: \"{}\"\n", message);
                    }
                    Ok(_) => {
                        // Ignore any other message
                        debug_msg!(host, "ignore other message \n");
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
                break;
            }
            Err(_) =>
            // An error here would most likely indicate a malformed message, ignore.
            {
                continue;
            }
        }
    }

    // Commenting this loop makes my output (from above) appear twice which is weird
    // So I comment just the debug statements to get rid of the noise
    //while let Some(msg) = host.read_input().expect("Want message") {
    //    let (_, msg) = InboxMessage::<MichelsonUnit>::parse(msg.as_ref())
    //        .expect("Failed to parse inbox message");
    //    match msg {
    //        // When running a rollup node with this kernel through Tezt tests
    //        // `InfoPerlevel` messages are not identical for each run. This can
    //        // result in slight changes to the number of ticks used to
    //        // format them, which causes regression tests to fail.
    //        InboxMessage::Internal(InternalInboxMessage::InfoPerLevel(_)) => {
    //            // debug_msg!(host, "Internal(InfoPerLevel)\n")
    //        }
    //        msg => {} //debug_msg!(host, "{:#?}\n", msg),
    //    }
    //}

    // Drain the inbox, making the sandbox stop. This command should not be
    // reachable from both the rollup node and the sandbox. It is needed as a
    // temporary workaround for RV-540: Divergence between rollup node and
    // sandbox behaviour.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
