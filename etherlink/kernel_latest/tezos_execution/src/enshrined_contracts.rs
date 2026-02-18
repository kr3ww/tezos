// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use mir::ast::{BinWriter, ByteReprTrait};
use mir::lexer::Prim;
use mir::{
    ast::{Entrypoint, Micheline},
    context::CtxTrait,
};
use primitive_types::U256;
use sha3::{Digest, Keccak256};
use tezos_crypto_rs::hash::ContractKt1Hash;
use tezos_evm_runtime::runtime::Runtime;
use tezos_tezlink::operation_result::TransferError;
use tezosx_interfaces::{CrossCallResult, CrossRuntimeContext, Registry, RuntimeId};

use crate::alias::{get_alias, store_alias};

use crate::mir_ctx::HasHost;

#[derive(Debug, PartialEq)]
pub enum EnshrinedContracts {
    TezosXGateway,
    ERC20Wrapper,
}

/// prefix used to do a first quick check to eliminate most non enshrined contracts
const ENSHRINED_PREFIX: [u8; 6] = [2, 90, 121, 0, 0, 0];
// KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw
const GATEWAY_ADDRESS: &[u8] = &[
    2, 90, 121, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1,
];
// ERC-20 wrapper enshrined contract
const ERC20_WRAPPER_ADDRESS: &[u8] = &[
    2, 90, 121, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2,
];

// Should be as transparent/cheap as possible for none-native contract (the
// direct path)
pub fn from_kt1(kt1: &ContractKt1Hash) -> Option<EnshrinedContracts> {
    let bytes = kt1.to_bytes().ok()?;
    // let's escape early if possible
    if !bytes.starts_with(&ENSHRINED_PREFIX) {
        return None;
    }
    match bytes.as_slice() {
        GATEWAY_ADDRESS => Some(EnshrinedContracts::TezosXGateway),
        ERC20_WRAPPER_ADDRESS => Some(EnshrinedContracts::ERC20Wrapper),
        _ => None,
    }
}

pub fn is_enshrined(kt1: &ContractKt1Hash) -> bool {
    from_kt1(kt1).is_some()
}

fn extract_destination<'a>(value: Micheline<'a>) -> Result<String, TransferError> {
    match value {
        Micheline::String(address) => Ok(address.clone()),
        _ => Err(TransferError::MirAddressUnsupportedError),
    }
}

pub(crate) fn execute_enshrined_contract<'a, Host: Runtime>(
    contract: EnshrinedContracts,
    entrypoint: &Entrypoint,
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    match contract {
        EnshrinedContracts::TezosXGateway => {
            if entrypoint.is_default() {
                let dest = extract_destination(value)?;
                tezosx_transfer_tez(registry, ctx, dest.as_str())?;
                Ok(vec![])
            } else if entrypoint.as_str() == "call" {
                let (dest, method_sig, abi_params) = extract_call_params(value)?;
                tezosx_call_evm(registry, ctx, &dest, &method_sig, &abi_params)
            } else {
                Err(TransferError::GatewayError(format!(
                    "Unknown entrypoint: {entrypoint}"
                )))
            }
        }
        EnshrinedContracts::ERC20Wrapper => {
            erc20_dispatch(entrypoint, value, ctx, registry)
        }
    }
}

/// Extract (destination, method_signature, abi_parameters) from a Micheline
/// Pair(String(destination), Pair(String(method_sig), Bytes(abi_params))).
fn extract_call_params(
    value: Micheline<'_>,
) -> Result<(String, String, Vec<u8>), TransferError> {
    match value {
        Micheline::App(Prim::Pair, args, _) if args.len() == 2 => {
            let dest = match &args[0] {
                Micheline::String(s) => s.clone(),
                _ => {
                    return Err(TransferError::GatewayError(
                        "Expected string destination in call parameters".into(),
                    ))
                }
            };
            match &args[1] {
                Micheline::App(Prim::Pair, inner_args, _) if inner_args.len() == 2 => {
                    let method_sig = match &inner_args[0] {
                        Micheline::String(s) => s.clone(),
                        _ => {
                            return Err(TransferError::GatewayError(
                                "Expected string method signature".into(),
                            ))
                        }
                    };
                    let abi_params = match &inner_args[1] {
                        Micheline::Bytes(b) => b.clone(),
                        _ => {
                            return Err(TransferError::GatewayError(
                                "Expected bytes for ABI parameters".into(),
                            ))
                        }
                    };
                    Ok((dest, method_sig, abi_params))
                }
                _ => Err(TransferError::GatewayError(
                    "Expected Pair(string, bytes) for method signature and parameters"
                        .into(),
                )),
            }
        }
        _ => Err(TransferError::GatewayError(
            "Expected Pair(string, Pair(string, bytes)) for call parameters".into(),
        )),
    }
}

