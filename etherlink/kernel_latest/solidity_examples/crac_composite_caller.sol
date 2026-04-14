// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Michelson.sol";

// Tests the CRAC adapter against a target with a composite parameter
// type: (pair nat (contract nat)). This exercises gen_reconstruct
// for `pair` containing `contract`.

contract CracCompositeCaller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;
    string public adapterKt1;
    bytes  public adapterBytes;
    uint256 public receivedValue;

    error CracFailed();
    error UnauthorizedCallback(address sender, address expected);

    function initialize(string calldata _kt1, bytes calldata _raw) external {
        adapterKt1 = _kt1;
        adapterBytes = _raw;
    }

    function callQuery(uint256 arg) external {
        // Compose adapter callback address on-chain.
        bytes memory cbAddr =
            abi.encodePacked(adapterBytes, "query_callback");
        bytes memory packedCb =
            Michelson.pack(Michelson.address_(cbAddr));

        // Build composite target params: PACK(Pair arg adapter_callback_addr).
        // The adapter will UNPACK this as (pair nat address), then
        // reconstruct the address back to (contract nat) via CONTRACT.
        bytes memory packedParams = Michelson.pack(
            Michelson.pair(
                Michelson.nat(arg),
                Michelson.address_(
                    abi.encodePacked(adapterBytes, "query_callback")
                )
            )
        );

        bytes memory param = Michelson.pair(
            Michelson.pair(
                Michelson.string_(_hex(address(this))),
                Michelson.string_("receiveNat(bytes)")
            ),
            Michelson.bytes_(packedParams)
        );

        (bool ok, ) = GATEWAY.call(abi.encodeWithSignature(
            "callMichelson(string,string,bytes)",
            adapterKt1, "query", param
        ));
        if (!ok) revert CracFailed();

        // silence unused warning on packedCb (we built both inline and
        // via the abi.encodePacked call; keeping the explicit packed
        // form for clarity/completeness)
        packedCb;
    }

    function receiveNat(bytes calldata packed) external {
        address expected = _adapterAlias();
        if (msg.sender != expected) {
            revert UnauthorizedCallback(msg.sender, expected);
        }
        receivedValue = Michelson.toNat(Michelson.unpack(packed));
    }

    function _adapterAlias() internal view returns (address) {
        return address(uint160(uint256(
            keccak256(bytes(adapterKt1))) >> 96));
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
