// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title P256 Signature Verifier
/// @notice Verifies signatures over secp256r1 using the precompile at address 0x000...0100
contract P256Verifier {
    // Address of the precompile contract
    address constant P256_PRECOMPILE = address(0x100);

    /// @notice Verifies a secp256r1 signature
    /// @param hash The message hash as uint256
    /// @param r The r component of the signature as uint256
    /// @param s The s component of the signature as uint256
    /// @param pubKeyX X coordinate of the public key as uint256
    /// @param pubKeyY Y coordinate of the public key as uint256
    /// @return isValid True if the signature is valid, false otherwise
    function verify(
        uint256 hash,
        uint256 r,
        uint256 s,
        uint256 pubKeyX,
        uint256 pubKeyY
    ) external view returns (bool isValid) {
        (bool success, bytes memory result) = P256_PRECOMPILE.staticcall(
            abi.encode(hash, r, s, pubKeyX, pubKeyY)
        );

        // Precompile should return 32 bytes, where == 1 means success
        if (success && result.length == 32) {
            uint256 returnValue = abi.decode(result, (uint256));
            isValid = returnValue == 1;
        } else {
            isValid = false;
        }
    }
}