/// Compute the 4-byte Keccak256 function selector from a method signature.
fn compute_selector(method_signature: &str) -> [u8; 4] {
    let hash = Keccak256::digest(method_signature.as_bytes());
    [hash[0], hash[1], hash[2], hash[3]]
}

fn tezosx_call_evm<'a, Host: Runtime>(
    registry: &impl Registry,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    dest: &str,
    method_signature: &str,
    abi_params: &[u8],
) -> Result<Vec<u8>, TransferError> {
    let source = ctx.sender();
    let amount = ctx.amount();
    let block_number = ctx.level();
    let timestamp = ctx.now();
    let host = ctx.host();

    if amount < 0 {
        return Err(TransferError::GatewayError("Negative amount".into()));
    }

    let context = CrossRuntimeContext {
        gas_limit: u64::MAX,
        timestamp: bigint_to_u256(&timestamp)?,
        block_number: biguint_to_u256(block_number)?,
    };

    let alias = match get_alias(host, &source, RuntimeId::Ethereum)? {
        Some(alias) => alias,
        None => {
            let source_b58 = source.to_base58_check();
            let alias = registry
                .generate_alias(
                    host,
                    source_b58.as_bytes(),
                    RuntimeId::Ethereum,
                    context.clone(),
                )
                .map_err(|e| TransferError::GatewayError(e.to_string()))?;
            store_alias(host, &source, RuntimeId::Ethereum, &alias)?;
            alias
        }
    };
    let destination_contract = registry
        .address_from_string(dest, RuntimeId::Ethereum)
        .map_err(|e| TransferError::GatewayError(e.to_string()))?;

    // Build EVM calldata: 4-byte selector + ABI-encoded parameters
    let selector = compute_selector(method_signature);
    let mut calldata = Vec::with_capacity(4 + abi_params.len());
    calldata.extend_from_slice(&selector);
    calldata.extend_from_slice(abi_params);

    let result = registry
        .bridge(
            host,
            RuntimeId::Ethereum,
            &destination_contract,
            &alias,
            U256::from(amount as u64),
            &calldata,
            context,
        )
        .map_err(|e| TransferError::GatewayError(e.to_string()))?;
    match result {
        CrossCallResult::Success(data) => Ok(data),
        CrossCallResult::Revert(data) => Err(TransferError::GatewayError(format!(
            "Cross-runtime call reverted: {}",
            hex::encode(&data)
        ))),
        CrossCallResult::Halt(data) => Err(TransferError::GatewayError(format!(
            "Cross-runtime call halted: {}",
            hex::encode(&data)
        ))),
    }
}

fn bigint_to_u256(value: &num_bigint::BigInt) -> Result<U256, TransferError> {
    let (_, bytes) = value.to_bytes_le();
    if bytes.len() > 32 {
        return Err(TransferError::GatewayError(
            "Failed to convert to U256".into(),
        ));
    }
    Ok(U256::from_little_endian(&bytes))
}

fn biguint_to_u256(value: num_bigint::BigUint) -> Result<U256, TransferError> {
    let bytes = value.to_bytes_le();
    if bytes.len() > 32 {
        return Err(TransferError::GatewayError(
            "Failed to convert to U256".into(),
        ));
    }
    Ok(U256::from_little_endian(&bytes))
}

