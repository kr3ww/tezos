// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025-2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use revm::primitives::{Address, FixedBytes};

pub struct PredeployedContract {
    pub code: &'static [u8],
    pub code_hash: FixedBytes<32>,
}

pub(crate) const XTZ_BRIDGE_SOL_CONTRACT: PredeployedContract = PredeployedContract {
    code: include_bytes!("../../contracts/predeployed/xtz_bridge.bin"),
    code_hash: FixedBytes::new([
        0x0f, 0x7f, 0xf8, 0x19, 0x62, 0x44, 0xfb, 0xa3, 0xd3, 0xe3, 0xaf, 0xf7, 0x9a,
        0xe4, 0xb1, 0xc6, 0x6a, 0x4b, 0x6d, 0xd6, 0x20, 0x0f, 0xbf, 0x00, 0xf1, 0x7f,
        0x0b, 0x57, 0x44, 0xd5, 0x2a, 0xcf,
    ]),
};

pub(crate) const FA_BRIDGE_SOL_CONTRACT: PredeployedContract = PredeployedContract {
    code: include_bytes!("../../contracts/predeployed/fa_bridge.bin"),
    code_hash: FixedBytes::new([
        0xec, 0x80, 0x8f, 0x56, 0xc8, 0xec, 0xb8, 0xb6, 0x6c, 0x0f, 0x11, 0x88, 0xe2,
        0xa3, 0xb3, 0x39, 0x56, 0xd2, 0x13, 0xe4, 0xa5, 0x35, 0xbe, 0xbd, 0x4b, 0x19,
        0x2d, 0xd6, 0xb5, 0x90, 0x47, 0xc9,
    ]),
};

pub(crate) const INTERNAL_FORWARDER_SOL_CONTRACT: PredeployedContract =
    PredeployedContract {
        code: include_bytes!("../../contracts/predeployed/internal_forwarder.bin"),
        code_hash: FixedBytes::new([
            0x3d, 0x50, 0xa3, 0x68, 0xf2, 0xe3, 0x17, 0x13, 0xd6, 0x7b, 0x87, 0xf2, 0x24,
            0x43, 0xbd, 0x99, 0x7b, 0x3d, 0x0c, 0x98, 0x52, 0xad, 0xc4, 0x5a, 0xc1, 0xe1,
            0xc6, 0xee, 0x23, 0x95, 0x03, 0xfc,
        ]),
    };

pub const ALWAYS_REVERT_SOL_CONTRACT: PredeployedContract = PredeployedContract {
    code: include_bytes!("../../contracts/predeployed/always_revert.bin"),
    code_hash: FixedBytes::new([
        0xdc, 0x27, 0x8f, 0x37, 0x0e, 0x1a, 0xd6, 0x65, 0x24, 0x70, 0x67, 0x16, 0x17,
        0x2b, 0x9a, 0x8a, 0x4c, 0xec, 0x0d, 0xb9, 0xff, 0xea, 0xc2, 0xe6, 0x12, 0x3b,
        0xbd, 0xc4, 0x8d, 0x74, 0x78, 0x1f,
    ]),
};

