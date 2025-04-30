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
    primitives::{Address, Bytes, TxKind, U256, address, hex},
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
// This is fragile since it is hardcoded for the GLDToken contract of originator with address 0x1
const CONTRACT_ADDRESS: Address = address!("Bd770416a3345F91E4B34576cb804a576fa48EB1");
const ALICE: Address = address!("647384899878C28EC3F61d100daF4d40471f1852"); // random
const BOB: Address = address!("983267588688C28EC3F61d100daF4d40471f1853"); // random
const MINTER: Address = address!("0000000000000000000000000000000000000001");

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

    // mint coins for ALICE

    // Generate abi for the function we want to call from the contract
    // Solidity source code from https://github.com/OpenZeppelin/openzeppelin-contracts/blob/v5.3.0/contracts/token/ERC20/IERC20.sol
    // and my extension of the ERC20 contract
    sol! {
        function mint(address to, uint256 amount) pubic onlyOwner;
    }

    let mint_to_alice = mintCall {
        to: ALICE,
        amount: U256::from(100),
    }
    .abi_encode();

    operations.push(TxEnv {
        kind: TxKind::Call(CONTRACT_ADDRESS),
        data: mint_to_alice.into(),
        //Mint coins if caller ("from" in this case) is Zero
        caller: MINTER,
        // "transaction value in wei" Huh what does that mean. Setting gas cost?
        value: U256::from(0),
        ..TxEnv::default()
    });

    // Transfer from ALICE to BOB

    sol! {
        function transfer(address to, uint256 value) external returns (bool);
    }

    let alice_to_bob = transferCall {
        to: BOB,
        value: U256::from(40),
    }
    .abi_encode();

    operations.push(TxEnv {
        kind: TxKind::Call(CONTRACT_ADDRESS),
        data: alice_to_bob.into(),
        caller: ALICE,
        nonce: 0,
        ..TxEnv::default()
    });

    // Query ALICE's balance
    sol! {
        function balanceOf(address account) external view returns (uint256);
    }

    let query = balanceOfCall { account: ALICE }.abi_encode();

    operations.push(TxEnv {
        kind: TxKind::Call(CONTRACT_ADDRESS),
        data: query.into(),
        nonce: 1,
        ..TxEnv::default()
    });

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

// Assumes a very particular order of operations so that it can unpack the results and make sure
// they're correct
fn execute_evm_debug(operations: Vec<TxEnv>, host: &mut impl Runtime) -> anyhow::Result<()> {
    let mut evm = Context::mainnet()
        .with_db(CacheDB::<EmptyDB>::default())
        .build_mainnet();

    // deploy the contract
    let ref_tx0 = evm.transact_commit(operations[0].clone())?;
    let ExecutionResult::Success {
        output: Output::Create(_, Some(address)),
        ..
    } = ref_tx0
    else {
        bail!("Failed to create contract: {ref_tx0:#?}");
    };
    debug_msg!(host, "Created contract at {address}\n");

    //mint coins for ALICE

    evm.transact_commit(operations[1].clone())?;
    evm.transact_commit(operations[2].clone())?;
    let ref_tx3 = evm.transact_commit(operations[3].clone())?;

    let Some(foo) = ref_tx3.output() else {
        bail!("no output")
    };
    debug_msg!(host, "Alice balance (0x3c is 60 is expected): {:?}\n", foo);
    Ok(())
}

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    let operations = create_operations().expect("failed to create operations");
    let res = execute_evm_debug(operations, host);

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

    // Drain the inbox, making the sandbox stop. This command should not be
    // reachable from both the rollup node and the sandbox. It is needed as a
    // temporary workaround for RV-540: Divergence between rollup node and
    // sandbox behaviour.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
