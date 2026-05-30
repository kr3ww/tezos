// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT
//
// M3.0 — EVM proxy for the shielded pool's %shielded_op entrypoint.
//
// Stateless forwarder. Encodes the call arguments as a Micheline value
// matching the pool contract's parameter type, then dispatches via the
// RuntimeGateway precompile (0xff…07) at `callMichelson(string,string,bytes)`.
//
// Cross-runtime atomicity (FR-004) is provided by the gateway: a failure
// on the Michelson side reverts this EVM tx whole.

pragma solidity ^0.8.24;

contract ShieldedPoolProxy {
    /// CRAC gateway precompile (kb/domain/cross-runtime/runtime-gateway-precompile).
    address constant RUNTIME_GATEWAY =
        0xfF00000000000000000000000000000000000007;

    /// The Michelson pool's KT1 address, set at construction.
    string public poolAddress;

    constructor(string memory poolAddress_) {
        poolAddress = poolAddress_;
    }

    /// @notice Forward a shielded-op to the Michelson pool.
    /// @param proof           extended-binary CairoProof bytes
    /// @param expectedRoot    32-byte BE — the pool root the prover claims
    /// @param nullifier       32-byte BE — derived from the spent note
    /// @param newCommitment   32-byte BE — the new note's commitment
    /// @param fee             matches the FEE constant in the Cairo program
    function shieldedOp(
        bytes calldata proof,
        bytes32 expectedRoot,
        bytes32 nullifier,
        bytes32 newCommitment,
        uint256 fee
    ) external {
        // Pool's %shielded_op parameter (matches contracts/pool.mligo):
        //   pair bytes (pair bytes (pair bytes (pair bytes nat)))
        // = (proof, (expected_root, (nullifier, (new_commitment, fee))))
        bytes memory params = _encodePair(
            _encodeBytes(proof),
            _encodePair(
                _encodeBytes32(expectedRoot),
                _encodePair(
                    _encodeBytes32(nullifier),
                    _encodePair(_encodeBytes32(newCommitment), _encodeNat(fee))
                )
            )
        );

        (bool success, ) = RUNTIME_GATEWAY.call(
            abi.encodeWithSignature(
                "callMichelson(string,string,bytes)",
                poolAddress,
                "shielded_op",
                params
            )
        );
        require(success, "ShieldedPoolProxy: cross-runtime call failed");
    }

    // ----- Micheline binary encoding helpers --------------------------------
    // Tags follow the Tezos micheline-binary convention; same as fa12_wrapper.sol.

    /// @dev Micheline bytes: 0x0a + 4-byte BE length + data.
    function _encodeBytes32(
        bytes32 value
    ) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes1(0x0a), bytes4(0x00000020), value);
    }

    /// @dev Micheline bytes for arbitrary-length payload (the proof).
    function _encodeBytes(
        bytes calldata data
    ) internal pure returns (bytes memory) {
        return
            abi.encodePacked(
                bytes1(0x0a),
                bytes4(uint32(data.length)),
                data
            );
    }

    /// @dev Micheline Int (Zarith-encoded) for nat values.
    function _encodeNat(uint256 value) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes1(0x00), _zarith(value));
    }

    /// @dev Pair with no annotations: 0x0707 + left + right.
    function _encodePair(
        bytes memory left,
        bytes memory right
    ) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes2(0x0707), left, right);
    }

    /// @dev Zarith variable-length encoding for non-negative integers.
    /// First byte: 6 data bits + sign bit (0) + continuation bit.
    /// Subsequent bytes: 7 data bits + continuation bit.
    /// (Lifted verbatim from fa12_wrapper.sol.)
    function _zarith(uint256 value) internal pure returns (bytes memory) {
        if (value == 0) {
            return abi.encodePacked(bytes1(0x00));
        }
        uint256 temp = value;
        uint256 byteCount = 1;
        temp >>= 6;
        while (temp > 0) {
            temp >>= 7;
            byteCount++;
        }
        bytes memory result = new bytes(byteCount);
        uint8 b = uint8(value & 0x3f);
        value >>= 6;
        if (value > 0) {
            b |= 0x80;
        }
        result[0] = bytes1(b);
        for (uint256 i = 1; i < byteCount; i++) {
            b = uint8(value & 0x7f);
            value >>= 7;
            if (value > 0) {
                b |= 0x80;
            }
            result[i] = bytes1(b);
        }
        return result;
    }
}
