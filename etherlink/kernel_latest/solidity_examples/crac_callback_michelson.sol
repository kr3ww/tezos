// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Michelson.sol";

// Calls a CRAC adapter's get_value entrypoint using Michelson.sol to
// encode the parameters and decode the callback result.
//
// The adapter's get_value entrypoint expects:
//   (pair (pair %evm_callback string string) (bytes %packed_params))
//
// This contract builds the Micheline encoding at runtime using:
//   Michelson.pair(
//     Michelson.pair(Michelson.string_(evm_address), Michelson.string_(evm_method)),
//     Michelson.bytes_(packed_adapter_callback_address)
//   )

contract CracCallbackMichelson {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;
    string public adapterAddress;
    bytes public adapterCallbackAddress; // PACK'd address with entrypoint
    uint256 public callbackCount;
    uint256 public lastValue;

    error CracCallbackFailed();
    error UnauthorizedCallback(address sender, address expected);

    function initialize(
        string calldata _adapter,
        bytes calldata _adapterCallbackAddress
    ) external {
        adapterAddress = _adapter;
        adapterCallbackAddress = _adapterCallbackAddress;
    }

    function callGetValue() external {
        // Build evm_callback = Pair(string evm_address, string evm_method)
        bytes memory evmCallback = Michelson.pair(
            Michelson.string_(_addressToHexString(address(this))),
            Michelson.string_("callbackReceived(bytes)")
        );

        // Build packed_params = bytes node containing the PACK'd callback address
        bytes memory packedParams = Michelson.bytes_(adapterCallbackAddress);

        // Build full Micheline parameter = Pair(evm_callback, packed_params)
        bytes memory param = Michelson.pair(evmCallback, packedParams);

        (bool success, ) = GATEWAY.call(
            abi.encodeWithSignature(
                "callMichelson(string,string,bytes)",
                adapterAddress,
                "get_value",
                param
            )
        );

        if (!success) {
            revert CracCallbackFailed();
        }
    }

    function callbackReceived(bytes calldata packed) external {
        address expected = address(uint160(uint256(
            keccak256(bytes(adapterAddress))
        ) >> 96));
        if (msg.sender != expected) {
            revert UnauthorizedCallback(msg.sender, expected);
        }
        callbackCount++;
        lastValue = Michelson.toNat(Michelson.unpack(packed));
    }

    function _addressToHexString(address a) internal pure returns (string memory) {
        bytes memory result = new bytes(42);
        result[0] = "0";
        result[1] = "x";
        bytes memory alphabet = "0123456789abcdef";
        for (uint256 i = 0; i < 20; i++) {
            result[2 + i * 2] = alphabet[uint8(uint160(a) >> (8 * (19 - i)) & 0xff) >> 4];
            result[3 + i * 2] = alphabet[uint8(uint160(a) >> (8 * (19 - i)) & 0xff) & 0x0f];
        }
        return string(result);
    }
}
