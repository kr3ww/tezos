mod sbi_crypto;

#[cfg(target_os = "linux")]
mod linux_only;
use alloy_sol_types::{SolCall, sol};
use anyhow::{anyhow, bail};
use revm::{
    ExecuteCommitEvm, ExecuteEvm, MainBuilder, MainContext,
    bytecode::opcode,
    context::{Context, result::ResultAndState},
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

//-------------------------My random stuff start---------------------------

const GLD_CONTRACT_BYTECODE: &str = include_str!("../contract.bin");

fn foo() -> anyhow::Result<()> {
    // deploy the contract
    let code = hex::decode(GLD_CONTRACT_BYTECODE).expect("Failed to decode hex string");
    let bytecode: Bytes = code.into();
    let ctx = Context::mainnet()
        .modify_tx_chained(|tx| {
            tx.kind = TxKind::Create;
            tx.data = bytecode.clone();
        })
        .with_db(CacheDB::<EmptyDB>::default());

    let mut evm = ctx.build_mainnet();

    println!("bytecode: {}", hex::encode(bytecode));
    let ref_tx = evm.replay_commit()?;
    let ExecutionResult::Success {
        output: Output::Create(_, Some(address)),
        ..
    } = ref_tx
    else {
        bail!("Failed to create contract: {ref_tx:#?}");
    };

    println!("Created contract at {address}");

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

    evm.ctx().modify_tx(|tx| {
        tx.kind = TxKind::Call(address);
        tx.data = mint_to_alice.into();
        // Mint coins if caller ("from" in this case) is Zero
        tx.caller = address!("0000000000000000000000000000000000000001");
        // "transaction value in wei" Huh what does that mean. Setting gas cost?
        tx.value = U256::from(0);
    });

    let ref_tx2 = evm.replay_commit()?;

    // Query Alice's balance

    sol! {
        function balanceOf(address account) external view returns (uint256);
    }

    let query = balanceOfCall { account: alice }.abi_encode();

    evm.ctx().modify_tx(|tx| {
        tx.kind = TxKind::Call(address);
        tx.data = query.into();
        tx.nonce += 1;
    });

    let result: ResultAndState = evm.replay()?;
    let Some(foo) = result.result.output() else {
        bail!("no output")
    };
    println!("Alice balance: {:?}\n", foo);

    // Transfer from Alice to bob

    //sol! {
    //    function transfer(address to, uint256 value) external returns (bool);
    //}

    //let encoded = transferCall {
    //    to: bob,
    //    value: U256::from(40),
    //}
    //    .abi_encode();

    Ok(())
}

//-------------------------My random stuff end----------------------------

#[entrypoint::main]
pub fn entry(host: &mut impl Runtime) {
    #[cfg(target_os = "linux")]
    linux_only::dummy();

    host.write_debug("Start random stuff.............................................................................................\n");
    let res = foo();
    host.write_debug(&format!("Result of evm stuff: {:?}\n", res));
    host.write_debug("End random stuff...............................................................................................\n");
    //----------------------------end of my stuff-----------------------------------------------

    // Commenting this loop makes my output (from above) appear twice which is weird
    // So I comment just the debug statements to get rid of the noise
    while let Some(msg) = host.read_input().expect("Want message") {
        let (_, msg) = InboxMessage::<MichelsonUnit>::parse(msg.as_ref())
            .expect("Failed to parse inbox message");
        match msg {
            // When running a rollup node with this kernel through Tezt tests
            // `InfoPerlevel` messages are not identical for each run. This can
            // result in slight changes to the number of ticks used to
            // format them, which causes regression tests to fail.
            InboxMessage::Internal(InternalInboxMessage::InfoPerLevel(_)) => {
                // debug_msg!(host, "Internal(InfoPerLevel)\n")
            }
            msg => {} //debug_msg!(host, "{:#?}\n", msg),
        }
    }

    // Drain the inbox, making the sandbox stop. This command should not be
    // reachable from both the rollup node and the sandbox. It is needed as a
    // temporary workaround for RV-540: Divergence between rollup node and
    // sandbox behaviour.
    while host.read_input().map(|msg| msg.is_some()).unwrap_or(true) {}
}