/// AliasForwarder contract bytecode (constructor expects ABI-encoded native address string)
/// This contract stores the native address and forwards any received funds to the
/// RuntimeGateway precompile at 0xff00...0007
pub const ALIAS_FORWARDER_CONTRACT: &str = "0x608060405234801561000f575f5ffd5b5060405161059238038061059283398101604081905261002e91610054565b5f6100398282610188565b5050610242565b634e487b7160e01b5f52604160045260245ffd5b5f60208284031215610064575f5ffd5b81516001600160401b03811115610079575f5ffd5b8201601f81018413610089575f5ffd5b80516001600160401b038111156100a2576100a2610040565b604051601f8201601f19908116603f011681016001600160401b03811182821017156100d0576100d0610040565b6040528181528282016020018610156100e7575f5ffd5b8160208401602083015e5f91810160200191909152949350505050565b600181811c9082168061011857607f821691505b60208210810361013657634e487b7160e01b5f52602260045260245ffd5b50919050565b601f82111561018357805f5260205f20601f840160051c810160208510156101615750805b601f840160051c820191505b81811015610180575f815560010161016d565b50505b505050565b81516001600160401b038111156101a1576101a1610040565b6101b5816101af8454610104565b8461013c565b6020601f8211600181146101e7575f83156101d05750848201515b5f19600385901b1c1916600184901b178455610180565b5f84815260208120601f198516915b8281101561021657878501518255602094850194600190920191016101f6565b508482101561023357868401515f19600387901b60f8161c191681555b50505050600190811b01905550565b6103438061024f5f395ff3fe60806040526004361061002c575f3560e01c80632e47633714610043578063803b1ec51461006d5761003b565b3661003b5761003961009f565b005b61003961009f565b34801561004e575f5ffd5b5061005761013d565b60405161006491906101c8565b60405180910390f35b348015610078575f5ffd5b50610087600760ff60981b0181565b6040516001600160a01b039091168152602001610064565b34801561013a5760405163a0258d0b60e01b8152600760ff60981b019063a0258d0b9083906100d2905f906004016102d3565b5f604051808303818588803b1580156100e9575f5ffd5b505af11580156100fb573d5f5f3e3d5ffd5b50505050507f6056e4b67a875e88fea78aa81a94c37d06242e7b7d71d02fb18f8e1b9c0ac97c5f826040516101319291906102ec565b60405180910390a15b50565b5f8054610149906101fd565b80601f0160208091040260200160405190810160405280929190818152602001828054610175906101fd565b80156101c05780601f10610197576101008083540402835291602001916101c0565b820191905f5260205f20905b8154815290600101906020018083116101a357829003601f168201915b505050505081565b602081525f82518060208401528060208501604085015e5f604082850101526040601f19601f83011684010191505092915050565b600181811c9082168061021157607f821691505b60208210810361022f57634e487b7160e01b5f52602260045260245ffd5b50919050565b80545f90600181811c9082168061024d57607f821691505b60208210810361026b57634e487b7160e01b5f52602260045260245ffd5b81865260208601818015610286576001811461029c576102c8565b60ff198516825283151560051b820195506102c8565b5f878152602090205f5b858110156102c2578154848201526001909101906020016102a6565b83019650505b505050505092915050565b602081525f6102e56020830184610235565b9392505050565b604081525f6102fe6040830185610235565b9050826020830152939250505056fea2646970667358221220837d18b1ab7e1ad22ae6d61ef4443bb7816e31b877b990735fda3a0fa6f3d34b64736f6c634300081e0033";

pub const SYSTEM_SOL_ADDR: Address = Address::ZERO;

pub const XTZ_BRIDGE_SOL_ADDR: Address = Address(FixedBytes::new([
    0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x01,
]));

pub const FA_BRIDGE_SOL_ADDR: Address = Address(FixedBytes::new([
    0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x02,
]));

pub const FEED_DEPOSIT_ADDR: Address = Address(FixedBytes::new([
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0xFE, 0xED,
]));

pub(crate) const SEND_OUTBOX_MESSAGE_PRECOMPILE_ADDRESS: Address =
    Address(FixedBytes::new([
        0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03,
    ]));

pub(crate) const TABLE_PRECOMPILE_ADDRESS: Address = Address(FixedBytes::new([
    0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x04,
]));

pub(crate) const GLOBAL_COUNTER_PRECOMPILE_ADDRESS: Address = Address(FixedBytes::new([
    0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x05,
]));

pub(crate) const CHANGE_SEQUENCER_KEY_PRECOMPILE_ADDRESS: Address =
    Address(FixedBytes::new([
        0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x06,
    ]));

pub(crate) const RUNTIME_GATEWAY_PRECOMPILE_ADDRESS: Address =
    Address(FixedBytes::new([
        0xff, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x07,
    ]));

#[cfg(test)]
pub(crate) const PRECOMPILE_BURN_ADDRESS: Address = Address(FixedBytes::new([
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0xde, 0xad,
]));

pub(crate) const CUSTOMS: [Address; 7] = [
    XTZ_BRIDGE_SOL_ADDR,
    FA_BRIDGE_SOL_ADDR,
    SEND_OUTBOX_MESSAGE_PRECOMPILE_ADDRESS,
    TABLE_PRECOMPILE_ADDRESS,
    GLOBAL_COUNTER_PRECOMPILE_ADDRESS,
    CHANGE_SEQUENCER_KEY_PRECOMPILE_ADDRESS,
    RUNTIME_GATEWAY_PRECOMPILE_ADDRESS,
];

// Rationale regarding the cost:
// A few decoding/encoding functions.
pub(crate) const SEND_OUTBOX_MESSAGE_BASE_COST: u64 = 500;

