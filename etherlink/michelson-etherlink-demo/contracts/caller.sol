// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract Caller {
    function call(address _address, string memory _parameter) public returns(bytes memory) {
        bytes memory serial_parameter = bytes(_parameter);
        (bool success, bytes memory output) = _address.call(serial_parameter);
        require(success, "Call failed");
        return output;
    }
}