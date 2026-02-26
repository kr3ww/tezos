// SPDX-License-Identifier: GPL-3.0

pragma solidity >=0.8.2 <0.9.0;

contract Gateway {

address gateway = 0xfF00000000000000000000000000000000000007;

uint256 counter = 0;


    function increment() public   {
     counter++;
    }

    function call_crac(string calldata michelson_addr, string calldata michelson_entrypoint, bytes calldata michelson_encoded_pair) external {
        increment();
        bytes memory calldata_ = abi.encodeWithSignature("call(string,string,bytes)", michelson_addr, michelson_entrypoint, michelson_encoded_pair);
        (bool success, ) = gateway.call(calldata_);
        require(success);
    }
}