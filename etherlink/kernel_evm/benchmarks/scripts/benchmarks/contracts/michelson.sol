// SPDX-License-Identifier: MIT
pragma solidity ^0.8.17;

contract michelson {
    event Log(string message, bytes data);

    // Constant used to maintain MIR's address
    address constant MIR_ADDRESS =  0xff00000000000000000000000000000000000002;
    address constant STR_TO_MICHELINE_ADDRESS =  0xFF00000000000000000000000000000000000003;

    // Variable used for storing the Michelson code as a string
    // Once solidity supports immutable strings, this variable should be immutable
    string internal contract_code;

    // Variable used for storing the Michelson contract `storage`
    bytes internal contract_storage;

    // Function used for serializing the input to the precompiled MIR interpreter
    function parse_input(string memory entrypoint, string memory str_parameter) internal view returns (bytes memory parsed_input) {
        bytes memory entrypoint_bytes = bytes(entrypoint);
        uint32 entrypoint_length = uint32(entrypoint_bytes.length);
        bytes memory entrypoint_length_bytes = abi.encode(entrypoint_length);

        bytes memory parameter_bytes = bytes(str_parameter);
        uint32 parameter_length = uint32(parameter_bytes.length);
        bytes memory parameter_length_bytes = abi.encode(parameter_length);

        bytes memory code_bytes = bytes(contract_code);
        uint32 code_length = uint32(code_bytes.length);
        bytes memory code_length_bytes = abi.encode(code_length);

        uint32 storage_length = uint32(contract_storage.length);
        bytes memory storage_length_bytes = abi.encode(storage_length);

        uint32 total_length = (4 + entrypoint_length) + (4 + parameter_length) + (4 + code_length) + (4 + storage_length);
        parsed_input = new bytes(total_length);

        uint32 offset = 0;
        for(uint32 i = 0; i < 4; ++i) {
            parsed_input[offset + i] = entrypoint_length_bytes[28 + i];
        }
        offset += 4;
        for(uint32 i = 0; i < entrypoint_length; ++i) {
            parsed_input[offset + i] = entrypoint_bytes[i];
        }
        offset += entrypoint_length;

        for(uint32 i = 0; i < 4; ++i) {
            parsed_input[offset + i] = parameter_length_bytes[28 + i];
        }
        offset += 4;
        for(uint32 i = 0; i < parameter_length; ++i) {
            parsed_input[offset + i] = parameter_bytes[i];
        }
        offset += parameter_length;

        for(uint32 i = 0; i < 4; ++i) {
            parsed_input[offset + i] = code_length_bytes[28 + i];
        }
        offset += 4;
        for(uint32 i = 0; i < code_length; ++i) {
            parsed_input[offset + i] = code_bytes[i];
        }
        offset += code_length;

        for(uint32 i = 0; i < 4; ++i) {
            parsed_input[offset + i] = storage_length_bytes[28 + i];
        }
        offset += 4;
        for(uint32 i = 0; i < storage_length; ++i) {
            parsed_input[offset + i] = contract_storage[i];
        }
    }

    // Function that calls the Michelson smart contract for a given `parameter` and `entrypoint`
    // returning a pair of a list of transactions created by the smart contract and the new storage
    function call_contract(string memory entrypoint, string memory str_parameter) public returns (bytes memory) {
        bytes memory input = parse_input(entrypoint, str_parameter);
        (bool ok, bytes memory _contract_storage) = address(MIR_ADDRESS).staticcall(input);
        require(ok);
        contract_storage = _contract_storage;
        return contract_storage;
    }
}

contract abs_add_michelson is michelson {
    constructor() {
        contract_code = 
            "parameter int;"
            "storage nat;"
            "code {"
                "UNPAIR;"
                "ABS;"
                "ADD;"
                "NIL operation;"
                "PAIR"
            "}";
        contract_storage = bytes(hex"0000");
    }
}

contract counter_michelson is michelson {
    constructor() {
        contract_code = 
            "parameter (or (int %decrement) (int %increment));"
            "storage int;"
            "code { DUP;"
                "CDR ;" 
                "SWAP ;" 
                "CAR ;" 
                "IF_LEFT { SWAP ; SUB } { ADD } ;" 
                "NIL operation ;" 
                "PAIR }";
        contract_storage = bytes(hex"0000");
    }
}