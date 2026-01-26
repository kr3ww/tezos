// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

pragma solidity ^0.8.30;

interface IRuntimeGateway {
    function transfer(string calldata implicitAddress) external payable;
}

/// @title AliasForwarder
/// @notice Contract deployed at alias addresses that forwards received funds
///         to the native address via the RuntimeGateway precompile.
contract AliasForwarder {
    /// @notice The native address (e.g., tz1...) that will receive forwarded funds
    string public nativeAddress;

    /// @notice The RuntimeGateway precompile address
    address public constant RUNTIME_GATEWAY = 0xfF00000000000000000000000000000000000007;

    /// @notice Emitted when funds are forwarded to the native address
    event Forwarded(string nativeAddress, uint256 amount);

    /// @notice Initializes the contract with the native address
    /// @param _nativeAddress The native address to forward funds to
    constructor(string memory _nativeAddress) {
        nativeAddress = _nativeAddress;
    }

    /// @notice Forwards received ETH to the native address via the gateway
    receive() external payable {
        _forward();
    }

    /// @notice Fallback that forwards received ETH to the native address via the gateway
    fallback() external payable {
        _forward();
    }

    /// @notice Internal function to forward funds to the gateway
    function _forward() internal {
        uint256 amount = msg.value;
        if (amount > 0) {
            IRuntimeGateway(RUNTIME_GATEWAY).transfer{value: amount}(nativeAddress);
            emit Forwarded(nativeAddress, amount);
        }
    }
}