fn tezosx_transfer_tez<'a, Host: Runtime>(
    registry: &impl Registry,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    dest: &str,
) -> Result<(), TransferError> {
    let source = ctx.sender();
    let amount = ctx.amount();
    let block_number = ctx.level();

    let timestamp = ctx.now();
    let host = ctx.host();

    if amount < 0 {
        return Err(TransferError::GatewayError("Negative amount".into()));
    }

    let context = CrossRuntimeContext {
        gas_limit: u64::MAX, // TODO: L2-869 this should have a proper bound
        timestamp: bigint_to_u256(&timestamp)?,
        block_number: biguint_to_u256(block_number)?,
    };

    // the sender has been debited before the execution of the contract
    let alias = match get_alias(host, &source, RuntimeId::Ethereum)? {
        Some(alias) => alias,
        None => {
            let source_b58 = source.to_base58_check();
            let alias = registry
                .generate_alias(
                    host,
                    source_b58.as_bytes(),
                    RuntimeId::Ethereum,
                    context.clone(),
                )
                .map_err(|e| TransferError::GatewayError(e.to_string()))?;
            store_alias(host, &source, RuntimeId::Ethereum, &alias)?;
            alias
        }
    };
    let destination_contract = registry
        .address_from_string(dest, RuntimeId::Ethereum)
        .map_err(|e| TransferError::GatewayError(e.to_string()))?;
    let result = registry
        .bridge(
            host,
            RuntimeId::Ethereum,
            &destination_contract,
            &alias,
            U256::from(amount as u64),
            &[0u8; 0],
            context,
        )
        .map_err(|e| TransferError::GatewayError(e.to_string()))?;
    match result {
        CrossCallResult::Success(_) => Ok(()),
        CrossCallResult::Revert(data) => Err(TransferError::GatewayError(format!(
            "Cross-runtime call reverted: {}",
            hex::encode(&data)
        ))),
        CrossCallResult::Halt(data) => Err(TransferError::GatewayError(format!(
            "Cross-runtime call halted: {}",
            hex::encode(&data)
        ))),
    }
}

// --- ERC-20 wrapper helpers ---

/// Extract Pair(String(contract_addr), rest) from Micheline.
fn extract_erc20_contract_and_value<'a>(
    value: Micheline<'a>,
) -> Result<(String, Micheline<'a>), TransferError> {
    match value {
        Micheline::App(Prim::Pair, args, _) if args.len() == 2 => {
            let contract_addr = match &args[0] {
                Micheline::String(s) => s.clone(),
                _ => {
                    return Err(TransferError::GatewayError(
                        "Expected string for EVM contract address".into(),
                    ))
                }
            };
            Ok((contract_addr, args[1].clone()))
        }
        _ => Err(TransferError::GatewayError(
            "Expected Pair(string, ...) for ERC-20 call".into(),
        )),
    }
}

/// Extract a 20-byte EVM address from a Micheline Bytes value.
fn extract_evm_address(value: &Micheline<'_>) -> Result<[u8; 20], TransferError> {
    match value {
        Micheline::Bytes(b) if b.len() == 20 => {
            let mut addr = [0u8; 20];
            addr.copy_from_slice(b);
            Ok(addr)
        }
        _ => Err(TransferError::GatewayError(
            "Expected 20-byte EVM address".into(),
        )),
    }
}

/// Extract a BigInt from a Micheline Int value.
fn extract_bigint(value: &Micheline<'_>) -> Result<num_bigint::BigInt, TransferError> {
    match value {
        Micheline::Int(n) => Ok(n.clone()),
        _ => Err(TransferError::GatewayError("Expected integer value".into())),
    }
}

/// ABI-encode a 20-byte EVM address as a left-padded 32-byte word.
fn abi_encode_address(addr: &[u8; 20]) -> [u8; 32] {
    let mut result = [0u8; 32];
    result[12..32].copy_from_slice(addr);
    result
}

/// ABI-encode a BigInt as a 32-byte big-endian uint256.
fn abi_encode_uint256(value: &num_bigint::BigInt) -> Result<[u8; 32], TransferError> {
    let (sign, bytes_be) = value.to_bytes_be();
    if matches!(sign, num_bigint::Sign::Minus) {
        return Err(TransferError::GatewayError(
            "Negative amount in ERC-20 call".into(),
        ));
    }
    if bytes_be.len() > 32 {
        return Err(TransferError::GatewayError("Amount exceeds uint256".into()));
    }
    let mut result = [0u8; 32];
    result[32 - bytes_be.len()..].copy_from_slice(&bytes_be);
    Ok(result)
}

/// Dispatch an ERC-20 wrapper entrypoint call.
fn erc20_dispatch<'a, Host: Runtime>(
    entrypoint: &Entrypoint,
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    match entrypoint.as_str() {
        "transfer" => erc20_transfer(value, ctx, registry),
        "transfer_from" => erc20_transfer_from(value, ctx, registry),
        "approve" => erc20_approve(value, ctx, registry),
        "balance_of" => erc20_balance_of(value, ctx, registry),
        "allowance" => erc20_allowance(value, ctx, registry),
        "total_supply" => erc20_total_supply(value, ctx, registry),
        _ => Err(TransferError::GatewayError(format!(
            "Unknown ERC-20 entrypoint: {entrypoint}"
        ))),
    }
}

