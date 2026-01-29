// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

pragma solidity ^0.8.29;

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
    /// @dev Also forwards any pre-existing balance at this address to unlock
    ///      assets that were sent before the alias was created.
    /// @param _nativeAddress The native address to forward funds to
    constructor(string memory _nativeAddress) {
        nativeAddress = _nativeAddress;
        // Forward any pre-existing balance that was sent to this address
        // before the alias contract was deployed
        _forwardBalance(address(this).balance);
    }

    /// @notice Forwards received ETH to the native address via the gateway
    receive() external payable {
        _forward();
    }

    /// @notice Fallback that forwards received ETH to the native address via the gateway
    fallback() external payable {
        _forward();
    }

    /// @notice Internal function to forward msg.value to the gateway
    function _forward() internal {
        _forwardBalance(msg.value);
    }

    /// @notice Internal function to forward a specific amount to the gateway
    /// @param amount The amount to forward
    function _forwardBalance(uint256 amount) internal {
        if (amount > 0) {
            IRuntimeGateway(RUNTIME_GATEWAY).transfer{value: amount}(nativeAddress);
            emit Forwarded(nativeAddress, amount);
        }
    }
}
