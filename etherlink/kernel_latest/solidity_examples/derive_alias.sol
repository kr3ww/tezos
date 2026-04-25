// SPDX-License-Identifier: GPL-3.0
pragma solidity >=0.8.2 <0.9.0;

/// @title DeriveAlias — usage example for the runtime-gateway view methods
///
/// @notice Exercises both `deriveAliasBytes(address)` and
///         `deriveAliasString(address)` on the runtime-gateway precompile
///         at `0xff00000000000000000000000000000000000007`.
///
/// @dev The precompile has zero EVM bytecode. Solidity 0.8.x inserts an
///      `EXTCODESIZE` check before any high-level interface call, which
///      reverts on the precompile address. **Always** use a low-level
///      `address.staticcall` (or `address.call`) and construct the
///      calldata via `abi.encodeWithSelector` — the same idiom as
///      `crac_http_call.sol` and `transfer_crac.sol`.
///
/// @dev Both views are non-payable. A call with `msg.value > 0` reverts at
///      the precompile (alloy's `sol!` macro does not generate runtime
///      payable enforcement; the dispatch checks explicitly).
///
/// @dev The alias is **computed**, not materialized. The forwarder
///      contract on the Michelson runtime side is created lazily on the
///      first inbound CRAC referencing the alias. To materialize within
///      the same transaction, follow the derivation with a real CRAC
///      call (e.g. `callMichelson`).
contract DeriveAlias {
    address constant CRAC_GATEWAY =
        0xfF00000000000000000000000000000000000007;

    /// @notice Function selectors. Computed off-chain (or via cast):
    ///   cast sig "deriveAliasBytes(address)"
    ///   cast sig "deriveAliasString(address)"
    /// Selectors are stable across compilations of `IRuntimeGateway`.
    bytes4 constant DERIVE_ALIAS_BYTES_SELECTOR  =
        bytes4(keccak256("deriveAliasBytes(address)"));
    bytes4 constant DERIVE_ALIAS_STRING_SELECTOR =
        bytes4(keccak256("deriveAliasString(address)"));

    /// @notice Returns the 22-byte raw KT1 alias of `evmAddress`.
    /// @dev Use the result as the input to `Michelson.address_(...)` from
    ///      the tx-codec library when assembling a CRAC payload.
    /// @param evmAddress The 20-byte EVM address whose KT1 alias to compute.
    /// @return 22-byte raw Micheline-tagged KT1 form
    ///         (`0x01 + 20-byte digest + 0x00`).
    function aliasBytes(address evmAddress) external view returns (bytes22) {
        (bool ok, bytes memory ret) = CRAC_GATEWAY.staticcall(
            abi.encodeWithSelector(DERIVE_ALIAS_BYTES_SELECTOR, evmAddress)
        );
        require(ok, "alias derivation failed");
        return abi.decode(ret, (bytes22));
    }

    /// @notice Returns the base58check "KT1..." string of the alias.
    /// @dev Use the result as the `destination` parameter of
    ///      `callMichelson(destination, entrypoint, parameters)`.
    /// @param evmAddress The 20-byte EVM address whose KT1 alias to compute.
    /// @return base58check `"KT1..."` string of length 36 ASCII chars.
    function aliasString(address evmAddress) external view returns (string memory) {
        (bool ok, bytes memory ret) = CRAC_GATEWAY.staticcall(
            abi.encodeWithSelector(DERIVE_ALIAS_STRING_SELECTOR, evmAddress)
        );
        require(ok, "alias derivation failed");
        return abi.decode(ret, (string));
    }
}
