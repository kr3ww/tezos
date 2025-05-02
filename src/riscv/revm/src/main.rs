use std::path::Path;
use std::vec;

use alloy_sol_types::{SolCall, sol};
use anyhow::{anyhow, bail};
use revm::{
    context::TxEnv,
    primitives::{Address, Bytes, TxKind, U256, address, hex},
};
use tezos_data_encoding::enc::BinWriter;
use tezos_smart_rollup::inbox::ExternalMessageFrame;
use tezos_smart_rollup::types::SmartRollupAddress;
use tezos_smart_rollup::utils::inbox::file::InboxFile;
use tezos_smart_rollup::utils::inbox::file::Message;

const GLD_CONTRACT_BYTECODE: &str = include_str!("contract.bin");
// This is fragile since it is hardcoded for the GLDToken contract of originator with address 0x1
const CONTRACT_ADDRESS: Address = address!("Bd770416a3345F91E4B34576cb804a576fa48EB1");
const ALICE: Address = address!("647384899878C28EC3F61d100daF4d40471f1852"); // random
const BOB: Address = address!("983267588688C28EC3F61d100daF4d40471f1853"); // random
const MINTER: Address = address!("0000000000000000000000000000000000000001");
const ROLLUP_ADDRESS: &str = "sr1UNDWPUYVeomgG15wn5jSw689EJ4RNnVQa";
//"sr163Lv22CdE8QagCwf48PWDTquk6isQwv57";
const EXTERNAL_FRAME_SIZE: usize = 21;

fn generate_message(tx: TxEnv) -> Message {
    let rollup_addr = SmartRollupAddress::from_b58check(ROLLUP_ADDRESS).unwrap();
    //let bytes = bincode::encode_to_vec(signed_op, BINCODE_CONFIGURATION)?;
    let bytes = bincode::serialize(&tx).unwrap();
    let mut external = Vec::with_capacity(bytes.len() + EXTERNAL_FRAME_SIZE);

    let frame = ExternalMessageFrame::Targetted {
        contents: bytes,
        address: rollup_addr,
    };

    frame.bin_write(&mut external).unwrap();

    Message::External { external }
}
//
/// Generate the inbox for the given rollup address and number of transfers.
fn generate_inbox() -> InboxFile {
    let foo = create_operations()
        .unwrap()
        .into_iter()
        .map(generate_message)
        .collect();

    // Output inbox file
    InboxFile(vec![foo])
}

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

fn main() {
    let inbox_file: &Path = Path::new("inbox.json");
    generate_inbox().save(inbox_file);
    println!("Hello, world!");
}
