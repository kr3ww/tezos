// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Michelson.sol";

// TEST FIXTURE -- DO NOT COPY INTO PRODUCTION.
// `initialize` and `run` have no access control by design (this is
// driven by a tezt sandbox); a production caller must gate them.
//
// Exercises the CRAC adapter deriver end-to-end.
//
// Given a Michelson adapter generated for a target exposing
//   parameter (pair %incr (nat %value) (contract %callback nat));
// (the target increments the value and fires it through the
// callback), this contract:
//
//   1. PACKs the target parameters on-chain using Michelson.sol:
//      the [value] as a Michelson nat, and the address of the
//      adapter's own [%incr_callback] entrypoint (composed from the
//      adapter's raw 22-byte KT1 form + the entrypoint name).
//   2. Invokes the gateway precompile's [call(url, headers, body,
//      method)] variant, whose return value is the HTTP response
//      body that the kernel populates from the frame's
//      [%collect_result] slot.  (The sister [callMichelson]
//      variant drops the body, so deposited bytes would not
//      surface.)
//   3. Decodes the returned ABI-encoded bytes, strips the PACK
//      prefix via [Michelson.unpack], and reads the nat.
contract CracIncrCaller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;

    string public adapterKt1;
    bytes public adapterBytes;
    uint256 public result;

    struct Header {
        string name;
        string value;
    }

    function initialize(string calldata _kt1, bytes calldata _raw) external {
        adapterKt1 = _kt1;
        adapterBytes = _raw;
        // Sentinel: any post-run state of [result] that still equals
        // this value proves [run] never wrote, which lets the test
        // fail loudly instead of silently matching a default-zero
        // input/output.
        result = type(uint256).max;
    }

    function run(uint256 input) external payable {
        bytes memory cbAddr =
            abi.encodePacked(adapterBytes, "incr_callback");
        bytes memory innerPair = Michelson.pair(
            Michelson.nat(input),
            Michelson.address_(cbAddr)
        );
        bytes memory packed = Michelson.pack(innerPair);
        bytes memory wireBytes = Michelson.bytes_(packed);

        bytes memory url = abi.encodePacked(
            "http://tezos/", bytes(adapterKt1), "/incr"
        );
        Header[] memory emptyHeaders = new Header[](0);
        bytes memory cd = abi.encodeWithSignature(
            "call(string,(string,string)[],bytes,uint8)",
            string(url),
            emptyHeaders,
            wireBytes,
            uint8(1)
        );
        // Forward msg.value: the gateway credits the destination
        // (the adapter), and the adapter's forwarding entrypoint
        // passes AMOUNT through to the target.
        (bool ok, bytes memory ret) = GATEWAY.call{value: msg.value}(cd);
        require(ok, "CRAC call failed");
        // Names the failure mode when %collect_result was never
        // called by the adapter -- abi.decode on an empty buffer
        // would otherwise revert with a generic Panic.
        require(ret.length >= 32, "empty gateway response");

        bytes memory packedResult = abi.decode(ret, (bytes));
        result = Michelson.toNat(Michelson.unpack(packedResult));
    }
}