// Rationale regarding the cost:
// Covers the cost of 2 r/w access on cold keys.
// In particular, worst case for a cold read 2100 + the worst case for
// cold write 22100 (inserting a non zero value to a zero value).
pub(crate) const TICKET_TABLE_BASE_COST: u64 = 24_200;

// Rationale regarding the cost:
// Covers the cost of 2 r/w access on cold keys.
// In particular, worst case for a cold read 2100 + the worst case for
// cold write 22100 (inserting a non zero value to a zero value).
pub(crate) const GLOBAL_COUNTER_BASE_COST: u64 = 24_200;

// Rationale regarding the cost:
// Covers the cost of 2 r/w access on cold keys.
// In particular, worst case for a cold read 2100 + the worst case for
// cold write 22100 (inserting a non zero value to a zero value).
pub(crate) const UPGRADE_SEQUENCER_PRECOMPILE_BASE_COST: u64 = 24_200;

// TODO Define the cost: https://linear.app/tezos/issue/L2-662/define-cost-of-precompile-gateway-on-ethereum
pub(crate) const RUNTIME_GATEWAY_TRANSFER_BASE_COST: u64 = 1_000;

// Rationale regarding the cost:
// Consumed gas is ~81000 for both queue execute_without_proxy entrypoints
pub const FA_DEPOSIT_EXECUTION_COST: u64 = 100_000;

pub const FA_DEPOSIT_QUEUE_GAS_LIMIT: u64 = 0;

// Rationale regarding the cost:
// The execution cost is not meant to price the deposit operation economically.
// Deposits are intended to be free for users.
// This fixed cost exists solely to account for the EVM gas consumed by the
// `handle_xtz_deposit` entrypoint and to deliberately limit any remaining gas,
// preventing its use for unintended or malicious execution paths.
// For this reason, the value is kept "small" but non-zero.
// The exact max gas consuption is 164_261, which we round up as this does not
// introduce any security concerns.
pub const XTZ_DEPOSIT_EXECUTION_COST: u64 = 175_000;

/// Overapproximation of the amount of ticks for parsing FA deposit.
/// Also includes hashing costs.
///
/// Obtained by running the `bench_fa_deposit` and examining both
/// `hashing_ticks` and `signature_verification_ticks` (parsing).
/// The final value is maximum total plus +50% reserve.
///
/// NOTE that we have a hard cap because of the maximum inbox message size limitation.
/// If it is lifted at some point in the future, we need to reflect that.
pub const TICKS_PER_FA_DEPOSIT_PARSING: u64 = 3_500_000;

pub(crate) const SEQUENCER_UPGRADE_DELAY: u64 = 60 * 60 * 24; // 24 hours

#[cfg(test)]
mod test {
    use super::{
        PredeployedContract, ALWAYS_REVERT_SOL_CONTRACT, FA_BRIDGE_SOL_CONTRACT,
        INTERNAL_FORWARDER_SOL_CONTRACT, XTZ_BRIDGE_SOL_CONTRACT,
    };

    use crate::helpers::storage::bytes_hash;
    use revm::{primitives::Bytes, state::Bytecode};

    fn check_code_hash_validity(predeployed: &'static PredeployedContract) {
        let bytecode = Bytecode::new_legacy(Bytes::from_static(predeployed.code));
        let code_hash = bytes_hash(bytecode.original_byte_slice());
        // Keep this until the script is updated
        println!(
            "{:?}",
            code_hash
                .iter()
                .map(|e| format!("0x{e:02x}"))
                .collect::<Vec<String>>()
                .join(", ")
        );
        assert_eq!(code_hash, predeployed.code_hash)
    }

    #[test]
    fn check_xtz_bridge_sol_code_hash() {
        check_code_hash_validity(&XTZ_BRIDGE_SOL_CONTRACT)
    }

    #[test]
    fn check_fa_bridge_sol_code_hash() {
        check_code_hash_validity(&FA_BRIDGE_SOL_CONTRACT)
    }

    #[test]
    fn check_internal_forwarder_sol_code_hash() {
        check_code_hash_validity(&INTERNAL_FORWARDER_SOL_CONTRACT)
    }

    #[test]
    fn check_always_revert_sol_code_hash() {
        check_code_hash_validity(&ALWAYS_REVERT_SOL_CONTRACT)
    }
}