/// ERC-20 transfer(address,uint256)
/// Micheline: Pair(String(contract), Pair(Bytes(to), Int(amount)))
fn erc20_transfer<'a, Host: Runtime>(
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    let (contract_addr, inner) = extract_erc20_contract_and_value(value)?;
    match inner {
        Micheline::App(Prim::Pair, args, _) if args.len() == 2 => {
            let to = extract_evm_address(&args[0])?;
            let amount = extract_bigint(&args[1])?;
            let mut abi_params = Vec::with_capacity(64);
            abi_params.extend_from_slice(&abi_encode_address(&to));
            abi_params.extend_from_slice(&abi_encode_uint256(&amount)?);
            tezosx_call_evm(
                registry,
                ctx,
                &contract_addr,
                "transfer(address,uint256)",
                &abi_params,
            )
        }
        _ => Err(TransferError::GatewayError(
            "Expected Pair(bytes, int) for ERC-20 transfer".into(),
        )),
    }
}

/// ERC-20 transferFrom(address,address,uint256)
/// Micheline: Pair(String(contract), Pair(Bytes(from), Pair(Bytes(to), Int(amount))))
fn erc20_transfer_from<'a, Host: Runtime>(
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    let (contract_addr, inner) = extract_erc20_contract_and_value(value)?;
    match inner {
        Micheline::App(Prim::Pair, args, _) if args.len() == 2 => {
            let from = extract_evm_address(&args[0])?;
            match &args[1] {
                Micheline::App(Prim::Pair, inner_args, _) if inner_args.len() == 2 => {
                    let to = extract_evm_address(&inner_args[0])?;
                    let amount = extract_bigint(&inner_args[1])?;
                    let mut abi_params = Vec::with_capacity(96);
                    abi_params.extend_from_slice(&abi_encode_address(&from));
                    abi_params.extend_from_slice(&abi_encode_address(&to));
                    abi_params.extend_from_slice(&abi_encode_uint256(&amount)?);
                    tezosx_call_evm(
                        registry,
                        ctx,
                        &contract_addr,
                        "transferFrom(address,address,uint256)",
                        &abi_params,
                    )
                }
                _ => Err(TransferError::GatewayError(
                    "Expected Pair(bytes, int) for ERC-20 transferFrom".into(),
                )),
            }
        }
        _ => Err(TransferError::GatewayError(
            "Expected Pair(bytes, Pair(bytes, int)) for ERC-20 transferFrom".into(),
        )),
    }
}

/// ERC-20 approve(address,uint256)
/// Micheline: Pair(String(contract), Pair(Bytes(spender), Int(amount)))
fn erc20_approve<'a, Host: Runtime>(
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    let (contract_addr, inner) = extract_erc20_contract_and_value(value)?;
    match inner {
        Micheline::App(Prim::Pair, args, _) if args.len() == 2 => {
            let spender = extract_evm_address(&args[0])?;
            let amount = extract_bigint(&args[1])?;
            let mut abi_params = Vec::with_capacity(64);
            abi_params.extend_from_slice(&abi_encode_address(&spender));
            abi_params.extend_from_slice(&abi_encode_uint256(&amount)?);
            tezosx_call_evm(
                registry,
                ctx,
                &contract_addr,
                "approve(address,uint256)",
                &abi_params,
            )
        }
        _ => Err(TransferError::GatewayError(
            "Expected Pair(bytes, int) for ERC-20 approve".into(),
        )),
    }
}

/// ERC-20 balanceOf(address)
/// Micheline: Pair(String(contract), Bytes(account))
fn erc20_balance_of<'a, Host: Runtime>(
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    let (contract_addr, inner) = extract_erc20_contract_and_value(value)?;
    let account = extract_evm_address(&inner)?;
    let abi_params = abi_encode_address(&account);
    tezosx_call_evm(
        registry,
        ctx,
        &contract_addr,
        "balanceOf(address)",
        &abi_params,
    )
}

