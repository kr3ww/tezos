// SPDX-FileCopyrightText: 2024 Trilitech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Contract instant for an ERC-20 contract, for stress-testing transfers.

use anyhow::Result;
use ethers::types::{H160, U256};
use ethers::contract::abigen;
use ethers::types::Bytes;

use crate::client::Client;

abigen!(ERC20, "$EVM_KERNEL_INPUTS/erc20tok.abi");

const ERC20_BYTECODE: Bytes = Bytes::from_static(include_bytes!(concat!(
    env!("EVM_KERNEL_INPUTS"),
    "/erc20tok.bin"
)));

/// Deploy the erc20 contract using the controller's address.
pub async fn deploy_erc20(client: &Client, total_supply: U256) -> Result<H160> {
    let provider = client.provider();

    let contract = ERC20::deploy(provider, total_supply);
    // let constructor = ERC20::abi();
    todo!()
}
