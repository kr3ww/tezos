// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// Calls a Michelson contract via the CRAC gateway with a Unit parameter.
// Used to inspect what SENDER and SOURCE the Michelson side sees.

contract CracSenderLoggerCaller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;
    string public targetAddress;

    function initialize(string calldata _target) external {
        targetAddress = _target;
    }

    function callTarget() external {
        (bool success, ) = GATEWAY.call(
            abi.encodeWithSignature(
                "callMichelson(string,string,bytes)",
                targetAddress,
                "default",
                hex"030b" // Micheline Unit
            )
        );
        require(success, "Gateway call failed");
    }
}
