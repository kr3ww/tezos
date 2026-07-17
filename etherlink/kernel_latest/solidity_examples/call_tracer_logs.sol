// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

pragma solidity >=0.8.2 <0.9.0;

contract Inner {
    event Swap(uint256 indexed value);

    function doSwap(uint256 value) external {
        emit Swap(value);
    }
}

// Orchestrator for Example D of the cross-runtime tracing RFC
// (https://linear.app/tezos/document/rfc-debug-tracetransaction-and-debug-traceblockbynumber-with-17e28d426ee1).
// When called from an EOA, the top-level frame
// E_0 -> E_1 is this contract: it emits Transfer, then calls E_2 (Inner)
// which emits Swap, then emits Second *after* the sub-call has returned.
//
// Expected callTracer (withLog) shape:
//   root (E_1): logs = [ Transfer@position 0, Second@position 1 ]
//               calls = [ E_2 (Inner): logs = [ Swap@position 0 ] ]
contract LogOrchestrator {
    event Transfer(uint256 indexed value);
    event Second(uint256 indexed value);

    Inner public inner;

    constructor() {
        inner = new Inner();
    }

    function exampleD(uint256 first, uint256 mid, uint256 last) external {
        emit Transfer(first);
        inner.doSwap(mid);
        emit Second(last);
    }
}

contract Reverter {
    event WillRevert(uint256 indexed value);

    function emitAndRevert(uint256 value) external {
        emit WillRevert(value);
        revert("reverting on purpose");
    }
}

// Revert orchestrator. The parent performs a low-level call to a child that
// emits a log and then reverts. The parent swallows the revert (it ignores
// the returned success flag) and emits its own log, so the outer transaction
// succeeds.
//
// Expected callTracer (withLog) shape:
//   root: logs = [ Ok@position 1 ]  (emitted after the reverted child closed)
//         calls = [ child: error set, logs absent (WillRevert dropped) ]
contract RevertSwallower {
    event Ok(uint256 indexed value);

    Reverter public reverter;

    constructor() {
        reverter = new Reverter();
    }

    function run(uint256 value) external {
        (bool ok, ) = address(reverter).call(
            abi.encodeWithSignature("emitAndRevert(uint256)", value)
        );
        if (!ok) {
            // Swallow the child revert on purpose so the outer tx succeeds.
        }
        emit Ok(value);
    }
}
