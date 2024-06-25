// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.7;

contract Batcher {

    address public owner;

    constructor() {
        owner = msg.sender;
    }

    function batchXTZ(address[] calldata recipients, uint256 amount) external payable {
        require(owner == msg.sender, "unauthorized");
        uint256 i = 0;
        for (i; i < recipients.length; i++) {
            (bool success, ) = recipients[i].call{value: amount}("");
            require(success, "Transfer failed.");
        }
    }
}