/// ERC-20 allowance(address,address)
/// Micheline: Pair(String(contract), Pair(Bytes(owner), Bytes(spender)))
fn erc20_allowance<'a, Host: Runtime>(
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    let (contract_addr, inner) = extract_erc20_contract_and_value(value)?;
    match inner {
        Micheline::App(Prim::Pair, args, _) if args.len() == 2 => {
            let owner = extract_evm_address(&args[0])?;
            let spender = extract_evm_address(&args[1])?;
            let mut abi_params = Vec::with_capacity(64);
            abi_params.extend_from_slice(&abi_encode_address(&owner));
            abi_params.extend_from_slice(&abi_encode_address(&spender));
            tezosx_call_evm(
                registry,
                ctx,
                &contract_addr,
                "allowance(address,address)",
                &abi_params,
            )
        }
        _ => Err(TransferError::GatewayError(
            "Expected Pair(bytes, bytes) for ERC-20 allowance".into(),
        )),
    }
}

/// ERC-20 totalSupply()
/// Micheline: String(contract)
fn erc20_total_supply<'a, Host: Runtime>(
    value: Micheline<'a>,
    ctx: &mut (impl CtxTrait<'a> + HasHost<Host>),
    registry: &impl Registry,
) -> Result<Vec<u8>, TransferError> {
    let contract_addr = match value {
        Micheline::String(s) => s,
        _ => {
            return Err(TransferError::GatewayError(
                "Expected string for ERC-20 totalSupply".into(),
            ))
        }
    };
    tezosx_call_evm(registry, ctx, &contract_addr, "totalSupply()", &[])
}

pub(crate) fn get_enshrined_contract_entrypoint(
    _contract: EnshrinedContracts,
) -> Option<std::collections::HashMap<Entrypoint, mir::ast::Type>> {
    // TODO L2-819
    None
}

#[cfg(test)]
mod tests {
    use mir::ast::AddressHash;
    use primitive_types::U256;
    use tezos_crypto_rs::hash::{ContractKt1Hash, HashTrait};
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezosx_interfaces::RuntimeId;

    use crate::enshrined_contracts::*;
    use crate::mir_ctx::mock::MockCtx;
    use crate::test_utils::MockRegistry;

    const GATEWAY_KT1: &str = "KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw";

    #[test]
    fn test_gateway() {
        let contract = ContractKt1Hash::try_from_bytes(GATEWAY_ADDRESS).unwrap();
        assert![is_enshrined(&contract)];
        assert![contract.to_base58_check().as_str() == GATEWAY_KT1];
        assert![from_kt1(&contract) == Some(EnshrinedContracts::TezosXGateway)];
    }

    #[test]
    fn test_compute_selector() {
        // keccak256("transfer(address,uint256)") starts with 0xa9059cbb
        let selector = compute_selector("transfer(address,uint256)");
        assert_eq!(selector, [0xa9, 0x05, 0x9c, 0xbb]);
    }

    #[test]
    fn test_tezosx_call_evm_passes_calldata() {
        let mut host = MockKernelHost::default();
        let generated_alias = vec![0x01, 0x02, 0x03, 0x04];
        let registry = MockRegistry::new(generated_alias.clone());

        let source = AddressHash::from_bytes(&[
            0x00, 0x00, 0x6b, 0x82, 0x19, 0x8e, 0xb6, 0x4a, 0x5f, 0x10, 0x19, 0x24, 0x42,
            0x40, 0xe0, 0x7c, 0xb2, 0x85, 0x22, 0x76, 0xa0, 0x05,
        ])
        .unwrap();
        let dest = "0x1234567890123456789012345678901234567890";
        let method_sig = "transfer(address,uint256)";
        let abi_params = vec![0xAA, 0xBB, 0xCC, 0xDD];
        let amount = 500i64;

        let mut ctx = MockCtx::new(&mut host, source, amount);
        let result = tezosx_call_evm(&registry, &mut ctx, dest, method_sig, &abi_params);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        assert_eq!(bridge_calls.len(), 1);
        assert_eq!(bridge_calls[0].0, RuntimeId::Ethereum);

        // Verify calldata = 4-byte selector + abi_params
        let expected_selector = compute_selector(method_sig);
        let mut expected_calldata = expected_selector.to_vec();
        expected_calldata.extend_from_slice(&abi_params);
        assert_eq!(bridge_calls[0].4, expected_calldata);
    }

