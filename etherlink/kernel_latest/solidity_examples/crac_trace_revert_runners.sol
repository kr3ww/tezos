// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

// Minimal runners used by the `crac_trace_revert` tezt suite
// (see cross_runtime.ml). Each runner exposes a parameterless `run()`
// so it can be invoked by the cross-runtime bridge
// `cross_runtime_run_evm.tz` or wrapped as an inner callee of
// `multi_run_caller.sol` (which has its own try/catch support).

/// @notice Runner whose `run()` always reverts with a known string
///         reason.  The reason is identical to the public constant
///         `REASON()` so tests can assert on the exact bytes returned
///         by the EVM in `Error(string)` form.
contract CracReverter {
    string public constant REASON = "CRAC-REVERT-MARK";

    function run() external payable {
        revert(REASON);
    }
}
