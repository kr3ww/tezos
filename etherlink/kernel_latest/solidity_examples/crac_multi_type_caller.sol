// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Michelson.sol";

// Tests CRAC adapter callbacks for all primitive Michelson types.
// Each callGetX() calls the adapter, which forwards to the target,
// which calls back with the stored value.  The receiveX(bytes)
// callback decodes the value using Michelson.sol.

contract CracMultiTypeCaller {
    address constant GATEWAY = 0xfF00000000000000000000000000000000000007;
    string public adapterAddress;

    uint256 public receivedNat;
    int256 public receivedInt;
    bool public receivedBool;
    string public receivedString;
    bytes public receivedBytes;
    uint256 public totalCallbacks;

    bytes public natCallbackAddr;
    bytes public intCallbackAddr;
    bytes public boolCallbackAddr;
    bytes public stringCallbackAddr;
    bytes public bytesCallbackAddr;

    error CracCallFailed();
    error UnauthorizedCallback(address sender, address expected);

    modifier onlyAdapter() {
        address expected = address(uint160(uint256(
            keccak256(bytes(adapterAddress))
        ) >> 96));
        if (msg.sender != expected) {
            revert UnauthorizedCallback(msg.sender, expected);
        }
        _;
    }

    function initialize(
        string calldata _adapter,
        bytes calldata _natCb,
        bytes calldata _intCb,
        bytes calldata _boolCb,
        bytes calldata _stringCb,
        bytes calldata _bytesCb
    ) external {
        adapterAddress = _adapter;
        natCallbackAddr = _natCb;
        intCallbackAddr = _intCb;
        boolCallbackAddr = _boolCb;
        stringCallbackAddr = _stringCb;
        bytesCallbackAddr = _bytesCb;
    }

    function _callAdapter(
        string memory entrypoint,
        string memory receiveMethod,
        bytes storage callbackAddr
    ) internal {
        bytes memory evmCallback = Michelson.pair(
            Michelson.string_(_addressToHexString(address(this))),
            Michelson.string_(receiveMethod)
        );
        bytes memory packedParams = Michelson.bytes_(callbackAddr);
        bytes memory param = Michelson.pair(evmCallback, packedParams);

        (bool success, ) = GATEWAY.call(
            abi.encodeWithSignature(
                "callMichelson(string,string,bytes)",
                adapterAddress,
                entrypoint,
                param
            )
        );
        if (!success) revert CracCallFailed();
    }

    function callGetNat() external {
        _callAdapter("get_nat", "receiveNat(bytes)", natCallbackAddr);
    }
    function callGetInt() external {
        _callAdapter("get_int", "receiveInt(bytes)", intCallbackAddr);
    }
    function callGetBool() external {
        _callAdapter("get_bool", "receiveBool(bytes)", boolCallbackAddr);
    }
    function callGetString() external {
        _callAdapter("get_string", "receiveString(bytes)", stringCallbackAddr);
    }
    function callGetBytes() external {
        _callAdapter("get_bytes", "receiveBytes(bytes)", bytesCallbackAddr);
    }

    function receiveNat(bytes calldata packed) external onlyAdapter {
        totalCallbacks++;
        receivedNat = Michelson.toNat(Michelson.unpack(packed));
    }
    function receiveInt(bytes calldata packed) external onlyAdapter {
        totalCallbacks++;
        receivedInt = Michelson.toInt(Michelson.unpack(packed));
    }
    function receiveBool(bytes calldata packed) external onlyAdapter {
        totalCallbacks++;
        receivedBool = Michelson.toBool(Michelson.unpack(packed));
    }
    function receiveString(bytes calldata packed) external onlyAdapter {
        totalCallbacks++;
        receivedString = Michelson.toString(Michelson.unpack(packed));
    }
    function receiveBytes(bytes calldata packed) external onlyAdapter {
        totalCallbacks++;
        receivedBytes = Michelson.toBytes(Michelson.unpack(packed));
    }

    function _addressToHexString(address a) internal pure returns (string memory) {
        bytes memory result = new bytes(42);
        result[0] = "0";
        result[1] = "x";
        bytes memory alphabet = "0123456789abcdef";
        for (uint256 i = 0; i < 20; i++) {
            result[2 + i * 2] = alphabet[uint8(uint160(a) >> (8 * (19 - i)) & 0xff) >> 4];
            result[3 + i * 2] = alphabet[uint8(uint160(a) >> (8 * (19 - i)) & 0xff) & 0x0f];
        }
        return string(result);
    }
}
