// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Michelson.sol";

// FA2-style CRAC test: calls balance_of with a list of requests and
// receives the list of responses via callback.  Exercises composite
// types (list, pair, contract) through the full round-trip.

contract CracFA2Caller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;
    string public adapterKt1;
    bytes  public adapterBytes;
    uint256 public callbackCount;
    bytes public lastResult;

    error CracFailed();
    error UnauthorizedCallback(address sender, address expected);

    function initialize(string calldata _kt1, bytes calldata _raw) external {
        adapterKt1 = _kt1;
        adapterBytes = _raw;
    }

    function callBalanceOf(address owner, uint256 tokenId) external {
        // callback address = adapter + %balance_of_callback
        bytes memory cbAddr =
            abi.encodePacked(adapterBytes, "balance_of_callback");

        // Build a single FA2 request: (owner, token_id).
        // Wrap it in a list of one element.
        bytes[] memory requests = new bytes[](1);
        requests[0] = Michelson.pair(
            Michelson.address_(_addressBytes(owner)),
            Michelson.nat(tokenId)
        );
        bytes memory requestsList = Michelson.list(requests);

        // Build the balance_of param: (pair requests (contract %callback ...))
        // The adapter will UNPACK (pair list address), reconstruct the
        // contract via gen_reconstruct, and forward.
        bytes memory packedParams = Michelson.pack(
            Michelson.pair(
                requestsList,
                Michelson.address_(cbAddr)
            )
        );

        bytes memory param = Michelson.pair(
            Michelson.pair(
                Michelson.string_(_hex(address(this))),
                Michelson.string_("receiveBalance(bytes)")
            ),
            Michelson.bytes_(packedParams)
        );

        (bool ok, ) = GATEWAY.call(abi.encodeWithSignature(
            "callMichelson(string,string,bytes)",
            adapterKt1, "balance_of", param
        ));
        if (!ok) revert CracFailed();
    }

    function receiveBalance(bytes calldata packed) external {
        address expected = _adapterAlias();
        if (msg.sender != expected) {
            revert UnauthorizedCallback(msg.sender, expected);
        }
        callbackCount++;
        lastResult = packed;
    }

    function _adapterAlias() internal view returns (address) {
        return address(uint160(uint256(
            keccak256(bytes(adapterKt1))) >> 96));
    }

    /// @dev Convert an EVM address to the Michelson binary form of an
    ///      implicit tz1 address used inside the FA2 `balance_of` reply.
    ///      The 22-byte layout is:
    ///          0x00  (implicit-account marker for the `address` type)
    ///          0x00  (public-key-hash tag: 0x00 = tz1, 01 = tz2, 02 = tz3)
    ///          <20-byte hash>
    ///      The hash is a placeholder here -- the target contract only
    ///      echoes the request back with a fake balance and never
    ///      looks at the bytes.
    function _addressBytes(address a) internal pure returns (bytes memory) {
        return abi.encodePacked(hex"0000", bytes20(a));
    }

    function _hex(address a) internal pure returns (string memory) {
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
