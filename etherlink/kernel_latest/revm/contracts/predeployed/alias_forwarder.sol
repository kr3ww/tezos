// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

/// @title AliasForwarder
/// @notice Contract deployed at alias addresses to forward tez to native Tezos addresses
/// @dev This contract is deployed as a precompile and alias addresses use EIP-7702
///      delegation to point to it. Each alias stores its native address in storage.
contract AliasForwarder {
    /// @notice The RuntimeGateway precompile address for cross-runtime transfers
    address constant RUNTIME_GATEWAY = 0xfF00000000000000000000000000000000000007;

    /// @notice The TezosX internal caller address (only this address can call init)
    address constant TEZOSX_CALLER = 0x7e20580000000000000000000000000000000001;

    /// @notice The native Tezos address this alias forwards to (stored at slot 0)
    string public nativeAddress;

    /// @notice Whether the alias has been initialized
    bool public initialized;

    /// @notice Emitted when funds are forwarded to the native address
    event Forwarded(string indexed nativeAddress, uint256 amount);

    /// @notice Emitted when the alias is initialized
    event Initialized(string nativeAddress, uint256 forwardedBalance);

    /// @notice Emitted when an incoming CRAC is forwarded to an EVM target
    event CracForwarded(address indexed target, uint256 value);

    error AlreadyInitialized();
    error NotAuthorized();
    error TransferFailed();

    /// @notice Initialize the alias with its native address
    /// @dev Can only be called once by the TezosX internal address
    /// @param _nativeAddress The Tezos address (e.g., "tz1...") to forward funds to
    function init_tezosx_alias(string calldata _nativeAddress) external payable {
        if (initialized) {
            revert AlreadyInitialized();
        }
        if (msg.sender != TEZOSX_CALLER) {
            revert NotAuthorized();
        }

        nativeAddress = _nativeAddress;
        initialized = true;

        // Forward any pre-existing balance (sent before alias was created)
        uint256 balance = address(this).balance;
        if (balance > 0) {
            _forwardBalance(balance);
        }

        emit Initialized(_nativeAddress, balance);
    }

    /// @notice Forward an incoming CRAC from Handler_E to a specific EVM target.
    ///
    /// This implements the two-step indirection from the RFC (CRAC Derived Block
    /// Contents): the top-level EVM transaction is Handler_E → alias(M_0), and the
    /// alias forwards to the actual target E_1, producing the internal trace
    /// alias(M_0) → E_1 (or alias(M_1) → E_1 for indirect calls).
    ///
    /// When senderAlias == address(this), alias(M_0) == alias(M_1) (direct call):
    ///   the target is called directly, so E_1 sees msg.sender = alias(M_0).
    ///
    /// When senderAlias != address(this) (indirect call M_0 → M_1 → GW_M):
    ///   senderAlias (alias(M_1)) is called first, which then calls target, so
    ///   E_1 sees msg.sender = alias(M_1).
    ///
    /// @param senderAlias  alias(M_1) — EVM alias of the immediate Michelson caller
    /// @param target       E_1 — the actual EVM contract to invoke
    /// @param data         ABI-encoded calldata for target
    function forward_crac(
        address senderAlias,
        address target,
        bytes calldata data
    ) external payable {
        if (msg.sender != TEZOSX_CALLER) {
            revert NotAuthorized();
        }
        if (senderAlias == address(this)) {
            // Direct call: alias(M_0) == alias(M_1).
            // Call target directly; msg.sender seen by target = alias(M_0).
            (bool success, ) = target.call{value: msg.value}(data);
            if (!success) {
                revert TransferFailed();
            }
        } else {
            // Indirect call: route through senderAlias so target sees
            // msg.sender = alias(M_1).
            AliasForwarder(payable(senderAlias)).forward_crac_from_container{
                value: msg.value
            }(target, data);
        }
        emit CracForwarded(target, msg.value);
    }

    /// @notice Called by the container alias (alias(M_0)) during an indirect CRAC
    ///         to forward with alias(M_1) as msg.sender for the target.
    ///
    /// Only used in the indirect-call case of forward_crac (senderAlias != container).
    /// The caller (alias(M_0)) is trusted because it must be an initialized alias
    /// reached via the kernel-controlled forward_crac path.
    ///
    /// @param target  E_1 — the actual EVM contract to invoke
    /// @param data    ABI-encoded calldata for target
    function forward_crac_from_container(
        address target,
        bytes calldata data
    ) external payable {
        (bool success, ) = target.call{value: msg.value}(data);
        if (!success) {
            revert TransferFailed();
        }
        emit CracForwarded(target, msg.value);
    }

    /// @notice Receive function to accept plain tez transfers
    receive() external payable {
        _forwardBalance(msg.value);
    }

    /// @notice Fallback function to accept any calls with tez
    fallback() external payable {
        _forwardBalance(msg.value);
    }

    /// @notice Internal function to forward balance to the native address
    /// @param amount The amount to forward
    function _forwardBalance(uint256 amount) internal {
        if (amount == 0) {
            return;
        }

        // Call the RuntimeGateway to transfer to the native Tezos address
        (bool success, ) = RUNTIME_GATEWAY.call{value: amount}(
            abi.encodeWithSignature("transfer(string)", nativeAddress)
        );

        if (!success) {
            revert TransferFailed();
        }

        emit Forwarded(nativeAddress, amount);
    }
}
