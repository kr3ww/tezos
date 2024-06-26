// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IReceiver {
    function receiveValue(uint256 value) external;
}

contract Caller {
    function callAddressWithParameter(address _address, uint256 _parameter) public {
        IReceiver receiver = IReceiver(_address);
        receiver.receiveValue(_parameter);
    }
}
