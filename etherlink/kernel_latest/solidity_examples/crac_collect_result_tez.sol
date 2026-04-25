// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// TEST FIXTURE -- DO NOT COPY INTO PRODUCTION.
//
// Pairs with `gateway_collect_result_with_tez.tz` to demonstrate
// that any tez attached by a Michelson contract to its
// %collect_result reply is silently dropped by the gateway.  The
// EVM caller observes a successful CRAC and recovers the deposited
// bytes via the precompile's return value, but its account balance
// is not credited with the tez the Michelson contract sent.
contract CracCollectResultTez {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;

    string public destination;
    bytes public retData;

    struct Header {
        string name;
        string value;
    }

    function initialize(string calldata _dest) external {
        destination = _dest;
    }

    function run() external {
        bytes memory url = abi.encodePacked(
            "http://tezos/", bytes(destination), "/default"
        );
        Header[] memory emptyHeaders = new Header[](0);
        bytes memory cd = abi.encodeWithSignature(
            "call(string,(string,string)[],bytes,uint8)",
            string(url),
            emptyHeaders,
            hex"030b", // Micheline encoding of Unit
            uint8(1)
        );
        (bool ok, bytes memory ret) = GATEWAY.call(cd);
        require(ok, "CRAC call failed");
        retData = abi.decode(ret, (bytes));
    }

    // Accept any inbound tez transfer so the test can detect
    // (rather than implicitly silence) a stray credit.
    receive() external payable {}
}
