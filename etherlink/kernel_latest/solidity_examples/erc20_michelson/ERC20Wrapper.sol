// SPDX-License-Identifier: GPL-3.0
pragma solidity >=0.8.2 <0.9.0;

/// @title ERC20Wrapper — EVM-facing adapter for an ERC-20 token whose
///        state lives entirely on the Michelson runtime side.
///
/// @notice This contract is a *thin adapter*. It holds no balances, no
///         allowances, no total supply — all of that is in the
///         companion CameLIGO contract (see `erc20.mligo`). Its only
///         job is to:
///           1. authenticate `msg.sender` (standard EVM auth),
///           2. translate EVM addresses to KT1 aliases via
///              `deriveAliasString` on the runtime gateway,
///           3. encode arguments via tx-codec helpers,
///           4. forward to the Michelson contract via `callMichelson`
///              for writes and `callMichelsonView` for reads,
///           5. emit ERC-20-compatible `Transfer` / `Approval` events
///              once the CRAC call succeeds (atomic with the call).
///
/// @dev The Michelson contract restricts mutating entrypoints to
///      `SENDER == admin`. At Michelson-side origination, `admin` is
///      set to `deriveAlias(address(this))` — i.e. this wrapper is the
///      sole authorized caller. Therefore the Michelson contract
///      trusts whatever this wrapper passes as `from_`. Be very
///      careful when extending this wrapper not to break that
///      invariant.
///
/// @dev Status: SCAFFOLD. Encoding helpers and view-result decoding
///      are placeholders (see TODO markers below). Wire up tx-codec
///      and `callMichelsonView` decoding before deploying.
contract ERC20Wrapper {
    // --- constants ---

    address constant CRAC_GATEWAY =
        0xfF00000000000000000000000000000000000007;

    bytes4 constant DERIVE_ALIAS_STRING_SELECTOR =
        bytes4(keccak256("deriveAliasString(address)"));
    bytes4 constant CALL_MICHELSON_SELECTOR =
        bytes4(keccak256("callMichelson(string,string,bytes)"));
    bytes4 constant CALL_MICHELSON_VIEW_SELECTOR =
        bytes4(keccak256("callMichelsonView(string,string,bytes)"));

    // --- immutable token metadata (mirrored from the Michelson side) ---

    string public name;
    string public symbol;
    uint8  public decimals;

    /// @notice The KT1 of the companion Michelson contract.
    /// @dev Set at construction. The Michelson contract's `admin`
    ///      field must equal `deriveAlias(address(this))` — checked
    ///      out-of-band at deploy time (see deploy script).
    string public michelsonContract;

    // --- ERC-20 events ---

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(
        string memory _name,
        string memory _symbol,
        uint8         _decimals,
        string memory _michelsonContract
    ) {
        name              = _name;
        symbol            = _symbol;
        decimals          = _decimals;
        michelsonContract = _michelsonContract;
    }

    // --- writes -----------------------------------------------------

    function transfer(address to, uint256 amount) external returns (bool) {
        string memory fromAlias = _deriveAlias(msg.sender);
        string memory toAlias   = _deriveAlias(to);

        // TODO(tx-codec): replace with tx-codec encoding of
        //   pair %transfer (pair (address %from_) (pair (address %to_) (nat %amount)))
        bytes memory params = _encodeTransfer(fromAlias, toAlias, amount);

        _callMichelson("transfer", params);
        emit Transfer(msg.sender, to, amount);
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        string memory ownerAlias   = _deriveAlias(msg.sender);
        string memory spenderAlias = _deriveAlias(spender);

        // TODO(tx-codec): encode pair %approve (...)
        bytes memory params = _encodeApprove(ownerAlias, spenderAlias, amount);

        _callMichelson("approve", params);
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        string memory spenderAlias = _deriveAlias(msg.sender);
        string memory fromAlias    = _deriveAlias(from);
        string memory toAlias      = _deriveAlias(to);

        // TODO(tx-codec): encode pair %transfer_from (...)
        bytes memory params = _encodeTransferFrom(spenderAlias, fromAlias, toAlias, amount);

        _callMichelson("transfer_from", params);
        emit Transfer(from, to, amount);
        return true;
    }

    // --- reads ------------------------------------------------------

    function balanceOf(address owner) external view returns (uint256) {
        string memory ownerAlias = _deriveAlias(owner);
        // TODO(tx-codec): encode `address` (the view input) — Michelson
        //   `pack` of an address is its 22-byte form.
        bytes memory input = _encodeAddress(ownerAlias);
        bytes memory ret = _callMichelsonView("balance_of", input);
        return _decodeNat(ret);
    }

    function allowance(address owner, address spender) external view returns (uint256) {
        string memory ownerAlias   = _deriveAlias(owner);
        string memory spenderAlias = _deriveAlias(spender);
        bytes memory input = _encodeAddressPair(ownerAlias, spenderAlias);
        bytes memory ret = _callMichelsonView("allowance", input);
        return _decodeNat(ret);
    }

    function totalSupply() external view returns (uint256) {
        bytes memory input = _encodeUnit();
        bytes memory ret = _callMichelsonView("total_supply", input);
        return _decodeNat(ret);
    }

    // --- low-level CRAC helpers ------------------------------------

    function _deriveAlias(address evmAddress) internal view returns (string memory) {
        (bool ok, bytes memory ret) = CRAC_GATEWAY.staticcall(
            abi.encodeWithSelector(DERIVE_ALIAS_STRING_SELECTOR, evmAddress)
        );
        require(ok, "ERC20Wrapper: alias derivation failed");
        return abi.decode(ret, (string));
    }

    function _callMichelson(string memory entrypoint, bytes memory params) internal {
        (bool ok, ) = CRAC_GATEWAY.call(
            abi.encodeWithSelector(
                CALL_MICHELSON_SELECTOR,
                michelsonContract,
                entrypoint,
                params
            )
        );
        require(ok, "ERC20Wrapper: callMichelson failed");
    }

    function _callMichelsonView(string memory viewName, bytes memory input)
        internal
        view
        returns (bytes memory)
    {
        (bool ok, bytes memory ret) = CRAC_GATEWAY.staticcall(
            abi.encodeWithSelector(
                CALL_MICHELSON_VIEW_SELECTOR,
                michelsonContract,
                viewName,
                input
            )
        );
        require(ok, "ERC20Wrapper: callMichelsonView failed");
        return abi.decode(ret, (bytes));
    }

    // --- encoding stubs (TO BE REPLACED WITH TX-CODEC) -------------
    //
    // These four helpers are placeholders. The real implementation
    // delegates to the tx-codec library, which packs Solidity values
    // into Micheline binary form matching what the Michelson contract
    // expects. See ../crac_http_call.sol for an example of the real
    // pattern.

    function _encodeTransfer(
        string memory /*fromAlias*/,
        string memory /*toAlias*/,
        uint256       /*amount*/
    ) internal pure returns (bytes memory) {
        revert("ERC20Wrapper: TODO wire tx-codec for transfer");
    }

    function _encodeApprove(
        string memory /*ownerAlias*/,
        string memory /*spenderAlias*/,
        uint256       /*amount*/
    ) internal pure returns (bytes memory) {
        revert("ERC20Wrapper: TODO wire tx-codec for approve");
    }

    function _encodeTransferFrom(
        string memory /*spenderAlias*/,
        string memory /*fromAlias*/,
        string memory /*toAlias*/,
        uint256       /*amount*/
    ) internal pure returns (bytes memory) {
        revert("ERC20Wrapper: TODO wire tx-codec for transfer_from");
    }

    function _encodeAddress(string memory /*alias_*/)
        internal pure returns (bytes memory)
    {
        revert("ERC20Wrapper: TODO wire tx-codec for address");
    }

    function _encodeAddressPair(
        string memory /*owner*/,
        string memory /*spender*/
    ) internal pure returns (bytes memory) {
        revert("ERC20Wrapper: TODO wire tx-codec for address pair");
    }

    function _encodeUnit() internal pure returns (bytes memory) {
        revert("ERC20Wrapper: TODO wire tx-codec for unit");
    }

    function _decodeNat(bytes memory /*packed*/)
        internal pure returns (uint256)
    {
        revert("ERC20Wrapper: TODO wire tx-codec for nat decode");
    }
}