    #[test]
    fn test_tezosx_transfer_creates_alias_when_absent() {
        let mut host = MockKernelHost::default();
        let generated_alias = vec![0x01, 0x02, 0x03, 0x04];
        let registry = MockRegistry::new(generated_alias.clone());

        // tz1VSUr8wwNhLAzempoch5d6hLRiTh8Cjcjb as AddressHash
        let source = AddressHash::from_bytes(&[
            0x00, 0x00, 0x6b, 0x82, 0x19, 0x8e, 0xb6, 0x4a, 0x5f, 0x10, 0x19, 0x24, 0x42,
            0x40, 0xe0, 0x7c, 0xb2, 0x85, 0x22, 0x76, 0xa0, 0x05,
        ])
        .unwrap();
        let dest = "0x1234567890123456789012345678901234567890";
        let amount = 1000i64;

        let mut ctx = MockCtx::new(&mut host, source, amount);
        let result = tezosx_transfer_tez(&registry, &mut ctx, dest);
        assert!(result.is_ok());

        // Verify generate_alias was called
        let alias_calls = registry.generate_alias_calls.borrow();
        assert_eq!(alias_calls.len(), 1);
        assert_eq!(alias_calls[0].1, RuntimeId::Ethereum);

        // Verify bridge was called with correct parameters
        let bridge_calls = registry.bridge_calls.borrow();
        assert_eq!(bridge_calls.len(), 1);
        assert_eq!(bridge_calls[0].0, RuntimeId::Ethereum);
        assert_eq!(bridge_calls[0].1, dest.as_bytes().to_vec());
        assert_eq!(bridge_calls[0].2, generated_alias);
        assert_eq!(bridge_calls[0].3, U256::from(1000));
    }

    #[test]
    fn test_tezosx_transfer_reuses_existing_alias() {
        let mut host = MockKernelHost::default();
        let generated_alias = vec![0x01, 0x02, 0x03, 0x04];
        let registry = MockRegistry::new(generated_alias.clone());

        let source = AddressHash::from_bytes(&[
            0x00, 0x00, 0x6b, 0x82, 0x19, 0x8e, 0xb6, 0x4a, 0x5f, 0x10, 0x19, 0x24, 0x42,
            0x40, 0xe0, 0x7c, 0xb2, 0x85, 0x22, 0x76, 0xa0, 0x05,
        ])
        .unwrap();
        let dest = "0x1234567890123456789012345678901234567890";
        let amount = 1000i64;

        let mut ctx = MockCtx::new(&mut host, source, amount);

        // First transfer creates alias
        let result1 = tezosx_transfer_tez(&registry, &mut ctx, dest);
        assert!(result1.is_ok());

        // Second transfer should reuse alias
        let result2 = tezosx_transfer_tez(&registry, &mut ctx, dest);
        assert!(result2.is_ok());

        // generate_alias should only have been called once
        let alias_calls = registry.generate_alias_calls.borrow();
        assert_eq!(alias_calls.len(), 1);

        // bridge should have been called twice
        let bridge_calls = registry.bridge_calls.borrow();
        assert_eq!(bridge_calls.len(), 2);
    }

    // --- ERC-20 wrapper tests ---

    use mir::ast::{Annotations, Micheline};
    use mir::lexer::Prim;
    use num_bigint::BigInt;
    use typed_arena::Arena;

    #[test]
    fn test_erc20_wrapper_address() {
        let contract = ContractKt1Hash::try_from_bytes(ERC20_WRAPPER_ADDRESS).unwrap();
        println!("ERC-20 wrapper KT1: {}", contract.to_base58_check());
        assert!(is_enshrined(&contract));
        assert_eq!(from_kt1(&contract), Some(EnshrinedContracts::ERC20Wrapper));
    }

    #[test]
    fn test_abi_encode_address() {
        let addr = [0x11u8; 20];
        let encoded = abi_encode_address(&addr);
        // First 12 bytes should be zero (left-padding)
        assert_eq!(&encoded[..12], &[0u8; 12]);
        // Last 20 bytes should be the address
        assert_eq!(&encoded[12..], &[0x11u8; 20]);
    }

    #[test]
    fn test_abi_encode_uint256_zero() {
        let value = BigInt::from(0);
        let encoded = abi_encode_uint256(&value).unwrap();
        assert_eq!(encoded, [0u8; 32]);
    }

    #[test]
    fn test_abi_encode_uint256_small() {
        let value = BigInt::from(42);
        let encoded = abi_encode_uint256(&value).unwrap();
        assert_eq!(encoded[31], 42);
        assert_eq!(&encoded[..31], &[0u8; 31]);
    }

    #[test]
    fn test_abi_encode_uint256_large() {
        // 256 = 0x100
        let value = BigInt::from(256);
        let encoded = abi_encode_uint256(&value).unwrap();
        assert_eq!(encoded[30], 1);
        assert_eq!(encoded[31], 0);
        assert_eq!(&encoded[..30], &[0u8; 30]);
    }

