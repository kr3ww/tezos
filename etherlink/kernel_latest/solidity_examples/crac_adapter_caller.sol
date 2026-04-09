// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// Calls a CRAC adapter contract to forward a set_value(42) call to
// a simple Michelson int-storage contract.
//
// The adapter's set_value entrypoint (no callback) expects just
// `bytes %packed_params` -- no evm_callback wrapper.
//
// We Micheline-encode just the bytes node containing 0x05002a (PACK(42)).

contract CracAdapterCaller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;
    string public destination;

    error CracAdapterCallerFailed();

    function initialize(string calldata _destination) external {
        destination = _destination;
    }

    function callSetValue() external {
        // Micheline encoding of bytes 0x05002a (PACK(42)):
        //   0a 00000003 05002a = Bytes node, length 3, data = PACK(42)
        bytes memory arg = hex"0a0000000305002a";

        (bool success, ) = GATEWAY.call(
            abi.encodeWithSignature(
                "callMichelson(string,string,bytes)",
                destination,
                "set_value",
                arg
            )
        );

        if (!success) {
            revert CracAdapterCallerFailed();
        }
    }
}
