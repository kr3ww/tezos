// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Michelson.sol";

// Calls a CRAC adapter's get_value entrypoint and receives a callback
// from the gateway when the Michelson contract responds.
//
// The callback verifies msg.sender matches the adapter's EVM alias
// (first 20 bytes of keccak256(kt1_string)).
//
// The adapter's callback address is built on-chain by concatenating
// the raw KT1 bytes (0x01 + 20-byte hash) with the entrypoint name.

contract CracCallbackCaller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;

    // KT1 base58check string (e.g., "KT1...") used for the gateway
    // callMichelson call and for the alias computation.
    string public adapterAddress;

    // Raw KT1 bytes: 0x01 + 20-byte hash + 0x00 (22 bytes, "no entrypoint").
    // Used to build callback addresses on-chain by appending the
    // entrypoint name after the trailing 0x00.
    bytes public adapterBytes;

    uint256 public callbackCount;
    bytes public lastResult;

    error CracCallbackCallerFailed();
    error UnauthorizedCallback(address sender, address expected);

    function initialize(
        string calldata _adapter,
        bytes calldata _adapterBytes
    ) external {
        adapterAddress = _adapter;
        adapterBytes = _adapterBytes;
    }

    function callGetValue() external {
        // Normal path: build the adapter's callback address on-chain
        // so the result comes back through the CRAC bridge to EVM.
        //   raw_bytes = adapterBytes(22) || entrypoint_name
        bytes memory callbackAddrBytes =
            abi.encodePacked(adapterBytes, "get_value_callback");
        bytes memory packedCallbackAddr =
            Michelson.pack(Michelson.address_(callbackAddrBytes));
        _callGetValueWith(packedCallbackAddr);
    }

    function callGetValueRedirect(bytes calldata packedCallbackAddr) external {
        // Adversarial path: caller provides an arbitrary pre-packed
        // callback address. Used to test clear_pending when the target
        // calls back to a different contract.
        _callGetValueWith(packedCallbackAddr);
    }

    function _callGetValueWith(bytes memory packedCallbackAddr) internal {
        bytes memory param = Michelson.pair(
            Michelson.pair(
                Michelson.string_(_addressToHexString(address(this))),
                Michelson.string_("callbackReceived(bytes)")
            ),
            Michelson.bytes_(packedCallbackAddr)
        );

        (bool success, ) = GATEWAY.call(
            abi.encodeWithSignature(
                "callMichelson(string,string,bytes)",
                adapterAddress,
                "get_value",
                param
            )
        );

        if (!success) {
            revert CracCallbackCallerFailed();
        }
    }

    function callbackReceived(bytes calldata packed) external {
        address expected = _adapterAlias();
        if (msg.sender != expected) {
            revert UnauthorizedCallback(msg.sender, expected);
        }
        callbackCount++;
        lastResult = packed;
    }

    /// @dev EVM alias = first 20 bytes of keccak256(kt1_string).
    function _adapterAlias() internal view returns (address) {
        return address(uint160(uint256(
            keccak256(bytes(adapterAddress))
        ) >> 96));
    }

    function _addressToHexString(address a) internal pure returns (string memory) {
        bytes memory result = new bytes(42);
        result[0] = "0";
        result[1] = "x";
        bytes memory alphabet = "0123456789abcdef";
        for (uint256 i = 0; i < 20; i++) {
            uint8 b = uint8((uint160(a) >> (8 * (19 - i))) & 0xff);
            result[2 + i * 2] = alphabet[b >> 4];
            result[3 + i * 2] = alphabet[b & 0x0f];
        }
        return string(result);
    }
}