    #[test]
    fn test_abi_encode_uint256_negative_fails() {
        let value = BigInt::from(-1);
        assert!(abi_encode_uint256(&value).is_err());
    }

    fn make_source() -> AddressHash {
        AddressHash::from_bytes(&[
            0x00, 0x00, 0x6b, 0x82, 0x19, 0x8e, 0xb6, 0x4a, 0x5f, 0x10, 0x19, 0x24, 0x42,
            0x40, 0xe0, 0x7c, 0xb2, 0x85, 0x22, 0x76, 0xa0, 0x05,
        ])
        .unwrap()
    }

    #[test]
    fn test_erc20_transfer_dispatch() {
        let arena: Arena<Micheline<'_>> = Arena::new();
        let mut host = MockKernelHost::default();
        let registry = MockRegistry::new(vec![0x01, 0x02, 0x03, 0x04]);

        let to_addr: Vec<u8> = vec![0xAA; 20];
        let amount = BigInt::from(1000);
        let contract = "0xTokenContract";

        // Pair(String(contract), Pair(Bytes(to), Int(amount)))
        let inner_args = arena.alloc_extend([
            Micheline::Bytes(to_addr.clone()),
            Micheline::Int(amount.clone()),
        ]);
        let inner = Micheline::App(Prim::Pair, inner_args, Annotations::new());
        let outer_args =
            arena.alloc_extend([Micheline::String(contract.to_string()), inner]);
        let value = Micheline::App(Prim::Pair, outer_args, Annotations::new());

        let mut ctx = MockCtx::new(&mut host, make_source(), 0);
        let result = erc20_transfer(value, &mut ctx, &registry);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        assert_eq!(bridge_calls.len(), 1);
        assert_eq!(bridge_calls[0].0, RuntimeId::Ethereum);

        // Verify calldata: selector + abi_encode(to) + abi_encode(amount)
        let calldata = &bridge_calls[0].4;
        let expected_selector = compute_selector("transfer(address,uint256)");
        assert_eq!(&calldata[..4], &expected_selector);
        // to address: 12 zero bytes + 20 bytes of 0xAA
        assert_eq!(&calldata[4..16], &[0u8; 12]);
        assert_eq!(&calldata[16..36], &[0xAA; 20]);
        // amount: 31 zero bytes + 0xe8 (1000 = 0x03e8)
        assert_eq!(&calldata[36..68], &abi_encode_uint256(&amount).unwrap());
    }

    #[test]
    fn test_erc20_approve_dispatch() {
        let arena: Arena<Micheline<'_>> = Arena::new();
        let mut host = MockKernelHost::default();
        let registry = MockRegistry::new(vec![0x01, 0x02, 0x03, 0x04]);

        let spender: Vec<u8> = vec![0xBB; 20];
        let amount = BigInt::from(500);
        let contract = "0xTokenContract";

        let inner_args = arena.alloc_extend([
            Micheline::Bytes(spender.clone()),
            Micheline::Int(amount.clone()),
        ]);
        let inner = Micheline::App(Prim::Pair, inner_args, Annotations::new());
        let outer_args =
            arena.alloc_extend([Micheline::String(contract.to_string()), inner]);
        let value = Micheline::App(Prim::Pair, outer_args, Annotations::new());

        let mut ctx = MockCtx::new(&mut host, make_source(), 0);
        let result = erc20_approve(value, &mut ctx, &registry);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        let calldata = &bridge_calls[0].4;
        let expected_selector = compute_selector("approve(address,uint256)");
        assert_eq!(&calldata[..4], &expected_selector);
    }

    #[test]
    fn test_erc20_balance_of_dispatch() {
        let arena: Arena<Micheline<'_>> = Arena::new();
        let mut host = MockKernelHost::default();
        let registry = MockRegistry::new(vec![0x01, 0x02, 0x03, 0x04]);

        let account: Vec<u8> = vec![0xCC; 20];
        let contract = "0xTokenContract";

        // Pair(String(contract), Bytes(account))
        let args = arena.alloc_extend([
            Micheline::String(contract.to_string()),
            Micheline::Bytes(account.clone()),
        ]);
        let value = Micheline::App(Prim::Pair, args, Annotations::new());

        let mut ctx = MockCtx::new(&mut host, make_source(), 0);
        let result = erc20_balance_of(value, &mut ctx, &registry);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        let calldata = &bridge_calls[0].4;
        let expected_selector = compute_selector("balanceOf(address)");
        assert_eq!(&calldata[..4], &expected_selector);
        assert_eq!(&calldata[4..16], &[0u8; 12]);
        assert_eq!(&calldata[16..36], &[0xCC; 20]);
    }

