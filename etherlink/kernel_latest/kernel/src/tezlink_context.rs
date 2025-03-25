// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_smart_rollup_host::path::{concat, OwnedPath, PathError, RefPath};

// These are root paths that compose a Tezos context
// TODO: https://gitlab.com/tezos/tezos/-/issues/7867

#[allow(dead_code)]
const ACTIVE_DELEGATES_WITH_MINIMAL_STAKE: RefPath =
    RefPath::assert_from(b"/active_delegates_with_minimal_stake");

#[allow(dead_code)]
const ADAPTIVE_ISSUANCE_EMA: RefPath = RefPath::assert_from(b"/adaptive_issuance_ema");

#[allow(dead_code)]
const ADAPTIVE_ISSUANCE_LAUNCH_CYCLE: RefPath =
    RefPath::assert_from(b"/adaptive_issuance_launch_cycle");

#[allow(dead_code)]
const ATTESTATION_BRANCH: RefPath = RefPath::assert_from(b"/attestation_branch");

#[allow(dead_code)]
const BIG_MAPS: RefPath = RefPath::assert_from(b"/big_maps");

#[allow(dead_code)]
const BLOCK_ROUND: RefPath = RefPath::assert_from(b"/block_round");

#[allow(dead_code)]
const COMMITMENTS: RefPath = RefPath::assert_from(b"/commitments");

#[allow(dead_code)]
const CONSENSUS_KEYS: RefPath = RefPath::assert_from(b"/consensus_keys");

#[allow(dead_code)]
const CONTRACTS: RefPath = RefPath::assert_from(b"/contracts");

#[allow(dead_code)]
const CONTRACTS_GLOBAL_COUNTER: RefPath =
    RefPath::assert_from(b"/contracts/global_counter");

#[allow(dead_code)]
const CONTRACTS_INDEX: RefPath = RefPath::assert_from(b"/contracts/index");

#[allow(dead_code)]
const CYCLE: RefPath = RefPath::assert_from(b"/cycle");

#[allow(dead_code)]
const DAL: RefPath = RefPath::assert_from(b"/dal");

#[allow(dead_code)]
const DELEGATES: RefPath = RefPath::assert_from(b"/delegates");

#[allow(dead_code)]
const DENUNCIATIONS: RefPath = RefPath::assert_from(b"/denunciations");

#[allow(dead_code)]
const FIRST_LEVEL_OF_PROTOCOL: RefPath =
    RefPath::assert_from(b"/first_level_of_protocol");

#[allow(dead_code)]
const FORBIDDEN_DELEGATES: RefPath = RefPath::assert_from(b"/forbidden_delegates");

#[allow(dead_code)]
const GLOBAL_CONSTANT: RefPath = RefPath::assert_from(b"/global_constant");

#[allow(dead_code)]
const LIQUIDITY_BAKING_CPMM_ADDRESS: RefPath =
    RefPath::assert_from(b"/liquidity_baking_cpmm_address");

#[allow(dead_code)]
const LIQUIDITY_BAKING_ESCAPE_EMA: RefPath =
    RefPath::assert_from(b"/liquidity_baking_escape_ema");

#[allow(dead_code)]
const RAMP_UP: RefPath = RefPath::assert_from(b"/ramp_up");

#[allow(dead_code)]
const SAPLING: RefPath = RefPath::assert_from(b"/sapling");

#[allow(dead_code)]
const SEED_STATUS: RefPath = RefPath::assert_from(b"/seed_status");

#[allow(dead_code)]
const SLASHED_DEPOSITS: RefPath = RefPath::assert_from(b"/slashed_deposits");

#[allow(dead_code)]
const SMART_ROLLUP: RefPath = RefPath::assert_from(b"/smart_rollup");

#[allow(dead_code)]
const STAKING_BALANCE: RefPath = RefPath::assert_from(b"/staking_balance");

#[allow(dead_code)]
const TICKET_BALANCE: RefPath = RefPath::assert_from(b"/ticket_balance");

#[allow(dead_code)]
const VOTES: RefPath = RefPath::assert_from(b"/votes");

#[allow(dead_code)]
const ZK_ROLLUP: RefPath = RefPath::assert_from(b"/zk_rollup");

// This path should be the only one to refers to '/tezlink/context'
const CONTEXT_PATH: RefPath = RefPath::assert_from(b"/tezlink/context");

// Instead of using directly the paths, we construct a Context object that holds the
// path to the context and does the concatenations.
// This will prevent '/tezlink/context' to appear at multiple place like '/evm/world_state'
pub struct Context {
    path: OwnedPath,
}

impl Context {
    #[allow(dead_code)]
    pub fn init_context() -> Self {
        Context {
            path: CONTEXT_PATH.into(),
        }
    }

    #[allow(dead_code)]
    pub fn contracts_index(&self) -> Result<OwnedPath, PathError> {
        concat(&self.path, &CONTRACTS_INDEX)
    }
}