    #[test]
    fn test_erc20_total_supply_dispatch() {
        let mut host = MockKernelHost::default();
        let registry = MockRegistry::new(vec![0x01, 0x02, 0x03, 0x04]);

        let contract = "0xTokenContract";
        let value = Micheline::String(contract.to_string());

        let mut ctx = MockCtx::new(&mut host, make_source(), 0);
        let result = erc20_total_supply(value, &mut ctx, &registry);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        let calldata = &bridge_calls[0].4;
        let expected_selector = compute_selector("totalSupply()");
        assert_eq!(&calldata[..4], &expected_selector);
        assert_eq!(calldata.len(), 4); // no params
    }

    #[test]
    fn test_erc20_transfer_from_dispatch() {
        let arena: Arena<Micheline<'_>> = Arena::new();
        let mut host = MockKernelHost::default();
        let registry = MockRegistry::new(vec![0x01, 0x02, 0x03, 0x04]);

        let from_addr: Vec<u8> = vec![0xAA; 20];
        let to_addr: Vec<u8> = vec![0xBB; 20];
        let amount = BigInt::from(100);
        let contract = "0xTokenContract";

        // Pair(String, Pair(Bytes(from), Pair(Bytes(to), Int(amount))))
        let innermost_args = arena.alloc_extend([
            Micheline::Bytes(to_addr.clone()),
            Micheline::Int(amount.clone()),
        ]);
        let innermost = Micheline::App(Prim::Pair, innermost_args, Annotations::new());
        let inner_args =
            arena.alloc_extend([Micheline::Bytes(from_addr.clone()), innermost]);
        let inner = Micheline::App(Prim::Pair, inner_args, Annotations::new());
        let outer_args =
            arena.alloc_extend([Micheline::String(contract.to_string()), inner]);
        let value = Micheline::App(Prim::Pair, outer_args, Annotations::new());

        let mut ctx = MockCtx::new(&mut host, make_source(), 0);
        let result = erc20_transfer_from(value, &mut ctx, &registry);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        let calldata = &bridge_calls[0].4;
        let expected_selector = compute_selector("transferFrom(address,address,uint256)");
        assert_eq!(&calldata[..4], &expected_selector);
        // from address
        assert_eq!(&calldata[4..16], &[0u8; 12]);
        assert_eq!(&calldata[16..36], &[0xAA; 20]);
        // to address
        assert_eq!(&calldata[36..48], &[0u8; 12]);
        assert_eq!(&calldata[48..68], &[0xBB; 20]);
        // amount
        assert_eq!(&calldata[68..100], &abi_encode_uint256(&amount).unwrap());
    }

    #[test]
    fn test_erc20_allowance_dispatch() {
        let arena: Arena<Micheline<'_>> = Arena::new();
        let mut host = MockKernelHost::default();
        let registry = MockRegistry::new(vec![0x01, 0x02, 0x03, 0x04]);

        let owner: Vec<u8> = vec![0xAA; 20];
        let spender: Vec<u8> = vec![0xBB; 20];
        let contract = "0xTokenContract";

        // Pair(String, Pair(Bytes(owner), Bytes(spender)))
        let inner_args = arena.alloc_extend([
            Micheline::Bytes(owner.clone()),
            Micheline::Bytes(spender.clone()),
        ]);
        let inner = Micheline::App(Prim::Pair, inner_args, Annotations::new());
        let outer_args =
            arena.alloc_extend([Micheline::String(contract.to_string()), inner]);
        let value = Micheline::App(Prim::Pair, outer_args, Annotations::new());

        let mut ctx = MockCtx::new(&mut host, make_source(), 0);
        let result = erc20_allowance(value, &mut ctx, &registry);
        assert!(result.is_ok());

        let bridge_calls = registry.bridge_calls.borrow();
        let calldata = &bridge_calls[0].4;
        let expected_selector = compute_selector("allowance(address,address)");
        assert_eq!(&calldata[..4], &expected_selector);
        // owner
        assert_eq!(&calldata[16..36], &[0xAA; 20]);
        // spender
        assert_eq!(&calldata[48..68], &[0xBB; 20]);
    }
}
