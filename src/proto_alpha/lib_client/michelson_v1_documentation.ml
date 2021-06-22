(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context
open Script

module Protocol_naming = struct
  (* Codename of protocol versions, used to document the history of Michelson features *)
  type protocol_version =
    | Genesis
    | Bootstrap
    | AlphaI
    | AlphaII
    | AlphaIII
    | Athens
    | Babylon
    | Carthage
    | Delphi
    | Edo
    | Florence
    | Granada
    | Alpha

  (* The following protocols are currently unused in the documentation but we
     keep them for completeness. To avoid a typechecking warning we make a dummy
     use of them here. *)
  let _ignore_stuff () =
    let _ = Genesis in
    let _ = Bootstrap in
    let _ = AlphaIII in
    let _ = Athens in
    let _ = Delphi in
    let _ = Florence in
    let _ = Granada in
    let _ = Alpha in
    ()

  let protocol_codename = function
    | Genesis -> "Genesis"
    | Bootstrap -> "Bootstrap"
    | AlphaI -> "AlphaI"
    | AlphaII -> "AlphaII"
    | AlphaIII -> "AlphaIII"
    | Athens -> "Athens"
    | Babylon -> "Babylon"
    | Carthage -> "Carthage"
    | Delphi -> "Delphi"
    | Edo -> "Edo"
    | Florence -> "Florence"
    | Granada -> "Granada"
    | Alpha -> "Alpha"

  let protocol_version = function
    | Genesis | Bootstrap -> 0
    | AlphaI -> 1
    | AlphaII -> 2
    | AlphaIII -> 3
    | Athens -> 4
    | Babylon -> 5
    | Carthage -> 6
    | Delphi -> 7
    | Edo -> 8
    | Florence -> 9
    | Granada -> 10
    | Alpha -> 999

  let protocol_hash = function
    | Genesis -> "PrihK96nBAFSxVL1GLJTVhu9YnzkMFiBeuJRPA8NwuZVZCE1L6i"
    | Bootstrap -> "Ps9mPmXaRzmzk35gbAYNCAw6UXdE2qoABTHbN2oEEc1qM7CwT9P"
    | AlphaI -> "PtCJ7pwoxe8JasnHY8YonnLYjcVHmhiARPJvqcC6VfHT5s8k8sY"
    | AlphaII -> "PsYLVpVvgbLhAhoqAkMFUo6gudkJ9weNXhUYCiLDzcUpFpkk8Wt"
    | AlphaIII -> "PsddFKi32cMJ2qPjf43Qv5GDWLDPZb3T3bF6fLKiF5HtvHNU7aP"
    | Athens -> "Pt24m4xiPbLDhVgVfABUjirbmda3yohdN82Sp9FeuAXJ4eV9otd"
    | Babylon -> "PsBabyM1eUXZseaJdmXFApDSBqj8YBfwELoxZHHW77EMcAbbwAS"
    | Carthage -> "PsCARTHAGazKbHtnKfLzQg3kms52kSRpgnDY982a9oYsSXRLQEb"
    | Delphi -> "PsDELPH1Kxsxt8f9eWbxQeRxkjfbxoqM52jvs5Y5fBxWWh4ifpo"
    | Edo -> "PtEdo2ZkT9oKpimTah6x2embF25oss54njMuPzkJTEi5RqfdZFA"
    | Florence -> "PsFLorenaUUuikDWvMDr6fGBRG8kt3e3D3fHoXK1j1BFRxeSH4i"
    | Granada -> "PtGRANADsDU8R9daYKAgWnQYAJ64omN1o3KMGVCykShA97vQbvV"
    | Alpha -> "ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK"

  let protocol_hash_short proto = String.sub (protocol_hash proto) 0 8 ^ "..."

  let pp_protocol fmt proto =
    Format.fprintf
      fmt
      "protocol %03d %s (%s)"
      (protocol_version proto)
      (protocol_codename proto)
      (protocol_hash_short proto)

  (* Used to distinguish available features from proposed ones *)
  let current_proto = Florence
end

module Type_grammar = struct
  type sapling_memo_size =
    | Abstract_memo_size of string
    | Concrete_memo_size of int

  (* A simplified type grammar, used in typing rules instead of strings to avoid arity errors *)
  type typ =
    | Abstract_type of string
    | Bool
    | Contract of typ
    | Int
    | Key
    | Key_hash
    | Lambda of (typ * typ)
    | List of typ
    | Map of (typ * typ)
    | Big_map of (typ * typ)
    | Nat
    | Option of typ
    | Or of (typ * typ)
    | Pair of (typ * type_list * typ)
    | Set of typ
    | Signature
    | String
    | Bytes
    | Mutez
    | Timestamp
    | Unit
    | Operation
    | Address
    | Sapling_transaction of sapling_memo_size
    | Sapling_state of sapling_memo_size
    | Chain_id
    | Never
    | Bls12_381_g1
    | Bls12_381_g2
    | Bls12_381_fr
    | Ticket of typ

  and type_list = Abstract_type_list | Concrete_type_list of typ list
end

open Type_grammar

type rule = {premisses : string list; name : string; conclusion : string}

type ty_attributes = {
  comparable : bool;
  passable : bool;
  storable : bool;
  pushable : bool;
  packable : bool;
  big_map_value : bool;
  duplicable : bool;
}

type ty_doc = {
  syntax : typ;
  description_short : string;
  description_long : string;
  since_proto : Protocol_naming.protocol_version;
  modified_in_proto : (Protocol_naming.protocol_version * string) list;
  attributes : ty_attributes;
  examples : (string * typ) list;
  typing_rules : rule list;
}

type category =
  | Control_structure
  | Stack
  | Arithmetic
  | Logic
  | Crypto
  | Blockchain
  | Data_structure
  | Deprecated of Protocol_naming.protocol_version
  | Tickets

type instruction_example = {
  name : string;
  description : string;
  path : string;
  input : string;
  initial_storage : string;
  final_storage : string;
}

type instruction_doc = {
  syntax : string;
  category : category;
  descr_short : string;
  descr_long : string option;
  since_proto : Protocol_naming.protocol_version;
  modified_in_proto : (Protocol_naming.protocol_version * string) list;
  typing_rules : rule list;
  semantic_rules : rule list;
  examples : instruction_example list;
}

type primitive_doc =
  | Keyword of string
  | Data_constructor of string
  | Instruction of instruction_doc
  | Instructions of instruction_doc list
  | Type of ty_doc
  | Undocumented

let document_base_type ~syntax ~description_short
    ?(description_long = description_short) ~since_proto ~modified_in_proto
    ?(attributes =
      {
        comparable = true;
        passable = true;
        storable = true;
        pushable = true;
        packable = true;
        big_map_value = true;
        duplicable = true;
      }) ~examples ~typing_rules () =
  Type
    {
      syntax;
      modified_in_proto;
      description_short;
      description_long;
      since_proto;
      attributes;
      examples = List.map (fun example -> (example, syntax)) examples;
      typing_rules;
    }

let document_primitive = function
  | K_parameter ->
      Keyword
        "The type of the parameter, possibly annotated to declare one or more \
         entrypoints"
  | K_storage -> Keyword "The type of the storage"
  | K_code -> Keyword "The sequence of instructions to be run on each call"
  | D_False -> Data_constructor "A constructor of type ``bool``"
  | D_Elt ->
      Data_constructor "A key-value mapping in a ``map`` or a ``big_map``"
  | D_Left -> Data_constructor "A constructor of type ``or``"
  | D_None -> Data_constructor "A constructor of type ``option``"
  | D_Pair -> Data_constructor "The constructor of type ``pair``"
  | D_Right -> Data_constructor "A constructor of type ``or``"
  | D_Some -> Data_constructor "A constructor of type ``option``"
  | D_True -> Data_constructor "A constructor of type ``bool``"
  | D_Unit -> Data_constructor "The constructor of type ``unit``"
  | I_ABS ->
      Instruction
        {
          syntax = "ABS";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Obtain the absolute value of an integer";
          descr_long =
            Some
              {|``ABS`` consumes an integer and pushes its absolute value, with type ``nat``, on the stack.
|};
          examples =
            [
              {
                name = "``ABS`` is the reverse of ``NEG`` on natural numbers";
                description =
                  {|This examples negates a natural number, takes the absolute
value and asserts that the final value equals the initial
parameter.

Note that this is true for any natural number, since
Michelson numbers are arbitrary-precision.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/abs.tz";
                input = "12039123919239192312931";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_ABS";
                conclusion = "ctx :- ABS :: int : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_ABS";
                conclusion = "ABS / z : S => abs z : S";
              };
            ];
        }
  | I_ADD ->
      Instruction
        {
          syntax = "ADD";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Add two numerical values";
          descr_long =
            Some
              {|Adds numerical values.
This instruction is polymorphic and accepts any combination of natural numbers and integers as operands.
The return value is a natural number if both operands are natural. Otherwise, it is an integer.

Furthermore, integers can be added to timestamps in which case
the return value is a timestamp offset with the integer number
of seconds.

A ``mutez`` can also be added to a ``mutez``, in which
case the return value is a ``mutez``. In this case, the
operation triggers a run-time error if the sum of the ``mutez``
values overflows.

Finally, ``ADD`` can be used to add two BLS12-381 curve points (values of type ``bls12_381_g1`` and ``bls12_381_g2`` or two BLS-381 field elements (values of type ``bls12_381_fr``).
|};
          examples =
            [
              {
                name = "Various additions";
                description =
                  {|This example demonstrates the addition of different types of numbers and domain specific types.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/add.tz";
                input = "Unit";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_ADD__nat_nat";
                conclusion = "ctx :- ADD :: nat : nat : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__nat_int";
                conclusion = "ctx :- ADD :: nat : int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__int_nat";
                conclusion = "ctx :- ADD :: int : nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__int_int";
                conclusion = "ctx :- ADD :: int : int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__timestamp_int";
                conclusion =
                  "ctx :- ADD :: timestamp : int : A => timestamp : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__int_timestamp";
                conclusion =
                  "ctx :- ADD :: int : timestamp : A => timestamp : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__mutez_mutez_mutez";
                conclusion = "ctx :- ADD :: mutez : mutez : A => mutez : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__g1";
                conclusion =
                  "ctx :- ADD :: bls12_381_g1 : bls12_381_g1 : A => \
                   bls12_381_g1 : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__g2";
                conclusion =
                  "ctx :- ADD :: bls12_381_g2 : bls12_381_g2 : A => \
                   bls12_381_g2 : A";
              };
              {
                premisses = [];
                name = "t_instr_ADD__fr";
                conclusion =
                  "ctx :- ADD :: bls12_381_fr : bls12_381_fr : A => \
                   bls12_381_fr : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_ADD";
                conclusion = "ADD / z1 : z2 : S => ( z1 + z2 ) : S";
              };
            ];
        }
  | I_ADDRESS ->
      Instruction
        {
          syntax = "ADDRESS";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push the address of a contract";
          descr_long =
            Some
              {|This instruction consumes a contract value and produces the address of that contract.
|};
          examples =
            [
              {
                name = "Address";
                description =
                  {|This example takes a contract by parameter, and then stores its address.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/address.tz";
                input = "\"tz1b7tUupMgCNw2cCLpKTkSD1NZzB5TkP2sv\"";
                initial_storage = "None";
                final_storage =
                  "(Some \"tz1b7tUupMgCNw2cCLpKTkSD1NZzB5TkP2sv\")";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_ADDRESS";
                conclusion = "ctx :- ADDRESS :: contract ty1 : A => address : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_ADDRESS";
                conclusion = "ADDRESS / c : S => address c : S";
              };
            ];
        }
  | I_AMOUNT ->
      Instruction
        {
          syntax = "AMOUNT";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push the amount of the current transaction";
          descr_long =
            Some {|Push the amount of the current transaction, in ``mutez``.
|};
          examples =
            [
              {
                name = "Store ``AMOUNT``";
                description =
                  {|This contract stores the amount of its last received transaction.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/transfer_amount.tz";
                input = "Unit";
                initial_storage = "0";
                final_storage = "50000";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_AMOUNT";
                conclusion = "ctx :- AMOUNT :: A => mutez : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_AMOUNT";
                conclusion = "AMOUNT / S => amount : S";
              };
            ];
        }
  | I_AND ->
      Instruction
        {
          syntax = "AND";
          category = Logic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Boolean and bitwise AND";
          descr_long =
            Some
              {|The instruction ``AND`` is defined on boolean and natural number operands.
In the former case, the result is the logical AND of the operands.
In the latter case, the result is the bitwise AND of the operands.

``AND`` is also defined when the top operand is an ``int``. Negative
numbers are considered in `two's complement representation <https://en.wikipedia.org/wiki/Two's_complement>`_,
starting with a virtual infinite number of 1s.
|};
          examples =
            [
              {
                name = "Boolean AND";
                description =
                  {|This contracts takes a pair of booleans, and computes and stores their conjunction.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/and_logical_1.tz";
                input = "(Pair True False)";
                initial_storage = "False";
                final_storage = "False";
              };
              {
                name = "Bitwise AND";
                description =
                  {|This contract demonstrates bitwise AND on numerical values.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/and_binary.tz";
                input = "Unit";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_AND__bool";
                conclusion = "ctx :- AND :: bool : bool : A => bool : A";
              };
              {
                premisses = [];
                name = "t_instr_AND__nat_nat";
                conclusion = "ctx :- AND :: nat : nat : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_AND__int_nat";
                conclusion = "ctx :- AND :: int : nat : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_AND__1";
                conclusion = "AND / True : True : S => True : S";
              };
              {
                premisses = [];
                name = "bs_AND__2";
                conclusion = "AND / False : x : S => False : S";
              };
              {
                premisses = [];
                name = "bs_AND__3";
                conclusion = "AND / x : False : S => False : S";
              };
              {
                premisses = [];
                name = "bs_AND__bit";
                conclusion = "AND / z1 : z2 : S => ( z1 & z2 ) : S";
              };
            ];
        }
  | I_APPLY ->
      Instruction
        {
          syntax = "APPLY";
          category = Control_structure;
          since_proto = Babylon;
          modified_in_proto = [];
          descr_short = "Partially apply a tuplified function from the stack";
          descr_long =
            Some
              {|Partially apply a tuplified function from the stack. That is,
the ``APPLY`` instruction consumes a value ``d`` of type ``ty1``
and a value ``i`` of type ``lambda (Pair ty1 ty2) ty3``.
It `partially <https://en.wikipedia.org/wiki/Partial_application>`_ applies the lambda to ``d``, hence producing a
new lambda of type ``lambda ty2 ty3`` on the stack.
Intuitively, this amounts to creating a new function that acts
like ``i`` but with the first parameter fixed to ``d``.

Values that are not both pushable and storable
(values of type ``operation``, ``contract _`` and
``big_map _ _``) cannot be captured by ``APPLY`` (cannot appear in
``ty1``).
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_APPLY";
                conclusion =
                  "ctx :- APPLY :: ty1 : lambda ( pair ty1 ty2 ) ty3 : A => \
                   lambda ty2 ty3 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_APPLY";
                conclusion =
                  "APPLY / d : { i : ( pair ty1 ty2 ) -> ty3 } : S => { PUSH \
                   ty1 d ; PAIR ; i : ty2 -> ty3 } : S";
              };
            ];
        }
  | I_BALANCE ->
      Instruction
        {
          syntax = "BALANCE";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Push the current amount of mutez of the executing contract";
          descr_long =
            Some
              {|Push the current amount of mutez held by the executing contract,
including any mutez added by the calling transaction.
|};
          examples =
            [
              {
                name = "Store ``BALANCE``";
                description =
                  {|This contract stores its balance after its latest received transaction.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/balance.tz";
                input = "Unit";
                initial_storage = "0";
                final_storage = "4000000000000";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_BALANCE";
                conclusion = "ctx :- BALANCE :: A => mutez : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_BALANCE";
                conclusion = "BALANCE / S => balance : S";
              };
            ];
        }
  | I_BLAKE2B ->
      Instruction
        {
          syntax = "BLAKE2B";
          category = Crypto;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Compute a Blake2B cryptographic hash";
          descr_long =
            Some
              {|Compute the cryptographic hash of the top of the stack using
the `BLAKE2B <https://en.wikipedia.org/wiki/BLAKE_(hash_function)>`_
cryptographic hash function.
|};
          examples =
            [
              {
                name = "Hash and store";
                description =
                  {|This example computes the BLAKE2B hash of the string passed as parameter and puts it in storage.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/hash_string.tz";
                input = "\"foobar\"";
                initial_storage = "0x";
                final_storage =
                  "0xc5b7e76c15ce98128a840b54c38f462125766d2ed3a6bff0e76f7f3eb415df04";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_BLAKE2B";
                conclusion = "ctx :- BLAKE2B :: bytes : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_BLAKE2B";
                conclusion = "BLAKE2B / byt : S => hash_blake2b byt : S";
              };
            ];
        }
  | I_CAR ->
      Instruction
        {
          syntax = "CAR";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Access the left part of a pair";
          descr_long =
            Some
              {|``CAR`` destructs the pair on top of the stack and leaves only
the left part of it.
|};
          examples =
            [
              {
                name = "Store left parameter";
                description =
                  {|This contract takes a pair as parameter. It selects the left
part of the parameter and stores it.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/car.tz";
                input = "(Pair 15 9)";
                initial_storage = "0";
                final_storage = "15";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CAR";
                conclusion = "ctx :- CAR :: pair ty1 ty2 : A => ty1 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_CAR";
                conclusion = "CAR / ( Pair d1 d2 ) : S => d1 : S";
              };
            ];
        }
  | I_CDR ->
      Instruction
        {
          syntax = "CDR";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Access the right part of a pair";
          descr_long =
            Some
              {|``CDR`` destructs the pair on top of the stack and leaves only
the right part of it.
|};
          examples =
            [
              {
                name = "Store right part of the parameter";
                description =
                  {|This contract takes a pair as parameter. It selects the right
part of the parameter and stores it.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/cdr.tz";
                input = "(Pair 15 9)";
                initial_storage = "0";
                final_storage = "9";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CDR";
                conclusion = "ctx :- CDR :: pair ty1 ty2 : A => ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_CDR";
                conclusion = "CDR / ( Pair d1 d2 ) : S => d2 : S";
              };
            ];
        }
  | I_CHAIN_ID ->
      Instruction
        {
          syntax = "CHAIN_ID";
          category = Blockchain;
          since_proto = Babylon;
          modified_in_proto = [];
          descr_short = "Push the chain identifier";
          descr_long =
            Some
              {|This instruction pushes on the stack the identifier of the chain
on which the smart contract is executed.

The chain identifier is designed to prevent replay attacks
between the main chain and the test chain forked during amendement
exploration, where contract addresses and storages are identical.

The value is derived from the genesis block hash and will thus
be different on the main chains of different networks and on the
test chains on which the value depends on the first block of the
testchain.
|};
          examples =
            [
              {
                name = "Push the chain identifier";
                description =
                  {|This contract pushes and then stores the chain identifier.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/chain_id_store.tz";
                input = "Unit";
                initial_storage = "None";
                final_storage = "(Some \"NetXynUjJNZm7wi\")";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CHAIN_ID";
                conclusion = "ctx :- CHAIN_ID :: A => chain_id : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_CHAIN_ID";
                conclusion = "CHAIN_ID / S => chain_id : S";
              };
            ];
        }
  | I_CHECK_SIGNATURE ->
      Instruction
        {
          syntax = "CHECK_SIGNATURE";
          category = Crypto;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Verify ``signature`` of ``bytes`` by ``key``";
          descr_long =
            Some
              {|Verifies that a byte sequence has been signed with a given key.
This instruction consumes three operands: a ``key``, a ``signature`` and a
byte sequence ``bytes``. It pushes ``True`` if and only if the signature is a
valid signature of the byte sequence created with the given key.
|};
          examples =
            [
              {
                name = "Check signature";
                description =
                  {|This contract stores a ``signature`` and a ``string``.  It
takes a ``key`` as parameter and runs successfully if the
stored ``signature`` is a valid signature of the BLAKE2B
hash of the stored string by that ``key``.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/check_signature.tz";
                input =
                  "\"edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav\"";
                initial_storage =
                  "(Pair \
                   \"edsigu3QszDjUpeqYqbvhyRxMpVFamEnvm9FYnt7YiiNt9nmjYfh8ZTbsybZ5WnBkhA7zfHsRVyuTnRsGLR6fNHt1Up1FxgyRtF\" \
                   \"hello\")";
                final_storage =
                  "(Pair \
                   \"edsigu3QszDjUpeqYqbvhyRxMpVFamEnvm9FYnt7YiiNt9nmjYfh8ZTbsybZ5WnBkhA7zfHsRVyuTnRsGLR6fNHt1Up1FxgyRtF\"\n\
                  \        \"hello\")";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CHECK_SIGNATURE";
                conclusion =
                  "ctx :- CHECK_SIGNATURE :: key : signature : bytes : A => \
                   bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_CHECK_SIGNATURE";
                conclusion =
                  "CHECK_SIGNATURE / s : sig : byt : S => check_signature s \
                   sig byt : S";
              };
            ];
        }
  | I_COMPARE ->
      Instruction
        {
          syntax = "COMPARE";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Compare two values";
          descr_long =
            Some
              {|Comparison only works on a class of types that we call
comparable. The ``COMPARE`` instruction is defined in an ad hoc way
for each comparable type, but the result of ``COMPARE`` is
always an ``int``, which can in turn be checked in a generic
manner using the ``EQ``, ``NEQ``, ``LT``, ``GT``, ``LE`` and
``GE`` combinators.

The result of ``COMPARE`` is ``0`` if the top two elements of
the stack are equal, negative if the first element in the stack
is less than the second, and positive otherwise.

- ``string``, ``bytes``, ``key_hash``, ``key``, ``signature``, ``chain_id`` values are compared lexicographically.
- ``address`` values are compared as follows:

  - addresses of implicit accounts are strictly less than addresses of originated accounts
  - addresses of the same type are compared lexicographically

- pair values ``(Pair d1 d2)`` are compared component-wise,
  starting with the left component.
- ``nat``, ``int``, ``mutez`` and ``timestamp`` values are compared numerically
- comparison for types ``unit`` and ``never`` is trivial
- ``bool`` values are compared so that ``False`` is strictly less than ``True``
- ``option``-al values are compared as follows:
  - ``None`` is strictly less than any ``Some x``,
  - ``Some x`` and ``Some y`` are compared as ``x`` and ``y``.
- values of union types built with ``or`` are compared as follows:
  - any ``Left x`` is smaller than any ``Right y``,
  - ``Left x`` and ``Left y`` are compared as ``x`` and ``y``,
  - ``Right x`` and ``Right y`` are compared as ``x`` and ``y``.
|};
          examples =
            [
              {
                name = "A variety of comparisons";
                description =
                  {|This contract demonstrate several types of comparisons over different values.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/compare.tz";
                input = "Unit";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_COMPARE";
                conclusion = "ctx :- COMPARE :: cty : cty : A => int : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z1 < z2"];
                name = "bs_COMPARE__num_lt";
                conclusion = "COMPARE / z1 : z2 : S => - 1 : S";
              };
              {
                premisses = ["z1 = z2"];
                name = "bs_COMPARE__num_eq";
                conclusion = "COMPARE / z1 : z2 : S => 0 : S";
              };
              {
                premisses = ["z1 > z2"];
                name = "bs_COMPARE__num_gt";
                conclusion = "COMPARE / z1 : z2 : S => 1 : S";
              };
              {
                premisses = ["s < t"];
                name = "bs_COMPARE__string_lt";
                conclusion = "COMPARE / s : t : S => - 1 : S";
              };
              {
                premisses = ["s = t"];
                name = "bs_COMPARE__string_eq";
                conclusion = "COMPARE / s : t : S => 0 : S";
              };
              {
                premisses = ["s > t"];
                name = "bs_COMPARE__string_gt";
                conclusion = "COMPARE / s : t : S => 1 : S";
              };
              {
                premisses = ["COMPARE / d1 : d3 : S => - 1 : S"];
                name = "bs_COMPARE__pair_left_lt";
                conclusion =
                  "COMPARE / ( Pair d1 d2 ) : ( Pair d3 d4 ) : S => - 1 : S";
              };
              {
                premisses = ["COMPARE / d1 : d3 : S => 1 : S"];
                name = "bs_COMPARE__pair_left_gt";
                conclusion =
                  "COMPARE / ( Pair d1 d2 ) : ( Pair d3 d4 ) : S => 1 : S";
              };
              {
                premisses =
                  [
                    "COMPARE / d1 : d3 : S => 0 : S";
                    "COMPARE / d2 : d4 : S => z : S";
                  ];
                name = "bs_COMPARE__pair_right";
                conclusion =
                  "COMPARE / ( Pair d1 d2 ) : ( Pair d3 d4 ) : S => z : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__false_false";
                conclusion = "COMPARE / False : False : S => 0 : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__false_true";
                conclusion = "COMPARE / False : True : S => - 1 : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__true_true";
                conclusion = "COMPARE / True : True : S => 0 : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__true_false";
                conclusion = "COMPARE / True : False : S => 1 : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__none_none";
                conclusion = "COMPARE / None : None : S => 0 : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__none_some";
                conclusion = "COMPARE / None : Some d : S => - 1 : S";
              };
              {
                premisses = ["COMPARE / d1 : d2 : S => z : S"];
                name = "bs_COMPARE__some_some";
                conclusion = "COMPARE / Some d1 : Some d2 : S => z : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__some_none";
                conclusion = "COMPARE / Some d : None : S => 1 : S";
              };
              {
                premisses = ["COMPARE / d1 : d2 : S => z : S"];
                name = "bs_COMPARE__left_left";
                conclusion = "COMPARE / Left d1 : Left d2 : S => z : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__left_right";
                conclusion = "COMPARE / Left d1 : Right d2 : S => - 1 : S";
              };
              {
                premisses = ["COMPARE / d1 : d2 : S => z : S"];
                name = "bs_COMPARE__right_right";
                conclusion = "COMPARE / Right d1 : Right d2 : S => z : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__right_left";
                conclusion = "COMPARE / Right d1 : Left d2 : S => 1 : S";
              };
              {
                premisses = [];
                name = "bs_COMPARE__unit_unit";
                conclusion = "COMPARE / Unit : Unit : S => 0 : S";
              };
            ];
        }
  | I_CONCAT ->
      Instruction
        {
          syntax = "CONCAT";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Concatenate a string, byte sequence, string list or byte sequence \
             list";
          descr_long =
            Some
              {|The ``CONCAT`` operator exists in four variants:

 - The first version takes two string operands and pushes their concatenation, as a string.
 - The second takes a list of strings and pushes the concatenation of all strings in the list, as a string.
 - The third version takes two byte sequences and pushes their concatenation, as a byte sequence.
 - The fourth version takes a list of byte sequences and pushes the concatenation of all byte sequences in the list, as a byte sequence.
|};
          examples =
            [
              {
                name = "Concatenation of two strings";
                description =
                  {|This example takes a list of strings as parameter. It prepends ``"Hello "`` to each of them and stores the result.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/concat_hello.tz";
                input = "{ \"John\" ; \"Jane\" }";
                initial_storage = "{}";
                final_storage = "{ \"Hello John\" ; \"Hello Jane\" }";
              };
              {
                name = "Concatenation of list of strings";
                description =
                  {|This example takes a list of strings as parameter and concatenates them, and prepends value in storage and stores the resulting string.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/list_concat.tz";
                input = "{ \" \" ; \"World\" ; \"!\" }";
                initial_storage = "\"Hello\"";
                final_storage = "\"Hello World!\"";
              };
              {
                name = "Concatenation of two byte sequences";
                description =
                  {|This example takes a list of byte sequences as parameter. It prepends ``0xff`` to each of them and stores the result.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/concat_hello_bytes.tz";
                input = "{ 0xab ; 0xcd }";
                initial_storage = "{}";
                final_storage = "{ 0xffab ; 0xffcd }";
              };
              {
                name = "Concatenation of list of byte sequences";
                description =
                  {|This example takes a list of byte sequences as parameter and concatenates them, and prepends the value in storage and stores the resulting byte sequence.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/list_concat_bytes.tz";
                input = "{ 0xbe ; 0xef }";
                initial_storage = "0xdead";
                final_storage = "0xdeadbeef";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CONCAT__string";
                conclusion =
                  "ctx :- CONCAT :: string : string : A => string : A";
              };
              {
                premisses = [];
                name = "t_instr_CONCAT__string_list";
                conclusion = "ctx :- CONCAT :: list string : A => string : A";
              };
              {
                premisses = [];
                name = "t_instr_CONCAT__bytes";
                conclusion = "ctx :- CONCAT :: bytes : bytes : A => bytes : A";
              };
              {
                premisses = [];
                name = "t_instr_CONCAT__bytes_list";
                conclusion = "ctx :- CONCAT :: list bytes : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_CONCAT__string";
                conclusion = "CONCAT / s : t : S => ( s ^ t ) : S";
              };
              {
                premisses = [];
                name = "bs_CONCAT__string_list_nil";
                conclusion = "CONCAT / {} : S => \"\" : S";
              };
              {
                premisses = ["CONCAT / tl : S => t : S"];
                name = "bs_CONCAT__string_list_cons";
                conclusion = "CONCAT / { s ; < tl > } : S => ( s ^ t ) : S";
              };
              {
                premisses = [];
                name = "bs_CONCAT__bytes";
                conclusion = "CONCAT / byt1 : byt2 : S => ( byt1 ^ byt2 ) : S";
              };
              {
                premisses = [];
                name = "bs_CONCAT__bytes_list_nil";
                conclusion = "CONCAT / {} : byt1 : S => 0x : S";
              };
              {
                premisses = ["CONCAT / tl : byt1 : S => byt2 : S"];
                name = "bs_CONCAT__bytes_list_cons";
                conclusion =
                  "CONCAT / { byt1 ; < tl > } : S => ( byt1 ^ byt2 ) : S";
              };
            ];
        }
  | I_CONS ->
      Instruction
        {
          syntax = "CONS";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Prepend an element to a list";
          descr_long =
            Some
              {|Prepends the element at the top of the stack to the list that is
the second element of the stack.
|};
          examples =
            [
              {
                name = "Prepend to storage";
                description =
                  {|This contracts keeps a list of integers in storage and takes an integer as parameter. It prepends the parameter to the stored list.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/cons.tz";
                input = "5";
                initial_storage = "{ 99 }";
                final_storage = "{ 5 ; 99 }";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CONS";
                conclusion = "ctx :- CONS :: ty1 : list ty1 : A => list ty1 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_CONS";
                conclusion = "CONS / d : tl : S => { d ; < tl > } : S";
              };
            ];
        }
  | I_CONTRACT ->
      Instruction
        {
          syntax = "CONTRACT ``t``";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto =
            [(Babylon, "added the optional entrypoint annotation")];
          descr_short = "Cast an address to a typed contract";
          descr_long =
            Some
              {|Casts from an ``address`` to a typed ``contract ty``.  If and
only if the address is a valid Tezos contract address with the
type ``ty``, then the result ``Some contract`` is pushed.  If
the address belongs to an implicit contract, then the type
parameter ``ty`` must be ``unit``.If any of these conditions are
not fulfilled, ``None`` is pushed.

The ``CONTRACT ty`` instruction has a variant ``CONTRACT %entrypoint ty``.
It allows the specification of a specific
`entrypoint <http://tezos.gitlab.io/whitedoc/michelson.html#entrypoints>`_.
In addition to the requirements above, this variant is only
well-typed if the address is a contract with an entrypoint named
``%entrypoint``. This works as follows:

::

  +---------------+---------------------+------------------------------------------+
  | input address | instruction         | output contract                          |
  +---------------+---------------------+------------------------------------------+
  | "addr"        | CONTRACT t          | (Some "addr") if contract exists, has a  |
  |               |                     | default entrypoint of type t, or has no  |
  |               |                     | default entrypoint and parameter type t  |
  +---------------+---------------------+------------------------------------------+
  | "addr%name"   | CONTRACT t          | (Some "addr%name") if addr exists and    |
  +---------------+---------------------+ has an entrypoint %name of type t        |
  | "addr"        | CONTRACT %name t    |                                          |
  +---------------+---------------------+------------------------------------------+
  | "addr%_"      | CONTRACT %_ t       | None                                     |
  +---------------+---------------------+------------------------------------------+

Note that ``CONTRACT ty`` is strictly equivalent to ``CONTRACT
%default ty``, and for clarity, the second variant is forbidden
in the concrete syntax.
|};
          examples =
            [
              {
                name = "From ``address`` to ``contract``";
                description =
                  {|This contract receives an ``address`` by parameter, and converts it to a ``contract unit``.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/contract.tz";
                input = "\"tz1b7tUupMgCNw2cCLpKTkSD1NZzB5TkP2sv\"";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
              {
                name = "Using ``contract`` with entrypoint annotations";
                description =
                  {|
When this contract is called by anyone except itself, it
originates a new contract with three entrypoints: ``add``,
``sub`` and ``default`` and saves its address in its
storage. It then emits a transaction to itself.

When the contract receives a transaction from itself, it
verifies that the stored ``address`` can be converted to a
``contract`` for each of the entrypoints ``add``, ``sub`` and
``default`` with the respective types ``nat``, ``nat`` and
``unit`` using the ``CONTRACT`` instruction annotated with the
respective entrypoint. It verifies that the entrypoint
``default`` has the type ``unit``, and that this is equivalent
to to using ``CONTRACT`` with no entrypoint annotation. It
also emits transactions to these entrypoints.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/mini_scenarios/multiple_entrypoints_counter.tz";
                input = "Unit";
                initial_storage = "None";
                final_storage =
                  "(Some \"KT1Mjjcb6tmSsLm7Cb3DSQszePjfchPM4Uxm\")";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_CONTRACT";
                conclusion =
                  "ctx :- CONTRACT ty :: address : A => option ( contract ty ) \
                   : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["get_contract_type addr ty"];
                name = "bs_CONTRACT__ok";
                conclusion =
                  "CONTRACT ty / addr : S => Some ( contract ty addr ) : S";
              };
              {
                premisses = ["get_contract_type addr ty'"; "ty' <> ty"];
                name = "bs_CONTRACT__fail";
                conclusion = "CONTRACT ty / addr : S => None : S";
              };
            ];
        }
  | I_CREATE_CONTRACT ->
      Instruction
        {
          syntax = "CREATE_CONTRACT ``script``";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push a contract creation operation";
          descr_long =
            Some
              {|Push a contract creation operation (an origination) based on a
script literal . The operands are the optional delegate, the initial
amount taken from the currently executed contract, and the
initial storage of the originated contract.
Along with the origination ``operation``, the contract's
``address`` is also returned as a first-class value (to be
dropped, passed as parameter or stored).

The ``CONTRACT 'p`` instruction applied to this resulting
address will fail until the contract is actually originated,
that is, after the generated operation is applied.
It follows that a contract cannot directly return a list of
operations that creates a contract, and call it immediately
after.
However, a contract A creating a contract B will get its
address, so it can return a list of operations that first originates the
contract B, and then calls a contract which in turns calls B: B's address
being either stored in A's storage or passed as parameter, the
executions following B's origination can use ``CONTRACT 'p`` on
B's address in order to call it.
|};
          examples =
            [
              {
                name = "Originate a dummy contract";
                description = {|This contract originates a dummy contract.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/create_contract.tz";
                input = "Unit";
                initial_storage = "None";
                final_storage =
                  "(Some \"KT1Mjjcb6tmSsLm7Cb3DSQszePjfchPM4Uxm\")";
              };
              {
                name = "Originate and call";
                description =
                  {|This contract originate a contract and then call
itself after the application of the origination operation,
with the address of the contract, to call it.

The execution order is thus

- call A with ``None``
- originate B
- call A with ``(Some B)``
- call B with ``"abcdefg"``
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/mini_scenarios/create_contract.tz";
                input = "None";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses =
                  [
                    "Some ty2 :- instr :: pair ty2 ty1 : [] => pair ( list \
                     operation ) ty1 : []";
                  ];
                name = "t_instr_CREATE_CONTRACT";
                conclusion =
                  "ctx :- CREATE_CONTRACT { parameter ty1 ; storage ty2 ; code \
                   instr1 } :: option key_hash : mutez : ty2 : A => operation \
                   : address : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses =
                  ["create_contract ty1 ty2 instr1 kh z x = ( op , addr )"];
                name = "bs_CREATE_CONTRACT";
                conclusion =
                  "CREATE_CONTRACT { parameter ty1 ; storage ty2 ; code instr1 \
                   } / kh : z : x : S => op : addr : S";
              };
            ];
        }
  | I_DIG ->
      Instruction
        {
          syntax = "DIG ``n``";
          category = Stack;
          since_proto = Babylon;
          modified_in_proto = [];
          descr_short = "Retrieve the ``n`` th element of the stack";
          descr_long =
            Some
              {|``DIG n`` consumes a stack that contains at least ``n``
elements.  It moves the ``n``\ th element of the stack to the
top of the stack. The element on top of the stack
is the 0th element, so that ``DIG 0`` is a no-op,
and ``DIG 1`` is equivalent to ``SWAP``.
In other words, ``DIG n`` transforms a stack on the form
``x1 : ... : xn : y : ...`` into the stack
``y : x1 : ... : xn : ...``.

The inverse of ``DIG`` is ``DUG``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = ["length A = n"];
                name = "t_instr_DIG";
                conclusion =
                  "ctx :- DIG n :: A @ ( ty1 : B ) => ty1 : ( A @ B )";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["length S1 = n"];
                name = "bs_DIG";
                conclusion = "DIG n / S1 ++ ( d : S2 ) => d : ( S1 ++ S2 )";
              };
            ];
        }
  | I_DIP ->
      Instructions
        [
          {
            syntax = "DIP ``instr``";
            category = Stack;
            since_proto = AlphaI;
            modified_in_proto = [];
            descr_short = "Run code protecting the top of the stack";
            descr_long =
              Some
                {|``DIP instr`` runs ``instr`` protecting the top
element of the stack.
|};
            examples =
              [
                {
                  name = "DIP";
                  description =
                    {|This examples takes a pair of integers ``(a, b)`` as parameter,
and stores ``(a, a + b)``
|};
                  path =
                    "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/dip.tz";
                  input = "(Pair 15 9)";
                  initial_storage = "(Pair 0 0)";
                  final_storage = "(Pair 15 24)";
                };
              ];
            typing_rules =
              [
                {
                  premisses = ["ctx :- instr :: B => C"];
                  name = "t_instr_DIP";
                  conclusion = "ctx :- DIP instr :: ty : B => ty : C";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = ["instr / S => S'"];
                  name = "bs_DIP";
                  conclusion = "DIP instr / d : S => d : S'";
                };
              ];
          };
          {
            syntax = "DIP ``n`` ``instr``";
            category = Stack;
            since_proto = Babylon;
            modified_in_proto = [];
            descr_short =
              "Run code protecting the ``n`` topmost elements of the stack";
            descr_long =
              Some
                {|``DIP n instr`` runs ``instr`` protecting the ``n`` topmost
elements of the stack. In particular, ``DIP 0 instr`` is
equivalent to ``instr`` and ``DIP 1 instr`` is equivalent to ``DIP
instr``.
|};
            examples =
              [
                {
                  name = "DIPN";
                  description =
                    {|This example builds a stack of size 5 by calling ``UNPAIR`` 4 times, then inserts the value ``6`` at the bottom of the stack using ``DIP 5``, discards all the stack elements but the last one using several ``DROP`` and finally stores the bottom element.
|};
                  path =
                    "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/dipn.tz";
                  input = "(Pair (Pair (Pair (Pair 1 2) 3) 4) 5)";
                  initial_storage = "0";
                  final_storage = "6";
                };
              ];
            typing_rules =
              [
                {
                  premisses = ["length A = n"; "ctx :- instr :: B => C"];
                  name = "t_instr_DIPN";
                  conclusion = "ctx :- DIP n instr :: A @ B => A @ C";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = ["length S1 = n"; "instr / S2 => S3"];
                  name = "bs_DIPN";
                  conclusion = "DIP n instr / S1 ++ S2 => S1 ++ S3";
                };
              ];
          };
        ]
  | I_DROP ->
      Instructions
        [
          {
            syntax = "DROP";
            category = Stack;
            since_proto = AlphaI;
            modified_in_proto = [];
            descr_short = "Drop the top element of the stack";
            descr_long =
              Some {|``DROP`` drops the topmost elements of the stack.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_DROP";
                  conclusion = "ctx :- DROP :: ty1 : A => A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_DROP";
                  conclusion = "DROP / d : S => S";
                };
              ];
          };
          {
            syntax = "DROP ``n``";
            category = Stack;
            since_proto = Babylon;
            modified_in_proto = [];
            descr_short = "Drop the top ``n`` elements of the stack";
            descr_long =
              Some
                {|``DROP n`` drops the `n` topmost elements of the stack. In
particular, ``DROP 0`` is a noop and ``DROP 1`` is equivalent to
``DROP``.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = ["length A = n"];
                  name = "t_instr_DROPN";
                  conclusion = "ctx :- DROP n :: A @ B => B";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = ["length S1 = n"];
                  name = "bs_DROPN";
                  conclusion = "DROP n / S1 ++ S2 => S2";
                };
              ];
          };
        ]
  | I_DUG ->
      Instruction
        {
          syntax = "DUG ``n``";
          category = Stack;
          since_proto = Babylon;
          modified_in_proto = [];
          descr_short = "Insert the top element at depth ``n``";
          descr_long =
            Some
              {|``DUG n`` consumes a stack that contains at least ``n``
elements.  It removes the top element of the stack, and inserts
it at the ``n``\ th level in the stack.  The element on top of
the stack is at depth ``0`` so that ``DUG 0`` is a no-op
and ``DUG 1`` is equivalent to ``SWAP``. In
other words, ``DUG n`` transforms a stack on the form
``y : x1 : ... : xn : ...`` into the stack
``x1 : ... : xn : y : ...``.

The inverse of ``DUG`` is ``DIG``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = ["length A = n"];
                name = "t_instr_DUG";
                conclusion =
                  "ctx :- DUG n :: ty1 : ( A @ B ) => A @ ( ty1 : B )";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["length S1 = n"];
                name = "bs_DUG";
                conclusion = "DUG n / d : ( S1 ++ S2 ) => S1 ++ ( d : S2 )";
              };
            ];
        }
  | I_DUP ->
      Instructions
        [
          {
            syntax = "DUP";
            category = Stack;
            since_proto = AlphaI;
            modified_in_proto = [];
            descr_short = "Duplicate the top of the stack";
            descr_long = Some "Duplicate the topmost element of the stack";
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_DUP";
                  conclusion = "ctx :- DUP :: ty1 : A => ty1 : ty1 : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_DUP";
                  conclusion = "DUP / d : S => d : d : S";
                };
              ];
          };
          {
            syntax = "DUP ``n``";
            category = Stack;
            since_proto = Edo;
            modified_in_proto = [];
            descr_short = "Duplicate the ``n`` th element of the stack";
            descr_long =
              Some
                {|``DUP n`` consumes a stack that contains at least ``n``
elements.  It duplicates the ``n``\ th element of the stack and pushes
the duplicate at the top of the stack leaving a copy at its original
position. The element on top of the initial stack
is the first element, so that ``DUP 1`` is equivalent to ``DUP``.
``DUP 0`` is forbidden.
In other words, ``DUP n`` transforms a stack on the form
``x1 : ... : xn : ...`` into the stack
``xn : x1 : ... : xn : ...``.

See also ``DIG``.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = ["1 + length A = n"];
                  name = "t_instr_DUPN";
                  conclusion =
                    "ctx :- DUP n :: A @ ty1 : B => ty1 : A @ ty1 : B";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = ["1 + length S1 = n"];
                  name = "bs_DUPN";
                  conclusion = "DUP n / S1 ++ d : S2 => d : S1 ++ d : S2";
                };
              ];
          };
        ]
  | I_EDIV ->
      Instruction
        {
          syntax = "EDIV";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Euclidean division";
          descr_long =
            Some
              {|Consumes two numbers ``z1`` and ``z2`` (of either ``int`` or
``nat``). It returns ``None`` if ``z2`` is zero, otherwise, it returns ``Some (Pair
q r)``, where
``q = z1 / z2`` and ``r = z1 mod z2``, such that ``q * z2 + r = z1``, and ``0 ≤ r < |z2|``.
That is, the quotient ``q`` is rounded down to the nearest integer and not rounded towards 0.

========    =========  ======================
 ``z1``       ``z2``    Results
========    =========  ======================
 ``13``     ``3``       ``Some (Pair 4 1)``
 ``-13``    ``3``       ``Some (Pair -5 2)``
 ``13``     ``-3``      ``Some (Pair -4 1)``
 ``-13``    ``-3``      ``Some (Pair 5 2)``
 ``13``     ``0``       ``None``
========    =========  ======================

Furthermore, values of type ``mutez``  can be divided by values
of types ``nat`` or ``mutez``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_EDIV__nat_nat";
                conclusion =
                  "ctx :- EDIV :: nat : nat : A => option ( pair nat nat ) : A";
              };
              {
                premisses = [];
                name = "t_instr_EDIV__nat_int";
                conclusion =
                  "ctx :- EDIV :: nat : int : A => option ( pair int nat ) : A";
              };
              {
                premisses = [];
                name = "t_instr_EDIV__int_nat";
                conclusion =
                  "ctx :- EDIV :: int : nat : A => option ( pair int nat ) : A";
              };
              {
                premisses = [];
                name = "t_instr_EDIV__int_int";
                conclusion =
                  "ctx :- EDIV :: int : int : A => option ( pair int nat ) : A";
              };
              {
                premisses = [];
                name = "t_instr_EDIV__mutez_nat";
                conclusion =
                  "ctx :- EDIV :: mutez : nat : A => option ( pair mutez mutez \
                   ) : A";
              };
              {
                premisses = [];
                name = "t_instr_EDIV__mutez_mutez";
                conclusion =
                  "ctx :- EDIV :: mutez : mutez : A => option ( pair nat mutez \
                   ) : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_EDIV__0";
                conclusion = "EDIV / z1 : 0 : S => None : S";
              };
              {
                premisses = ["z2 <> 0"];
                name = "bs_EDIV";
                conclusion =
                  "EDIV / z1 : z2 : S => Some ( Pair ( z1 / z2 ) ( z1 % z2 ) ) \
                   : S";
              };
            ];
        }
  | I_EMPTY_BIG_MAP ->
      Instruction
        {
          syntax = "EMPTY_BIG_MAP ``kty`` ``vty``";
          category = Data_structure;
          since_proto = Babylon;
          modified_in_proto = [];
          descr_short = "Build a new, empty ``big_map`` from ``kty`` to ``vty``";
          descr_long =
            Some
              {|Build a new, empty map from keys of a given type ``kty`` to values of
the other given type ``vty``.

The ``cty`` type must be comparable. The ``vty`` type cannot be
a ``operation`` or ``big_map``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_EMPTY_BIG_MAP";
                conclusion =
                  "ctx :- EMPTY_BIG_MAP kty vty :: A => big_map kty vty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_EMPTY_BIG_MAP";
                conclusion = "EMPTY_BIG_MAP kty vty / S => {} : S";
              };
            ];
        }
  | I_EMPTY_MAP ->
      Instruction
        {
          syntax = "EMPTY_MAP ``kty`` ``vty``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Build a new, empty ``map`` from ``kty`` to ``vty``";
          descr_long =
            Some
              {|Build a new, empty map from keys of a given type ``kty`` to values of
the other given type ``vty``.

The ``kty`` type must be comparable.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_EMPTY_MAP";
                conclusion = "ctx :- EMPTY_MAP kty vty :: A => map kty vty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_EMPTY_MAP";
                conclusion = "EMPTY_MAP kty vty / S => {} : S";
              };
            ];
        }
  | I_EMPTY_SET ->
      Instruction
        {
          syntax = "EMPTY_SET ``cty``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Build a new, empty set for elements of type ``cty``";
          descr_long =
            Some
              {|Build a new, empty set for elements of a given
type ``cty``.

The ``cty`` type must be comparable.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_EMPTY_SET";
                conclusion = "ctx :- EMPTY_SET cty :: A => set cty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_EMPTY_SET";
                conclusion = "EMPTY_SET cty / S => {} : S";
              };
            ];
        }
  | I_EQ ->
      Instruction
        {
          syntax = "EQ";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Check that the top of the stack equals zero";
          descr_long =
            Some
              {|The ``EQ`` instruction consumes an integer and leaves ``True``
on the stack if it is ``0`` and ``False`` otherwise.

It is typically composed with ``COMPARE``: the instruction sequence
``COMPARE; EQ`` leaves ``True`` on the stack if the two top
stack elements are equal, and ``False`` otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_EQ";
                conclusion = "ctx :- EQ :: int : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_EQ__tt";
                conclusion = "EQ / 0 : S => True : S";
              };
              {
                premisses = ["z <> 0"];
                name = "bs_EQ__ff";
                conclusion = "EQ / z : S => False : S";
              };
            ];
        }
  | I_EXEC ->
      Instruction
        {
          syntax = "EXEC";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Execute a function from the stack";
          descr_long =
            Some
              {|The ``EXEC`` instruction consumes a value ``x`` of type ``a``
and a value ``f`` of type ``lambda a b``, applies the lambda to
``x`` and leaves the results, of type ``b``,  on the stack.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_EXEC";
                conclusion =
                  "ctx :- EXEC :: ty1 : lambda ty1 ty2 : A => ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["i / d2 : [] => d3 : []"];
                name = "bs_EXEC";
                conclusion = "EXEC / { i : ty1 -> ty2 } : d2 : S => d3 : S";
              };
            ];
        }
  | I_FAILWITH ->
      Instruction
        {
          syntax = "FAILWITH";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Explicitly abort the current program";
          descr_long =
            Some
              {|This instruction aborts the current program exposing the top element of the stack, which must be of a packable type, in its error message. It makes the output useless since all subsequent instructions will simply ignore their usual semantics to propagate the failure up to the main result. Its type is thus completely generic.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_FAILWITH";
                conclusion = "ctx :- FAILWITH :: ty1 : A => B";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_FAILWITH";
                conclusion = "FAILWITH / d : stack => [FAILED]";
              };
            ];
        }
  | I_GE ->
      Instruction
        {
          syntax = "GE";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Check that the top of the stack is greater than or equal to zero";
          descr_long =
            Some
              {|The ``GE`` instruction consumes an integer and leaves ``True``
on the stack if it is greater than or equal to ``0`` and ``False`` otherwise.

It is typically composed with ``COMPARE``: the instruction sequence
``COMPARE; GE`` leaves ``True`` on the stack if the first stack
element is greater than or equal to the second, and ``False``
otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_GE";
                conclusion = "ctx :- GE :: int : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z >= 0"];
                name = "bs_GE__tt";
                conclusion = "GE / z : S => True : S";
              };
              {
                premisses = ["z < 0"];
                name = "bs_GE__ff";
                conclusion = "GE / z : S => False : S";
              };
            ];
        }
  | I_GET ->
      Instructions
        [
          {
            syntax = "GET";
            category = Data_structure;
            since_proto = AlphaI;
            modified_in_proto = [];
            descr_short = "Access an element in a ``map`` or ``big_map``";
            descr_long =
              Some
                {|The instruction ``GET`` consumes a key and a ``map`` or ``big_map`` and returns an
optional value: ``None`` if the key is not present in the data structure,
and ``Some v`` if it is present and mapped to ``v``.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_GET__map";
                  conclusion =
                    "ctx :- GET :: kty : map kty vty : A => option vty : A";
                };
                {
                  premisses = [];
                  name = "t_instr_GET__big_map";
                  conclusion =
                    "ctx :- GET :: kty : big_map kty vty : A => option vty : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_GET__empty";
                  conclusion = "GET / x : {} : S => None : S";
                };
                {
                  premisses =
                    [
                      "COMPARE / x : k : [] => 1 : []";
                      "GET / x : m : S => opt_y : S";
                    ];
                  name = "bs_GET__later";
                  conclusion = "GET / x : { Elt k v ; < m > } : S => opt_y : S";
                };
                {
                  premisses = ["COMPARE / x : k : [] => 0 : []"];
                  name = "bs_GET__now";
                  conclusion = "GET / x : { Elt k v ; < m > } : S => Some v : S";
                };
                {
                  premisses = ["COMPARE / x : k : [] => - 1 : []"];
                  name = "bs_GET__nexists";
                  conclusion = "GET / x : { Elt k v ; < m > } : S => None : S";
                };
              ];
          };
          {
            syntax = "GET ``n``";
            category = Data_structure;
            since_proto = Edo;
            modified_in_proto = [];
            descr_short = "Access an element or a sub comb in a right comb";
            descr_long =
              Some
                {|The nodes of a right comb of size ``n`` are canonically numbered as follows:

::

       0
     /   \
   1       2
         /   \
       3       4
             /   \
           5       ...
                        2n-4
                      /      \
                 2n-3          2n-2


Or in plain English:

  - The root is numbered with 0,
  - The left child of the node numbered by ``k`` is numbered by ``k+1``, and
  - The right child of the node numbered by ``k`` is numbered by ``k+2``.

The ``GET k`` instruction accesses the node numbered by ``k``. In
particular, for a comb of size ``n``, the ``n-1`` first elements are
accessed by ``GET 1``, ``GET 3``, ..., and ``GET (2n-1)`` and the last
element is accessed by ``GET (2n)``.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_GETN__0";
                  conclusion = "ctx :- GET ( 0 ) :: ty : A => ty : A";
                };
                {
                  premisses = [];
                  name = "t_instr_GETN__even";
                  conclusion =
                    "ctx :- GET ( 2 * n ) :: pair ty0 .. tyN ty' : A => ty' : A";
                };
                {
                  premisses = [];
                  name = "t_instr_GETN__odd";
                  conclusion =
                    "ctx :- GET ( 2 * n + 1 ) :: pair ty0 .. tyN ty' ty'' : A \
                     => ty' : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_GETN__0";
                  conclusion = "GET 0 / d : S => d : S";
                };
                {
                  premisses = [];
                  name = "bs_GETN__even";
                  conclusion = "GET ( 2 * n ) / Pair d0 .. dN d' : S => d' : S";
                };
                {
                  premisses = [];
                  name = "bs_GETN__odd";
                  conclusion =
                    "GET ( 2 * n + 1 ) / Pair d0 .. dN d' d'' : S => d' : S";
                };
              ];
          };
        ]
  | I_GET_AND_UPDATE ->
      Instruction
        {
          syntax = "GET_AND_UPDATE";
          category = Data_structure;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short =
            "A combination of the ``GET`` and ``UPDATE`` instructions";
          descr_long =
            Some
              {|This instruction is similar to ``UPDATE`` but it also returns the
value that was previously stored in the ``map`` or ``big_map`` at
that key, as ``GET`` would have done.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_GET_AND_UPDATE__map";
                conclusion =
                  "ctx :- GET_AND_UPDATE :: kty : option vty : map kty vty : A \
                   => option vty : map kty vty : A";
              };
              {
                premisses = [];
                name = "t_instr_GET_AND_UPDATE___big_map";
                conclusion =
                  "ctx :- GET_AND_UPDATE :: kty : option vty : big_map kty vty \
                   : A => option vty : big_map kty vty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_GET_AND_UPDATE__empty_none";
                conclusion =
                  "GET_AND_UPDATE / x : None : {} : S => None : {} : S";
              };
              {
                premisses = [];
                name = "bs_GET_AND_UPDATE__empty_some";
                conclusion =
                  "GET_AND_UPDATE / x : Some y : {} : S => None : { Elt x y } \
                   : S";
              };
              {
                premisses =
                  [
                    "COMPARE / x : k : [] => 1 : []";
                    "GET_AND_UPDATE / x : opt_y : m : S => opt_y' : m' : S";
                  ];
                name = "bs_GET_AND_UPDATE__later";
                conclusion =
                  "GET_AND_UPDATE / x : opt_y : { Elt k v ; < m > } : S => \
                   opt_y' : { Elt k v ; < m' > } : S";
              };
              {
                premisses = ["COMPARE / x : k : [] => 0 : []"];
                name = "bs_GET_AND_UPDATE__now_none";
                conclusion =
                  "GET_AND_UPDATE / x : None : { Elt k v ; < m > } : S => Some \
                   v : m : S";
              };
              {
                premisses = ["COMPARE / x : k : [] => 0 : []"];
                name = "bs_GET_AND_UPDATE__now_some";
                conclusion =
                  "GET_AND_UPDATE / x : Some y : { Elt k v ; < m > } : S => \
                   Some v : { Elt k y ; < m > } : S";
              };
              {
                premisses = ["COMPARE / x : k : [] => - 1 : []"];
                name = "bs_GET_AND_UPDATE__nexists_none";
                conclusion =
                  "GET_AND_UPDATE / x : None : { Elt k v ; < m > } : S => None \
                   : { Elt k v ; < m > } : S";
              };
              {
                premisses = ["COMPARE / x : k : [] => - 1 : []"];
                name = "bs_GET_AND_UPDATE__nexists_some";
                conclusion =
                  "GET_AND_UPDATE / x : Some y : { Elt k v ; < m > } : S => \
                   None : { Elt x y ; < { Elt k v ; < m > } > } : S";
              };
            ];
        }
  | I_GT ->
      Instruction
        {
          syntax = "GT";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Check that the top of the stack is greater than zero";
          descr_long =
            Some
              {|The ``GT`` instruction consumes an integer and leaves ``True``
on the stack if it is greater than ``0`` and ``False`` otherwise.

It is typically composed with ``COMPARE``: the instruction sequence
``COMPARE; GT`` leaves ``True`` on the stack if the first stack
element is greater than the second, and ``False`` otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_GT";
                conclusion = "ctx :- GT :: int : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z > 0"];
                name = "bs_GT__tt";
                conclusion = "GT / z : S => True : S";
              };
              {
                premisses = ["z <= 0"];
                name = "bs_GT__ff";
                conclusion = "GT / z : S => False : S";
              };
            ];
        }
  | I_HASH_KEY ->
      Instruction
        {
          syntax = "HASH_KEY";
          category = Crypto;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Compute the Base58Check of a public key";
          descr_long =
            Some
              {|The ``HASH_KEY`` instruction computes the
`Base58Check <https://en.bitcoin.it/wiki/Base58Check>`_ of a public
key.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_HASH_KEY";
                conclusion = "ctx :- HASH_KEY :: key : A => key_hash : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_HASH_KEY";
                conclusion = "HASH_KEY / s : S => hash_key s : S";
              };
            ];
        }
  | I_IF ->
      Instruction
        {
          syntax = "IF ``bt`` ``bf``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Conditional branching";
          descr_long =
            Some
              {|The ``IF bt bf`` instruction consumes a stack whose top element
``b`` is of type ``bool`` and an arbitrary remaining stack
``S``.

This instruction executes the ``bt`` branch if ``b`` is
``True``, and the ``bf`` branch otherwise.

Note that both branches must return a stack of the same type.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses =
                  ["ctx :- instr1 :: A => B"; "ctx :- instr2 :: A => B"];
                name = "t_instr_IF";
                conclusion = "ctx :- IF instr1 instr2 :: bool : A => B";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["i1 / S => S'"];
                name = "bs_IF__tt";
                conclusion = "IF i1 i2 / True : S => S'";
              };
              {
                premisses = ["i2 / S => S'"];
                name = "bs_IF__ff";
                conclusion = "IF i1 i2 / False : S => S'";
              };
            ];
        }
  | I_IF_CONS ->
      Instruction
        {
          syntax = "IF_CONS ``bt`` ``bf``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Inspect a list";
          descr_long =
            Some
              {|The ``IF_CONS instr1 instr2`` instruction consumes a stack whose top
element ``l`` has a list type ``list ty1`` and an arbitrary
remaining stack ``S``.

If the list ``l`` has at least one element ``d`` followed by (a
possibly empty) list ``tl``, then the ``instr1`` branch is executed
on the stack ``d : tl : S``.  Otherwise, the ``instr2`` branch is
executed on the stack ``S``.

Note that both branches must return a stack of the same type.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses =
                  [
                    "ctx :- instr1 :: ty : list ty : A => B";
                    "ctx :- instr2 :: A => B";
                  ];
                name = "t_instr_IF_CONS";
                conclusion = "ctx :- IF_CONS instr1 instr2 :: list ty : A => B";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["body2 / S => S'"];
                name = "bs_IF_CONS__nil";
                conclusion = "IF_CONS instr1 instr2 / {} : S => S'";
              };
              {
                premisses = ["instr1 / d : tl : S => S'"];
                name = "bs_IF_CONS__cons";
                conclusion = "IF_CONS instr1 instr2 / { d ; < tl > } : S => S'";
              };
            ];
        }
  | I_IF_LEFT ->
      Instruction
        {
          syntax = "IF_LEFT ``bt`` ``bf``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Inspect a value of a union";
          descr_long =
            Some
              {|The ``IF_LEFT instr1 instr2`` instruction consumes a stack whose top
element ``v`` has an union type ``or ty1 ty2`` and an arbitrary
remaining stack ``S``.

If the union ``v`` stack is ``Left d1``, then the ``instr1`` branch
is executed on the stack ``d1 : S``.  If it is ``Right d2``,
then the ``instr2`` branch is executed on the stack ``d2 : S``.

Note that both branches must return a stack of the same type.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses =
                  [
                    "ctx :- instr1 :: ty1 : A => B";
                    "ctx :- instr2 :: ty2 : A => B";
                  ];
                name = "t_instr_IF_LEFT";
                conclusion =
                  "ctx :- IF_LEFT instr1 instr2 :: or ty1 ty2 : A => B";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["instr1 / d1 : S => S'"];
                name = "bs_IF_LEFT__left";
                conclusion = "IF_LEFT instr1 instr2 / ( Left d1 ) : S => S'";
              };
              {
                premisses = ["instr2 / d2 : S => S'"];
                name = "bs_IF_LEFT__right";
                conclusion = "IF_LEFT instr1 instr2 / ( Right d2 ) : S => S'";
              };
            ];
        }
  | I_IF_NONE ->
      Instruction
        {
          syntax = "IF_NONE ``bt`` ``bf``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Inspect an optional value";
          descr_long =
            Some
              {|The ``IF_NONE instr1 instr2`` instruction consumes a stack whose top
element ``v`` has an option type ``option ty1`` and an arbitrary
remaining stack ``S``.

If the optional value ``v`` is ``None``, then the ``instr1``
branch is executed on the stack ``S``.  If ``v`` is
``Some d``, then the ``instr2`` branch is executed on the stack
``d : S``.

Note that both branches must return a stack of the same type.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses =
                  ["ctx :- instr1 :: A => B"; "ctx :- instr2 :: ty1 : A => B"];
                name = "t_instr_IF_NONE";
                conclusion =
                  "ctx :- IF_NONE instr1 instr2 :: option ty1 : A => B";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["instr1 / S => S'"];
                name = "bs_IF_NONE__none";
                conclusion = "IF_NONE instr1 instr2 / None : S => S'";
              };
              {
                premisses = ["instr2 / d : S => S'"];
                name = "bs_IF_NONE__some";
                conclusion = "IF_NONE instr1 instr2 / ( Some d ) : S => S'";
              };
            ];
        }
  | I_IMPLICIT_ACCOUNT ->
      Instruction
        {
          syntax = "IMPLICIT_ACCOUNT";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Create an implicit account";
          descr_long =
            Some
              {|Push on the stack the contract value corresponding to the
`implicit account <http://tezos.gitlab.io/user/glossary.html#implicit-account>`_
of a public key hash. These contracts always have type ``unit``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_IMPLICIT_ACCOUNT";
                conclusion =
                  "ctx :- IMPLICIT_ACCOUNT :: key_hash : A => contract unit : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_IMPLICIT_ACCOUNT";
                conclusion =
                  "IMPLICIT_ACCOUNT / s : S => implicit_account s : S";
              };
            ];
        }
  | I_INT ->
      Instruction
        {
          syntax = "INT";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Convert a natural number or a BLS12-381 field element to an \
             integer";
          descr_long =
            Some
              {|For natural numbers, ``INT`` is the identity cast from ``nat``
to ``int``.  For BLS12-381 field elements, the returned value is
always between ``0`` (inclusive) and the order of the BLS12-381 field
(exclusive).
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_INT__nat";
                conclusion = "ctx :- INT :: nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_INT__bls12_381_fr";
                conclusion = "ctx :- INT :: bls12_381_fr : A => int : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_INT";
                conclusion = "INT / z : S => z : S";
              };
            ];
        }
  | I_ISNAT ->
      Instruction
        {
          syntax = "ISNAT";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Convert a non-negative integer to a natural number";
          descr_long =
            Some
              {|The ``ISNAT`` instruction consumes an integer ``z`` and returns
a value of type ``option nat``.  If the integer is non-negative,
``Some n`` is returned, where ``n`` is equal to ``z`` but
represented as a natural number. Otherwise, ``None`` is
returned.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_ISNAT";
                conclusion = "ctx :- ISNAT :: int : A => option nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z >= 0"];
                name = "bs_ISNAT__ok";
                conclusion = "ISNAT / z : S => Some ( tonat z ) : S";
              };
              {
                premisses = ["z < 0"];
                name = "bs_ISNAT__fail";
                conclusion = "ISNAT / z : S => None : S";
              };
            ];
        }
  | I_ITER ->
      Instruction
        {
          syntax = "ITER ``instr``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Iterate over a ``set``, ``list`` or ``map``";
          descr_long =
            Some
              {|
Iterate on a ``set``, ``list`` or ``map``.

Consume a structure by applying the ``instr`` expression to each of its
elements:

  - In the case of a ``list`` or ``set`` of elements of type ``ty1``, ``instr`` is applied to each
    element, and must thus have the type ``ty1 : A => A``.
  - In the case of a ``map`` of keys of type ``kty`` and values of type ``vty``, ``instr`` is
    applied to each binding ``k`` to value ``v`` in the form of a pair ``Pair k
    v``. Thus, ``instr`` must have the type ``pair kty vty : A => A``.

In each case, ``instr`` has access to and can modify the underlying stack.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = ["ctx :- instr :: ty : A => A"];
                name = "t_instr_ITER__list";
                conclusion = "ctx :- ITER instr :: list ty : A => A";
              };
              {
                premisses = ["ctx :- instr :: cty : A => A"];
                name = "t_instr_ITER__set";
                conclusion = "ctx :- ITER instr :: set cty : A => A";
              };
              {
                premisses = ["ctx :- instr :: ( pair kty vty ) : A => A"];
                name = "t_instr_ITER__map";
                conclusion = "ctx :- ITER instr :: map kty vty : A => A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_ITER__set_nil";
                conclusion = "ITER instr / {} : S => S";
              };
              {
                premisses = ["instr ; ITER instr / x : tl : S => S'"];
                name = "bs_ITER__set_cons";
                conclusion = "ITER instr / { x ; < tl > } : S => S'";
              };
              {
                premisses = [];
                name = "bs_ITER__map_nil";
                conclusion = "ITER instr / {} : S => S";
              };
              {
                premisses = ["instr ; ITER instr / ( Pair k v ) : m : S => S'"];
                name = "bs_ITER__map_cons";
                conclusion = "ITER instr / { Elt k v ; < m > } : S => S'";
              };
              {
                premisses = ["instr ; ITER instr / d : tl : S => S'"];
                name = "bs_ITER__list_cons";
                conclusion = "ITER instr / { d ; < tl > } : S => S'";
              };
              {
                premisses = [];
                name = "bs_ITER__list_nil";
                conclusion = "ITER instr / {} : S => S";
              };
            ];
        }
  | I_JOIN_TICKETS ->
      Instruction
        {
          syntax = "JOIN_TICKETS";
          category = Tickets;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Join two tickets into one";
          descr_long =
            Some
              {|The inverse of ``SPLIT_TICKET``. Delete the given tickets and create a ticket with an amount equal to the
sum of the amounts of the input tickets.
(This can be used to consolidate UTXOs.)
Return ``None`` iff the input tickets have a different ticketer or content.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_JOIN_TICKETS";
                conclusion =
                  "ctx :- JOIN_TICKETS :: pair ( ticket cty ) ( ticket cty ) : \
                   A => option ( ticket cty ) : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_JOIN_TICKETS__some";
                conclusion =
                  "JOIN_TICKETS / Pair ( Pair s x n1 ) ( Pair s x n2 ) : S => \
                   Some ( Pair s x ( n1 + n2 ) ) : S";
              };
              {
                premisses = ["s1 <> s2"];
                name = "bs_JOIN_TICKETS__none_ticketer";
                conclusion =
                  "JOIN_TICKETS / Pair ( Pair s1 x1 n1 ) ( Pair s2 x2 n2 ) : S \
                   => None : S";
              };
              {
                premisses = ["x1 <> x2"];
                name = "bs_JOIN_TICKETS__none_content";
                conclusion =
                  "JOIN_TICKETS / Pair ( Pair s1 x1 n1 ) ( Pair s2 x2 n2 ) : S \
                   => None : S";
              };
            ];
        }
  | I_KECCAK ->
      Instruction
        {
          syntax = "KECCAK";
          category = Crypto;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Compute a Keccak-256 cryptographic hash";
          descr_long =
            Some
              {|Compute the cryptographic hash of the top of the stack using the Keccak-256 cryptographic hash function.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_KECCAK";
                conclusion = "ctx :- KECCAK :: bytes : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_KECCAK";
                conclusion = "KECCAK / byt : S => hash_keccak byt : S";
              };
            ];
        }
  | I_LAMBDA ->
      Instruction
        {
          syntax = "LAMBDA ``ty1`` ``ty1`` ``instr``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push a lambda onto the stack";
          descr_long =
            Some
              {|Push a lambda with parameter type ``ty1``, return type ``ty2`` and body ``instr``
onto the stack.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = ["None :- instr :: ty1 : [] => ty2 : []"];
                name = "t_instr_LAMBDA";
                conclusion =
                  "ctx :- LAMBDA ty1 ty2 instr :: A => lambda ty1 ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_LAMBDA";
                conclusion =
                  "LAMBDA ty1 ty2 instr / S => { instr : ty1 -> ty2 } : S";
              };
            ];
        }
  | I_LE ->
      Instruction
        {
          syntax = "LE";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Check that the top of the stack is less than or equal to zero";
          descr_long =
            Some
              {|The ``LE`` instruction consumes an integer and leaves ``True``
on the stack if it is less than or equal to ``0`` or ``False`` otherwise.

It typically follows a ``COMPARE`` instruction. The sequence of instructions
``COMPARE; LE`` leaves ``True`` on the stack if the first stack
element is less than or equal to the second, and ``False`` otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_LE";
                conclusion = "ctx :- LE :: int : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z <= 0"];
                name = "bs_LE__tt";
                conclusion = "LE / z : S => True : S";
              };
              {
                premisses = ["z > 0"];
                name = "bs_LE__ff";
                conclusion = "LE / z : S => False : S";
              };
            ];
        }
  | I_LEFT ->
      Instruction
        {
          syntax = "LEFT ``ty2``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Wrap a value in a union (left case)";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_LEFT";
                conclusion = "ctx :- LEFT ty2 :: ty1 : A => or ty1 ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_LEFT";
                conclusion = "LEFT ty2 / v : S => ( Left v ) : S";
              };
            ];
        }
  | I_LEVEL ->
      Instruction
        {
          syntax = "LEVEL";
          category = Blockchain;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Push the current block level";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_LEVEL";
                conclusion = "ctx :- LEVEL :: A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_LEVEL";
                conclusion = "LEVEL / S => level : S";
              };
            ];
        }
  | I_LOOP ->
      Instruction
        {
          syntax = "LOOP ``instr``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "A generic loop";
          descr_long =
            Some
              {|
The instruction ``LOOP`` consumes a stack ``b : S`` of type
``bool : A``, i.e. where ``b`` is boolean and the rest of the
stack is of any type ``A``. The body of the loop, ``instr``, is
executed as long as ``b`` is ``True``. The body has access to the stack ``S``
but must produce a stack of type ``bool : A``. If ``b`` is
``False``, then the loop is terminated with the resulting stack ``S``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = ["ctx :- instr :: A => bool : A"];
                name = "t_instr_LOOP";
                conclusion = "ctx :- LOOP instr :: bool : A => A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["instr ; LOOP instr / S => S'"];
                name = "bs_LOOP__tt";
                conclusion = "LOOP instr / True : S => S'";
              };
              {
                premisses = [];
                name = "bs_LOOP__ff";
                conclusion = "LOOP instr / False : S => S";
              };
            ];
        }
  | I_LOOP_LEFT ->
      Instruction
        {
          syntax = "LOOP_LEFT ``instr``";
          category = Control_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Loop with accumulator";
          descr_long =
            Some
              {|The ``LOOP_LEFT body`` instruction executes ``body`` as long
as the top element of the stack is ``(Left a)``. The ``body``
of the loop must consume a value of type ``a`` and produce a
value of type ``(or a b)``.

If the top element is ``(Right b)``, at the beginning of the loop or at
the end of an iteration, then the loop is terminated and this value is
left on the top of the stack.
|};
          examples =
            [
              {
                name = "Sum list";
                description =
                  {|This contract reverses the list of strings passed by parameter and stores it.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/loop_left.tz";
                input = "{ \"a\" ; \"b\" ; \"c\" }";
                initial_storage = "{}";
                final_storage = "{ \"c\" ; \"b\" ; \"a\" }";
              };
            ];
          typing_rules =
            [
              {
                premisses = ["ctx :- instr :: ty1 : A => or ty1 ty2 : A"];
                name = "t_instr_LOOP_LEFT";
                conclusion =
                  "ctx :- LOOP_LEFT instr :: or ty1 ty2 : A => ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["i1 ; LOOP_LEFT i1 / d : S => S'"];
                name = "bs_LOOP_LEFT__tt";
                conclusion = "LOOP_LEFT i1 / Left d : S => S'";
              };
              {
                premisses = [];
                name = "bs_LOOP_LEFT__ff";
                conclusion = "LOOP_LEFT i1 / Right d : S => d : S'";
              };
            ];
        }
  | I_LSL ->
      Instruction
        {
          syntax = "LSL";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Logically left shift a natural number";
          descr_long =
            Some
              {|
The ``LSL`` instruction consumes two natural numbers and produces
the first number logically left-shifted by second number.

This instruction is only defined if the second number is less
than or equal to 256.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_LSL";
                conclusion = "ctx :- LSL :: nat : nat : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z2 <= 256"];
                name = "bs_LSL";
                conclusion = "LSL / z1 : z2 : S => ( z1 << z2 ) : S";
              };
              {
                premisses = ["z2 > 256"];
                name = "bs_LSL__fail";
                conclusion = "LSL / z1 : z2 : S => [FAILED]";
              };
            ];
        }
  | I_LSR ->
      Instruction
        {
          syntax = "LSR";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Logically right shift a natural number";
          descr_long =
            Some
              {|The ``LSR`` instruction consumes two natural numbers and produces
the first number logically right-shifted by second number.

This instruction is only defined if the second number is less than or equal to 256.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_LSR";
                conclusion = "ctx :- LSR :: nat : nat : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_LSR";
                conclusion = "LSR / z1 : z2 : S => ( z1 >> z2 ) : S";
              };
            ];
        }
  | I_LT ->
      Instruction
        {
          syntax = "LT";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Check that the top of the stack is less than zero";
          descr_long =
            Some
              {|The ``LT`` instruction consumes an integer and leaves ``True``
on the stack if it is less than ``0`` and ``False`` otherwise.

It is typically composed with ``COMPARE``: the instruction sequence
``COMPARE; LT`` leaves ``True`` on the stack if the first stack
element is less than the second, and ``False`` otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_LT";
                conclusion = "ctx :- LT :: int : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["z < 0"];
                name = "bs_LT__tt";
                conclusion = "LT / z : S => True : S";
              };
              {
                premisses = ["z >= 0"];
                name = "bs_LT__ff";
                conclusion = "LT / z : S => False : S";
              };
            ];
        }
  | I_MAP ->
      Instruction
        {
          syntax = "MAP ``instr``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Apply ``instr`` to each element of a ``list`` or ``map``.";
          descr_long =
            Some
              {|
Map over a ``list`` or ``map``.

Update a structure by applying the ``instr`` expression to each
of its elements:

  - In the case of a ``list`` of elements of type ``ty1``, ``instr`` is applied to each
    element, and must thus have the type ``ty1 : A => ty2 : A``.
  - In the case of a ``map`` of keys of type ``kty`` and values of type ``ty1``, ``instr`` is
    applied to each binding ``k`` to value ``v`` in the form of a pair ``Pair k
    v``. Thus, ``instr`` must have the type ``pair kty ty1 : A => ty2 : A``.

In each case, ``instr`` has access to and can modify the
underlying stack.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = ["ctx :- instr :: ty : A => ty2 : A"];
                name = "t_instr_MAP__list";
                conclusion = "ctx :- MAP instr :: list ty : A => list ty2 : A";
              };
              {
                premisses = ["ctx :- instr :: ( pair kty ty1 ) : A => ty2 : A"];
                name = "t_instr_MAP__map";
                conclusion =
                  "ctx :- MAP instr :: map kty ty1 : A => map kty ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_MAP__list_nil";
                conclusion = "MAP instr / {} : S => {} : S";
              };
              {
                premisses =
                  ["instr / d : S => d' : S"; "MAP instr / tl : S => tl' : S"];
                name = "bs_MAP__list_cons";
                conclusion =
                  "MAP instr / { d ; < tl > } : S => { d' ; < tl' > } : S";
              };
              {
                premisses = [];
                name = "bs_MAP__map_nil";
                conclusion = "MAP body / {} : S => {} : S";
              };
              {
                premisses =
                  [
                    "body / ( Pair k v ) : S => v' : S";
                    "MAP body / m : S => m' : S";
                  ];
                name = "bs_MAP__map_cons";
                conclusion =
                  "MAP body / { Elt k v ; < m > } : S => { Elt k v' ; < m' > } \
                   : S";
              };
            ];
        }
  | I_MEM ->
      Instruction
        {
          syntax = "MEM";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Check for the presence of a binding for a key in a ``map``, \
             ``set`` or ``big_map``";
          descr_long =
            Some
              {|The instruction ``MEM`` consumes a value and a data structure of
type ``map``, ``set`` or ``big_map``.

For ``map`` and ``big_map``, ``MEM`` returns ``True`` if the
value is a bound key in the data structure, and ``False``
otherwise.

For ``set``, ``True`` is returned if the value is a member of
the ``set``, and ``False`` otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_MEM__set";
                conclusion = "ctx :- MEM :: cty : set cty : A => bool : A";
              };
              {
                premisses = [];
                name = "t_instr_MEM__map";
                conclusion = "ctx :- MEM :: kty : map kty vty : A => bool : A";
              };
              {
                premisses = [];
                name = "t_instr_MEM__big_map";
                conclusion =
                  "ctx :- MEM :: kty : big_map kty vty : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_MEM__set_empty";
                conclusion = "MEM / x : {} : S => False : S";
              };
              {
                premisses =
                  [
                    "COMPARE / x : y : [] => 1 : []"; "MEM / x : tl : S => b : S";
                  ];
                name = "bs_MEM__set_later";
                conclusion = "MEM / x : { y ; < tl > } : S => b : S";
              };
              {
                premisses = ["COMPARE / x : y : [] => 0 : []"];
                name = "bs_MEM__set_found";
                conclusion = "MEM / x : { y ; < tl > } : S => True : S";
              };
              {
                premisses = ["COMPARE / x : y : [] => - 1 : []"];
                name = "bs_MEM__set_nexists";
                conclusion = "MEM / x : { y ; < tl > } : S => False : S";
              };
              {
                premisses = [];
                name = "bs_MEM__map_empty";
                conclusion = "MEM / x : {} : S => False : S";
              };
              {
                premisses =
                  ["COMPARE / x : k : [] => 1 : []"; "MEM / x : m : S => b : S"];
                name = "bs_MEM__map_later";
                conclusion = "MEM / x : { Elt k v ; < m > } : S => b : S";
              };
              {
                premisses = ["COMPARE / x : k : [] => 0 : []"];
                name = "bs_MEM__map_now";
                conclusion = "MEM / x : { Elt k v ; < m > } : S => True : S";
              };
              {
                premisses = ["COMPARE / x : k : [] => - 1 : []"];
                name = "bs_MEM__map_nexists";
                conclusion = "MEM / x : { Elt k v ; < m > } : S => False : S";
              };
            ];
        }
  | I_MUL ->
      Instruction
        {
          syntax = "MUL";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Multiply two numerical values";
          descr_long =
            Some
              {|The ``MUL`` instruction consumes two numbers (``int`` or
``nat``) and produces their product.

``MUL`` can also be used to multiply a ``mutez`` with a natural
number. In this case, the operation triggers a run-time error if
the product overflows.

``MUL`` can also be used to multiply a BLS12-381 curve point or
field element by a scalar field element.

Finally, ``MUL`` can multiply together a BLS12-381 field element
and a natural or integer. In particular, field elements can be built from
naturals by multiplying by the unit of ``bls12_381_fr`` using
``PUSH bls12_381_fr 1; MUL``. Note that the product will be computed
using the natural modulo the order of the field.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_MUL__nat_nat";
                conclusion = "ctx :- MUL :: nat : nat : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__nat_int";
                conclusion = "ctx :- MUL :: nat : int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__int_nat";
                conclusion = "ctx :- MUL :: int : nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__int_int";
                conclusion = "ctx :- MUL :: int : int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__mutez_nat";
                conclusion = "ctx :- MUL :: mutez : nat : A => mutez : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__nat_mutez";
                conclusion = "ctx :- MUL :: nat : mutez : A => mutez : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__g1_fr";
                conclusion =
                  "ctx :- MUL :: bls12_381_g1 : bls12_381_fr : A => \
                   bls12_381_g1 : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__g2_fr";
                conclusion =
                  "ctx :- MUL :: bls12_381_g2 : bls12_381_fr : A => \
                   bls12_381_g2 : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__fr_fr";
                conclusion =
                  "ctx :- MUL :: bls12_381_fr : bls12_381_fr : A => \
                   bls12_381_fr : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__nat_fr";
                conclusion =
                  "ctx :- MUL :: nat : bls12_381_fr : A => bls12_381_fr : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__int_fr";
                conclusion =
                  "ctx :- MUL :: int : bls12_381_fr : A => bls12_381_fr : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__fr_nat";
                conclusion =
                  "ctx :- MUL :: bls12_381_fr : nat : A => bls12_381_fr : A";
              };
              {
                premisses = [];
                name = "t_instr_MUL__fr_int";
                conclusion =
                  "ctx :- MUL :: bls12_381_fr : int : A => bls12_381_fr : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_MUL";
                conclusion = "MUL / z1 : z2 : S => ( z1 * z2 ) : S";
              };
            ];
        }
  | I_NEG ->
      Instruction
        {
          syntax = "NEG";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Negate a numerical value";
          descr_long =
            Some
              {|
The ``NEG`` instruction consumes a number and returns its negation.
The input can be any numerical type except ``timestamp`` and ``mutez``.
In particular, ``NEG`` can be used on the BLS12-381 curves and field.
The output has the same type as the input except in the case of ``nat`` where
the output has type ``int``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NEG__nat";
                conclusion = "ctx :- NEG :: nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_NEG__int";
                conclusion = "ctx :- NEG :: int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_NEG__g1";
                conclusion =
                  "ctx :- NEG :: bls12_381_g1 : A => bls12_381_g1 : A";
              };
              {
                premisses = [];
                name = "t_instr_NEG__g2";
                conclusion =
                  "ctx :- NEG :: bls12_381_g2 : A => bls12_381_g2 : A";
              };
              {
                premisses = [];
                name = "t_instr_NEG__fr";
                conclusion =
                  "ctx :- NEG :: bls12_381_fr : A => bls12_381_fr : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_NEG";
                conclusion = "NEG / z : S => - z : S";
              };
            ];
        }
  | I_NEQ ->
      Instruction
        {
          syntax = "NEQ";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Check that the top of the stack is not equal to zero";
          descr_long =
            Some
              {|The ``NEQ`` instruction consumes an integer and leaves ``True``
on the stack if it is not ``0`` and ``False`` otherwise.

It is typically composed with ``COMPARE``: the instruction sequence
``COMPARE; NEQ`` leaves ``True`` on the stack if the two top
stack elements are not equal, and ``False`` otherwise.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NEQ";
                conclusion = "ctx :- NEQ :: int : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_NEQ__ff";
                conclusion = "NEQ / 0 : S => False : S";
              };
              {
                premisses = ["z <> 0"];
                name = "bs_NEQ__tt";
                conclusion = "NEQ / z : S => True : S";
              };
            ];
        }
  | I_NEVER ->
      Instruction
        {
          syntax = "NEVER";
          category = Data_structure;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Close an absurd branch";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NEVER";
                conclusion = "ctx :- NEVER :: never : A => B";
              };
            ];
          semantic_rules = [];
        }
  | I_NIL ->
      Instruction
        {
          syntax = "NIL ``ty1``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push an empty list";
          descr_long =
            Some
              {|
The ``NIL ty1`` instruction produces the empty list of type ``list ty1``.
It is functionally equivalent to ``PUSH (list ty1) {}``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NIL";
                conclusion = "ctx :- NIL ty :: A => list ty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_NIL";
                conclusion = "NIL ty / S => {} : S";
              };
            ];
        }
  | I_NONE ->
      Instruction
        {
          syntax = "NONE ``ty1``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push the absent optional value";
          descr_long =
            Some
              {|
The ``NONE ty1`` instruction produces the
absent optional value ``None`` of type ``option ty1``.

It is functionally equivalent to ``PUSH (option ty1) None``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NONE";
                conclusion = "ctx :- NONE ty :: A => option ty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_NONE";
                conclusion = "NONE ty / S => None : S";
              };
            ];
        }
  | I_NOT ->
      Instruction
        {
          syntax = "NOT";
          category = Logic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Boolean negation and bitwise complement";
          descr_long =
            Some
              {|The ``NOT`` instruction is defined for ``bool``,
``nat`` and ``int``.

For ``bool``, it returns the logical negation of its operand.

For numerical values, it returns the `two's
complement <https://en.wikipedia.org/wiki/Two%27s_complement>`_ as
an ``int``. The return type is ``int`` and not ``nat`` because the sign is
also negated. For instance, the boolean negation of 0 is -1. To
get a natural back, a possibility is to use ``AND`` with an unsigned
mask afterwards.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NOT__bool";
                conclusion = "ctx :- NOT :: bool : A => bool : A";
              };
              {
                premisses = [];
                name = "t_instr_NOT__nat";
                conclusion = "ctx :- NOT :: nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_NOT__int";
                conclusion = "ctx :- NOT :: int : A => int : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_NOT__1";
                conclusion = "NOT / True : S => False : S";
              };
              {
                premisses = [];
                name = "bs_NOT__2";
                conclusion = "NOT / False : S => True : S";
              };
              {
                premisses = [];
                name = "bs_NOT__bit";
                conclusion = "NOT / z : S => ~ z : S";
              };
            ];
        }
  | I_NOW ->
      Instruction
        {
          syntax = "NOW";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push block timestamp";
          descr_long =
            Some
              {|Push the ``timestamp`` of the block whose validation triggered this
execution. This timestamp does not change during the execution of
the contract.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_NOW";
                conclusion = "ctx :- NOW :: A => timestamp : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_NOW";
                conclusion = "NOW / S => now : S";
              };
            ];
        }
  | I_OR ->
      Instruction
        {
          syntax = "OR";
          category = Logic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Boolean and bitwise OR";
          descr_long =
            Some
              {|The instruction ``OR`` is defined on boolean and natural number operands.
In the former case, the result is the logical OR of the operands.
In the latter case, the result is the bitwise OR of the operands.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_OR__bool";
                conclusion = "ctx :- OR :: bool : bool : A => bool : A";
              };
              {
                premisses = [];
                name = "t_instr_OR__nat";
                conclusion = "ctx :- OR :: nat : nat : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_OR__1";
                conclusion = "OR / True : x : S => True : S";
              };
              {
                premisses = [];
                name = "bs_OR__2";
                conclusion = "OR / x : True : S => True : S";
              };
              {
                premisses = [];
                name = "bs_OR__3";
                conclusion = "OR / False : False : S => False : S";
              };
              {
                premisses = [];
                name = "bs_OR__bit";
                conclusion = "OR / z1 : z2 : S => ( z1 | z2 ) : S";
              };
            ];
        }
  | I_PACK ->
      Instruction
        {
          syntax = "PACK";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Serialize data";
          descr_long =
            Some
              {|Serializes any value of packable type to its optimized binary representation, of type ``bytes``.
|};
          examples =
            [
              {
                name = "``PACK`` -- ``UNPACK``";
                description =
                  {|This example packs the left part of the parameter, and
asserts that it is equal to the right part of the parameter.
It then verifies that the right part unpacks to a valid
Michelson value.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/packunpack.tz";
                input =
                  "(Pair (Pair (Pair \"toto\" {3;7;9;1}) {1;2;3}) \
                   0x05070707070100000004746f746f020000000800030007000900010200000006000100020003)";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_PACK";
                conclusion = "ctx :- PACK :: ty : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_PACK";
                conclusion = "PACK / d : S => pack d : S";
              };
            ];
        }
  | I_PAIR ->
      Instructions
        [
          {
            syntax = "PAIR";
            category = Data_structure;
            since_proto = AlphaI;
            modified_in_proto = [];
            descr_short = "Build a pair from the stack's top two elements";
            descr_long = None;
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_PAIR";
                  conclusion =
                    "ctx :- PAIR :: ty1 : ty2 : A => pair ty1 ty2 : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_PAIR";
                  conclusion = "PAIR / d1 : d2 : S => ( Pair d1 d2 ) : S";
                };
              ];
          };
          {
            syntax = "PAIR ``n``";
            category = Data_structure;
            since_proto = Edo;
            modified_in_proto = [];
            descr_short =
              "Fold ``n`` values on the top of the stack into a right comb";
            descr_long =
              Some
                {|Fold ``n`` values on the top of the stack into a right comb. ``PAIR 0`` and ``PAIR 1`` are rejected. ``PAIR 2`` is equivalent to ``PAIR``.
|};
            examples =
              [
                {
                  name = "Demonstration of n-ary ``PAIR``";
                  description =
                    {|This contract demonstrates the use of the ``PAIR`` instruction
with an arity of 4. This contract ignores both its parameter and
storage and uses ``PAIR 4`` to simultaneously build the final
storage (a comb of size 3) and pair it with an empty list of
operations to conform to the Michelson call convention. Indeed,
when the storage is a comb of 3 nats, the contract code must
end with a stack of type ``pair (list operation) (pair nat nat nat)``
which is exactly the same type as ``pair (list operation) nat nat nat``.
|};
                  path =
                    "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/comb.tz";
                  input = "Unit";
                  initial_storage = "(Pair 4 5 6)";
                  final_storage = "(Pair 1 2 3)";
                };
              ];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_PAIRN";
                  conclusion =
                    "ctx :- PAIR n :: ty1 : .... : tyN : A => pair ty1 .... \
                     tyN : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_PAIRN";
                  conclusion =
                    "PAIR n / d1 : .... : dN : S => ( Pair d1 .... dN ) : S";
                };
              ];
          };
        ]
  | I_PAIRING_CHECK ->
      Instruction
        {
          syntax = "PAIRING_CHECK";
          category = Crypto;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Check a BLS12-381 pairing";
          descr_long =
            Some
              {|Verify that the product of pairings of the given list of points is equal to 1
in the field Fq12. Returns ``True`` if the list is empty.
This instruction can be used to verify if two pairings P1 and P2 are equal by
verifying ``P1 * P2^(-1) = 1``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_PAIRING_CHECK";
                conclusion =
                  "ctx :- PAIRING_CHECK :: list ( pair bls12_381_g1 \
                   bls12_381_g2 ) : A => bool : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_PAIRING_CHECK__empty";
                conclusion = "PAIRING_CHECK / {} : S => True : S";
              };
              {
                premisses = ["bls12_381_pairing_check ( l ) = b"];
                name = "bs_PAIRING_CHECK__l";
                conclusion = "PAIRING_CHECK / l : S => b : S";
              };
            ];
        }
  | I_PUSH ->
      Instruction
        {
          syntax = "PUSH ``ty`` ``x``";
          category = Stack;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push a constant value of a given type onto the stack";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = ["ctx :- x :: ty1"];
                name = "t_instr_PUSH";
                conclusion = "ctx :- PUSH ty x :: A => ty1 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_PUSH";
                conclusion = "PUSH ty d / S => d : S";
              };
            ];
        }
  | I_READ_TICKET ->
      Instruction
        {
          syntax = "READ_TICKET";
          category = Tickets;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short =
            "Retrieve the information stored in a ticket. Also return the \
             ticket.";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_READ_TICKET";
                conclusion =
                  "ctx :- READ_TICKET :: ticket cty : A => pair address cty \
                   nat : ticket cty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_READ_TICKET";
                conclusion =
                  "READ_TICKET / Pair s x n : S => Pair s x n : Pair s x n : S";
              };
            ];
        }
  | I_RIGHT ->
      Instruction
        {
          syntax = "RIGHT ``ty1``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Wrap a value in a union (right case)";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_RIGHT";
                conclusion = "ctx :- RIGHT ty1 :: ty2 : A => or ty1 ty2 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_RIGHT";
                conclusion = "RIGHT ty1 / v : S => ( Right v ) : S";
              };
            ];
        }
  | I_SAPLING_EMPTY_STATE ->
      Instruction
        {
          syntax = "SAPLING_EMPTY_STATE ``ms``";
          category = Crypto;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Pushes an empty Sapling state on the stack";
          descr_long =
            Some
              {|``SAPLING_EMPTY_STATE ms`` pushes the empty Sapling state (i.e. no one can spend tokens from it)
with memo size ``ms``.

Please see the `Sapling integration <https://tezos.gitlab.io/008/sapling.html>`_
page for a more comprehensive description of the Sapling protocol.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SAPLING_EMPTY_STATE";
                conclusion =
                  "ctx :- SAPLING_EMPTY_STATE ms :: A => sapling_state ms : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SAPLING_EMPTY_STATE";
                conclusion = "SAPLING_EMPTY_STATE n / S => {} : S";
              };
            ];
        }
  | I_SAPLING_VERIFY_UPDATE ->
      Instruction
        {
          syntax = "SAPLING_VERIFY_UPDATE";
          category = Crypto;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Verify and apply a transaction on a Sapling state";
          descr_long =
            Some
              {|``SAPLING_VERIFY_UPDATE`` takes a sapling transaction and a sapling state and returns an
option type that is ``Some (updated
state and a balance)`` if the transaction is correct, ``None`` otherwise.
A transaction has a list of inputs, outputs, a signature, a balance,
and the root of the Merkle tree containing its inputs.
The verification part checks the zero-knowledge proofs of all inputs
and outputs of the transaction, which guarantees several correctness properties.
It also checks a (randomised) signature associated with each input
(which guarantees that the owner forged the transaction), and the
signature that binds the whole transaction together and guarantees the
correctness of the balance.
All the signatures are over the hash of the data that we wish to sign
and the hash function used is BLAKE2B, prefixed with the anti-replay string.
The anti-replay string is the concatenation of the chain identifier and
the smart contract address. The same string has to be used by the client for
signing.

``SAPLING_VERIFY_UPDATE`` also checks that the root of the Merkle tree appears in
one of the past states and that the nullifiers are not already
present (i.e. no double spending is happening).
If one of the checks fails the instruction returns ``None``.

Otherwise the instruction adds the nullifiers given with each inputs to the new state
and adds the outputs to the Merkle tree, which will produce a new root.
It should be noted that it is possible to generate transactions
referring to an old root, as long as the inputs used were present in
the Merkle tree with that root and were not spent after.
In particular the protocol keeps 120 previous roots and guarantees
that roots are updated at most once per block.
Considering that one block is added to the chain every minute and that each block contains at least
one call to the same contract, a client has 2 hours to have its
transaction accepted before it is considered invalid.

The nullifiers are stored in a set. The ciphertexts and other relevant
information linked to the commitment of the Merkle tree are
stored in a map indexed by the position of the commitment in the
Merkle tree.

Lastly the instruction pushes the updated state and balance as an ``option``
on the stack.

Please see the `Sapling integration <https://tezos.gitlab.io/008/sapling.html>`_
page for a more comprehensive description of the Sapling protocol.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SAPLING_VERIFY_UPDATE";
                conclusion =
                  "ctx :- SAPLING_VERIFY_UPDATE :: sapling_transaction ms : \
                   sapling_state ms : A => option ( pair int ( sapling_state \
                   ms ) ) : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["sapling_verify_update ( t , s , b , s' ) = True"];
                name = "bs_SAPLING_VERIFY_UPDATE__some";
                conclusion =
                  "SAPLING_VERIFY_UPDATE / t : s : S => Some ( Pair b s' ) : S";
              };
              {
                premisses = ["sapling_verify_update ( t , s , b , s' ) = False"];
                name = "bs_SAPLING_VERIFY_UPDATE__none";
                conclusion = "SAPLING_VERIFY_UPDATE / t : s : S => None : S";
              };
            ];
        }
  | I_SELF ->
      Instruction
        {
          syntax = "SELF";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push the current contract";
          descr_long =
            Some
              {|The ``SELF`` contract pushes the current contract, of type
``contract ty1`` where ``ty1`` is the type of the current
contract.

Note that ``SELF`` is forbidden in lambdas because it cannot be
type-checked; the type of the contract executing the lambda cannot be
known at the point of type-checking the lambda's body. To access the
address of the contract executing a lambda, see ``SELF_ADDRESS``.

Like ``CONTRACT``,
the ``SELF`` instruction has a variant ``SELF %entrypoint``,
that is only well-typed if the current contract has an entrypoint named ``%entrypoint``.
It returns the ``contract ty1`` corresponding to a specific
`entrypoint <http://tezos.gitlab.io/whitedoc/michelson.html#entrypoints>`_
of the current contract, where ``ty1`` is the type of the ``%entrypoint``.
Unlike for ``CONTRACT``, ``SELF %default`` is allowed and is
strictly equal to ``SELF``.

This works as follows:

::

  +----------------------+------------------------------------------+
  |  instruction         | output contract                          |
  +----------------------+------------------------------------------+
  |  SELF                | "addr_of_current_contract"               |
  +----------------------+                                          |
  |  SELF %default       |                                          |
  +----------------------+------------------------------------------+
  |  SELF %A             | "addr_of_current_contract%A" if current  |
  |                      | contract has an entrypoint %A            |
  |                      | (and A <> default)                       |
  +----------------------+------------------------------------------+
|};
          examples =
            [
              {
                name = "Callback self at entrypoint";
                description =
                  {|This contract has two entrypoints: ``have_fun`` and
``default``. The ``default`` entrypoint emits a transfer
token operation that calls back the contract itself, at the
``have_fun`` entrypoint, passing a ``big_map`` as
parameter. The ``have_fun`` entrypoint unthankfully drops
the received big_map.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/big_map_to_self.tz";
                input = "Unit";
                initial_storage = "{}";
                final_storage = "0";
              };
              {
                name = "Self with default entrypoint";
                description =
                  {|This example demonstrates using ``SELF`` with and without entrypoint annotations, as well as the ``default`` entrypoint.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/self_with_default_entrypoint.tz";
                input = "0";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
              {
                name = "Self with entrypoint";
                description =
                  {|This example demonstrates using ``SELF`` with and without entrypoint annotations. In this example, the ``CAST`` noop is used to assert the type of the contract pushed by ``SELF``.|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/self_with_entrypoint.tz";
                input = "Left (Left 0)";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = ["ctx = Some ty"];
                name = "t_instr_SELF";
                conclusion = "ctx :- SELF :: A => contract ty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SELF";
                conclusion = "SELF / S => self : S";
              };
            ];
        }
  | I_SELF_ADDRESS ->
      Instruction
        {
          syntax = "SELF_ADDRESS";
          category = Blockchain;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Push the address of the current contract";
          descr_long =
            Some
              {|Push the address of the current contract. This is
equivalent to ``SELF; ADDRESS`` except that it is allowed in
lambdas.

Note that ``SELF_ADDRESS`` inside a lambda returns the address of the
contract executing the lambda, which can be different from the address
of the contract in which the ``SELF_ADDRESS`` instruction is written.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SELF_ADDRESS";
                conclusion = "ctx :- SELF_ADDRESS :: A => address : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SELF_ADDRESS";
                conclusion = "SELF_ADDRESS / S => address self : S";
              };
            ];
        }
  | I_SENDER ->
      Instruction
        {
          syntax = "SENDER";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Push the contract that initiated the current internal transaction";
          descr_long =
            Some
              {|
Push the contract that initiated the current
internal transaction. It may be the ``SOURCE``, but may
also not if the source sent an order to an intermediate
smart contract, which then called the current contract.

Consider a scenario involving two contracts, ``receiver`` and
``proxy``.  The contract ``proxy``, transfers any amount
received in a call to ``receiver``.  Assume a third
contract ``bootstrap2`` creates a transaction to the ``proxy``
contract sending 99 ꜩ . Then ``proxy`` creates an internal
transaction that calls ``receiver``:

.. image:: static/proxy-receiver.svg
  :alt: Distinction between ``SOURCE`` and ``SENDER``.

In this scenario, the source of the internal transaction (from
``proxy`` to ``receiver``) is ``bootstrap2``, whereas the sender
of that transaction is the ``proxy``. That is, if ``SOURCE`` is
called in ``receiver``, then the address of ``bootstrap2`` is
returned. If ``SENDER`` is called in ``receiver``, then the address
of ``proxy`` is returned.

If instead, ``bootstrap2`` calls ``receiver`` directly, then
``bootstrap2`` would be both source and sender.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SENDER";
                conclusion = "ctx :- SENDER :: A => address : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SENDER";
                conclusion = "SENDER / S => sender : S";
              };
            ];
        }
  | I_SET_DELEGATE ->
      Instruction
        {
          syntax = "SET_DELEGATE";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push a delegation operation";
          descr_long =
            Some
              {|The ``SET_DELEGATE`` is used to add, update or remove a
delegation.  It consumes an operand of type ``option
key_hash``.

Using this instruction is the only way to modify the delegation of a
smart contract. If the parameter is `None` then the delegation of the
current contract is withdrawn. If the contract
has no delegation, then no change occurs.

If the parameter is `Some kh` where `kh` is the
key hash of a registered delegate that is not the current delegate of
the contract, then this operation sets the delegate of the contract to
this registered delegate. The operation fails if `kh` is the current
delegate of the contract or if `kh` is not a registered delegate.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SET_DELEGATE";
                conclusion =
                  "ctx :- SET_DELEGATE :: option key_hash : A => operation : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SET_DELEGATE__set";
                conclusion = "SET_DELEGATE / Some kh : S => set_delegate kh : S";
              };
              {
                premisses = [];
                name = "bs_SET_DELEGATE__remove";
                conclusion = "SET_DELEGATE / None : S => remove_delegation : S";
              };
            ];
        }
  | I_SHA256 ->
      Instruction
        {
          syntax = "SHA256";
          category = Crypto;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Compute a SHA-256 cryptographic hash";
          descr_long =
            Some
              {|Compute the cryptographic hash of the top of the stack using the SHA-256 cryptographic hash function.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SHA256";
                conclusion = "ctx :- SHA256 :: bytes : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SHA256";
                conclusion = "SHA256 / byt : S => hash_sha256 byt : S";
              };
            ];
        }
  | I_SHA3 ->
      Instruction
        {
          syntax = "SHA3";
          category = Crypto;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Compute a SHA3-256 cryptographic hash";
          descr_long =
            Some
              {|Compute the cryptographic hash of the top of the stack using the SHA3-256 cryptographic hash function.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SHA3";
                conclusion = "ctx :- SHA3 :: bytes : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SHA3";
                conclusion = "SHA3 / byt : S => hash_sha3 byt : S";
              };
            ];
        }
  | I_SHA512 ->
      Instruction
        {
          syntax = "SHA512";
          category = Crypto;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Compute a SHA-512 cryptographic hash";
          descr_long =
            Some
              {|Compute the cryptographic hash of the top of the stack using the SHA-512 cryptographic hash function.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SHA512";
                conclusion = "ctx :- SHA512 :: bytes : A => bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SHA512";
                conclusion = "SHA512 / byt : S => hash_sha512 byt : S";
              };
            ];
        }
  | I_SIZE ->
      Instruction
        {
          syntax = "SIZE";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Obtain size of a ``string``, ``list``, ``set``, ``map`` or byte \
             sequence ``bytes``";
          descr_long =
            Some
              {|The ``SIZE`` instruction consumes the
top element of the stack and returns its size (see below) as a ``nat``. It is defined for values of type  ``string``, ``list``, ``set``, ``map`` and byte sequences ``bytes``.

- For a ``string`` value, it returns the number of characters.
- For a ``list``, it returns the number of elements.
- For a ``set``, it returns the number of elements.
- For a ``map``, it returns the number of key-value pairs.
- For a byte sequence ``bytes``, it returns the number of bytes in the sequence.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SIZE__set";
                conclusion = "ctx :- SIZE :: set cty : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_SIZE__map";
                conclusion = "ctx :- SIZE :: map kty vty : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_SIZE__list";
                conclusion = "ctx :- SIZE :: list ty : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_SIZE__string";
                conclusion = "ctx :- SIZE :: string : A => nat : A";
              };
              {
                premisses = [];
                name = "t_instr_SIZE__bytes";
                conclusion = "ctx :- SIZE :: bytes : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SIZE__string";
                conclusion = "SIZE / s : S => ( length s ) : S";
              };
              {
                premisses = [];
                name = "bs_SIZE__bytes";
                conclusion = "SIZE / byt : S => ( length byt ) : S";
              };
              {
                premisses = [];
                name = "bs_SIZE__set_nil";
                conclusion = "SIZE / {} : S => 0 : S";
              };
              {
                premisses = ["SIZE / tl : S => z : S"];
                name = "bs_SIZE__set_cons";
                conclusion = "SIZE / { d ; < tl > } : S => 1 + z : S";
              };
              {
                premisses = [];
                name = "bs_SIZE__map_nil";
                conclusion = "SIZE / {} : S => 0 : S";
              };
              {
                premisses = ["SIZE / m : S => z : S"];
                name = "bs_SIZE__map_cons";
                conclusion = "SIZE / { Elt d1 d2 ; < m > } : S => 1 + z : S";
              };
              {
                premisses = [];
                name = "bs_SIZE__list_nil";
                conclusion = "SIZE / {} : S => 0 : S";
              };
              {
                premisses = ["SIZE / tl : S => z : S"];
                name = "bs_SIZE__list_cons";
                conclusion = "SIZE / { d ; < tl > } : S => 1 + z : S";
              };
            ];
        }
  | I_SLICE ->
      Instruction
        {
          syntax = "SLICE";
          category = Data_structure;
          since_proto = AlphaII;
          modified_in_proto = [];
          descr_short =
            "Obtain a substring or subsequence of a ``string`` respectively \
             byte sequence ``bytes``";
          descr_long =
            Some
              {|The ``SLICE`` instruction consumes two natural numbers ``offset`` and ``len``
and a character sequence (``string``) or bytes sequence (``bytes``).

If ``offset`` and ``len`` are in bounds, i.e.
``offset < length`` and
``offset + len  <= length`` (where ``length`` is the length
of the sequence), then it returns a substring, respectively
subsequence, ``Some v`` of
length ``len`` starting at ``offset`` (where offset 0 denotes
the first element) of the sequence.

If ``offset`` or ``len`` is out of bounds, i.e.
``offset >= length`` or
``offset + len > length`` (where ``length`` is the length
of the sequence), then ``None`` is returned.
Note that if the ``offset`` is out of bounds, ``None`` is
returned, even if ``len`` is 0. Consequently, ``SLICE`` on an
empty string always returns ``None``.

Examples:

::

  +----------+--------+-----+------------+-------------------------------+
  | sequence | offset | len | output     | comment                       |
  +----------+--------+-----+------------+-------------------------------+
  | "foobar" |      0 |   0 | Some ""    |                               |
  +----------+--------+-----+------------+-------------------------------+
  | "foobar" |      0 |   3 | Some "foo" |                               |
  +----------+--------+-----+------------+-------------------------------+
  | "foobar" |      3 |   3 | Some "bar" |                               |
  +----------+--------+-----+------------+-------------------------------+
  | "foobar" |      3 |   4 | None       | offset + len is out of bounds |
  +----------+--------+-----+------------+-------------------------------+
  | "foobar" |      6 |   0 | None       | offset is out of bounds       |
  +----------+--------+-----+------------+-------------------------------+
  | "foobar" |      7 |   0 | None       | offset is out of bounds       |
  +----------+--------+-----+------------+-------------------------------+
  | ""       |      0 |   0 | None       | offset is out of bounds       |
  +----------+--------+-----+------------+-------------------------------+
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SLICE__string";
                conclusion =
                  "ctx :- SLICE :: nat : nat : string : A => option string : A";
              };
              {
                premisses = [];
                name = "t_instr_SLICE__bytes";
                conclusion =
                  "ctx :- SLICE :: nat : nat : bytes : A => option bytes : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["offset + len < length s"];
                name = "bs_SLICE__string_ok";
                conclusion =
                  "SLICE / offset : len : s : S => Some ( slice s offset len ) \
                   : S";
              };
              {
                premisses = ["offset + len >= length s"];
                name = "bs_SLICE__string_fail";
                conclusion = "SLICE / offset : len : s : S => None : S";
              };
              {
                premisses = ["offset + len < length byt"];
                name = "bs_SLICE__bytes_ok";
                conclusion =
                  "SLICE / offset : len : byt : S => Some ( slice byt offset \
                   len ) : S";
              };
              {
                premisses = ["offset + len >= length byt"];
                name = "bs_SLICE__bytes_fail";
                conclusion = "SLICE / offset : len : byt : S => None : S";
              };
            ];
        }
  | I_SOME ->
      Instruction
        {
          syntax = "SOME";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Wrap an existing optional value";
          descr_long =
            Some
              {|
The ``SOME`` instruction wraps the top element ``v`` of the
stack, of type ``ty1`` into the existing optional value ``Some
v`` of type ``option ty1``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SOME";
                conclusion = "ctx :- SOME :: ty1 : A => option ty1 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SOME";
                conclusion = "SOME / v : S => ( Some v ) : S";
              };
            ];
        }
  | I_SOURCE ->
      Instruction
        {
          syntax = "SOURCE";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short =
            "Push the contract that initiated the current transaction";
          descr_long =
            Some
              {|Push the contract who signed the transaction initiating this
execution. Note that this contract is necessarily an implicit
account since smart contracts can't sign transactions. They can
however emit internal, unsigned, transactions.

Since ``TRANSFER_TOKENS`` instructions can be chained,
``SOURCE`` and ``SENDER`` are not necessarily the same.  See
``SENDER`` for a more detailed discussion of this distinction.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SOURCE";
                conclusion = "ctx :- SOURCE :: A => address : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SOURCE";
                conclusion = "SOURCE / S => source : S";
              };
            ];
        }
  | I_SPLIT_TICKET ->
      Instruction
        {
          syntax = "SPLIT_TICKET";
          category = Tickets;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Split a ticket in two";
          descr_long =
            Some
              {|Delete the given ticket and create two tickets with the
same content and ticketer as the original, but with the new provided amounts.
(This can be used to easily implement UTXOs.)
Return ``None`` iff the ticket's original amount is not equal to the sum of the
provided amounts.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SPLIT_TICKET";
                conclusion =
                  "ctx :- SPLIT_TICKET :: ticket cty : pair nat nat : A => \
                   option ( pair ( ticket cty ) ( ticket cty ) ) : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = ["n1 + n2 = n3"];
                name = "bs_SPLIT_TICKET__some";
                conclusion =
                  "SPLIT_TICKET / Pair s x n3 : Pair n1 n2 : S => Some ( Pair \
                   ( Pair s x n1 ) ( Pair s x n2 ) ) : S";
              };
              {
                premisses = ["n1 + n2 <> n3"];
                name = "bs_SPLIT_TICKET__none";
                conclusion =
                  "SPLIT_TICKET / Pair s x n3 : Pair n1 n2 : S => None : S";
              };
            ];
        }
  | I_SUB ->
      Instruction
        {
          syntax = "SUB";
          category = Arithmetic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Subtract two numerical values";
          descr_long =
            Some
              {|
Consumes two numerical values and returns their difference. The
return type depends on the operand type:

  - Integers can be subtracted from natural numbers and
    vice versa, in which case the result type is always an
    integer.
  - Integers can be subtracted from timestamps, in which case the
    result is the timestamp offset by the integer.
  - Timestamps can also be subtracted from timestamps, in which
    case the result is a integer denoting their difference
    in seconds.
  - Finally, a ``mutez`` can be subtracted from a ``mutez``, in
    which case the return value is a ``mutez``. This operation
    triggers a run-time error if the result is negative.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SUB__nat_nat";
                conclusion = "ctx :- SUB :: nat : nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_SUB__nat_int";
                conclusion = "ctx :- SUB :: nat : int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_SUB__int_nat";
                conclusion = "ctx :- SUB :: int : nat : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_SUB__int_int";
                conclusion = "ctx :- SUB :: int : int : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_SUB__timestamp_int";
                conclusion =
                  "ctx :- SUB :: timestamp : int : A => timestamp : A";
              };
              {
                premisses = [];
                name = "t_instr_SUB__timestamp_timestamp";
                conclusion =
                  "ctx :- SUB :: timestamp : timestamp : A => int : A";
              };
              {
                premisses = [];
                name = "t_instr_SUB__mutez_mutez";
                conclusion = "ctx :- SUB :: mutez : mutez : A => mutez : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SUB";
                conclusion = "SUB / z1 : z2 : S => ( z1 - z2 ) : S";
              };
            ];
        }
  | I_SWAP ->
      Instruction
        {
          syntax = "SWAP";
          category = Stack;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Swap the top two elements of the stack";
          descr_long =
            Some
              {|The ``SWAP`` instruction swaps  the top two elements of the stack.|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_SWAP";
                conclusion = "ctx :- SWAP :: ty1 : ty2 : A => ty2 : ty1 : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_SWAP";
                conclusion = "SWAP / d1 : d2 : S => d2 : d1 : S";
              };
            ];
        }
  | I_TICKET ->
      Instruction
        {
          syntax = "TICKET";
          category = Tickets;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Create a ticket";
          descr_long =
            Some
              {|Create a ticket with the given content and amount. The ticketer is the address of ``SELF``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_TICKET";
                conclusion = "ctx :- TICKET :: cty : nat : A => ticket cty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_TICKET";
                conclusion =
                  "TICKET / x : n : S => Pair ( address self ) x n : S";
              };
            ];
        }
  | I_TOTAL_VOTING_POWER ->
      Instruction
        {
          syntax = "TOTAL_VOTING_POWER";
          category = Blockchain;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Return the total voting power of all contracts";
          descr_long =
            Some
              {|Return the total voting power of all contracts. The total
voting power coincides with the sum of the rolls count of every contract in
the voting listings. The voting listings is calculated at the beginning of
every voting period.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_TOTAL_VOTING_POWER";
                conclusion = "ctx :- TOTAL_VOTING_POWER :: A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_TOTAL_VOTING_POWER";
                conclusion =
                  "TOTAL_VOTING_POWER / s : S => total_voting_power : S";
              };
            ];
        }
  | I_TRANSFER_TOKENS ->
      Instruction
        {
          syntax = "TRANSFER_TOKENS";
          category = Blockchain;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push a transaction operation";
          descr_long =
            Some
              {|The ``TRANSFER_TOKENS`` instruction consumes a value ``d`` of type ``ty``,
an amount ``z`` in ``mutez`` and a contract ``c`` of type ``contract ty``. It returns
a transfer ``operation`` that will send ``z`` mutez to the
specified contract ``c`` with the parameter ``d``.

Consequently, the parameter value must be consistent with the
parameter type of the contract. In the case the contract is an
implicit account, then the parameter must be ``Unit``.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_TRANSFER_TOKENS";
                conclusion =
                  "ctx :- TRANSFER_TOKENS :: ty : mutez : contract ty : A => \
                   operation : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_TRANSFER_TOKENS";
                conclusion =
                  "TRANSFER_TOKENS / d : z : c : S => transfer_tokens d z c : S";
              };
            ];
        }
  | I_UNIT ->
      Instruction
        {
          syntax = "UNIT";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Push the unit value onto the stack";
          descr_long = None;
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_UNIT";
                conclusion = "ctx :- UNIT :: A => unit : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_UNIT";
                conclusion = "UNIT / S => Unit : S";
              };
            ];
        }
  | I_UNPACK ->
      Instruction
        {
          syntax = "UNPACK ``ty``";
          category = Data_structure;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Deserialize data, if valid";
          descr_long =
            Some
              {|Deserialize a value of type ``bytes`` into the corresponding
Michelson value of type ``option ty``.
If the top of the stack is not the serialization of a Michelson
value of type ``ty``, then ``None`` is pushed.
Otherwise, ``Some v`` is pushed, where ``v`` is the deserialized value.
|};
          examples =
            [
              {
                name = "``UNPACK`` reverses ``PACK``";
                description =
                  {|This example takes a tuple with a member of each comparable
type, packs and unpacks each member and asserts that the
resulting value is unchanged.
|};
                path =
                  "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/packunpack_rev.tz";
                input =
                  "(Pair -1  (Pair 1 (Pair \"foobar\" (Pair 0x00AABBCC (Pair \
                   1000 (Pair False (Pair \
                   \"tz1cxcwwnzENRdhe2Kb8ZdTrdNy4bFNyScx5\" (Pair \
                   \"2019-09-09T08:35:33Z\" \
                   \"tz1cxcwwnzENRdhe2Kb8ZdTrdNy4bFNyScx5\"))))))))";
                initial_storage = "Unit";
                final_storage = "Unit";
              };
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_UNPACK";
                conclusion = "ctx :- UNPACK ty :: bytes : A => option ty : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_UNPACK";
                conclusion = "UNPACK ty / byt : S => unpack ty byt : S";
              };
            ];
        }
  | I_UNPAIR ->
      Instructions
        [
          {
            syntax = "UNPAIR";
            category = Data_structure;
            since_proto = Edo;
            modified_in_proto = [];
            descr_short = "Split a pair into its components";
            descr_long = None;
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_UNPAIR";
                  conclusion =
                    "ctx :- UNPAIR :: pair ty1 ty2 : A => ty1 : ty2 : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_UNPAIR";
                  conclusion = "UNPAIR / ( Pair d1 d2 ) : S => d1 : d2 : S";
                };
              ];
          };
          {
            syntax = "UNPAIR ``n``";
            category = Data_structure;
            since_proto = Edo;
            modified_in_proto = [];
            descr_short =
              "Unfold ``n`` values from a right comb on the top of the stack";
            descr_long =
              Some
                {|Unfold ``n`` values from a right comb on the top of the stack. ``UNPAIR 0`` and ``UNPAIR 1`` are rejected. ``UNPAIR 2`` is equivalent to ``UNPAIR``.
|};
            examples =
              [
                {
                  name = "Demonstration of n-ary ``UNPAIR``";
                  description =
                    {|This contract demonstrates the use of the ``UNPAIR`` instruction
with an arity of 3. This contract takes 3 digits (represented
as natural numbers) as parameter, computes the number
composed of these 3 digits and puts it in its storage.
The 3 inputs are given as a comb of size 3 that is decomposed
into 3 stack elements using the ``UNPAIR 3`` instruction.
|};
                  path =
                    "/home/cauderlier/git/tezos/tests_python/contracts_008/opcodes/uncomb.tz";
                  input = "(Pair 3 2 5)";
                  initial_storage = "0";
                  final_storage = "325";
                };
              ];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_UNPAIRN";
                  conclusion =
                    "ctx :- UNPAIR n :: pair ty1 .... tyN : A => ty1 : .... : \
                     tyN : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_UNPAIRN";
                  conclusion =
                    "UNPAIR n / ( Pair d1 .... dN ) : S => d1 : .... : dN : S";
                };
              ];
          };
        ]
  | I_UPDATE ->
      Instructions
        [
          {
            syntax = "UPDATE";
            category = Data_structure;
            since_proto = AlphaI;
            modified_in_proto = [];
            descr_short =
              "Add or remove an element in a ``map``, ``big_map`` or ``set``";
            descr_long =
              Some
                {|For values of type ``map`` and ``big_map``, the instruction ``UPDATE`` consumes
a key, an optional value and a value of type ``map`` or ``big_map``.
It returns the same map, but updated in the following way:

  - If the value is ``Some y`` then key is assigned to ``y`` in
    the resulting map.
  - If the value is ``None`` and the key is present in the map,
    then it is removed in the resulting map. If the key is not
    present, an unmodified map is returned.

For values of type ``set``, the instruction ``UPDATE`` consumes
a value ``x``, a boolean flag ``b`` and a set ``s``.  It returns the same set,
but updated in the following way:

  - If ``b`` is ``True`` then the value ``x`` is added to the set ``s``.
    If ``x`` was already present in ``s``, then the original set is returned.
  - If ``b`` is ``False`` then the value ``x`` is removed from ``s``.
    If ``x`` is not present in ``s``, then the original set is returned.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_UPDATE__set";
                  conclusion =
                    "ctx :- UPDATE :: cty : bool : set cty : A => set cty : A";
                };
                {
                  premisses = [];
                  name = "t_instr_UPDATE__map";
                  conclusion =
                    "ctx :- UPDATE :: kty : option vty : map kty vty : A => \
                     map kty vty : A";
                };
                {
                  premisses = [];
                  name = "t_instr_UPDATE__big_map";
                  conclusion =
                    "ctx :- UPDATE :: kty : option vty : big_map kty vty : A \
                     => big_map kty vty : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_UPDATE__set_false";
                  conclusion = "UPDATE / x : False : {} : S => {} : S";
                };
                {
                  premisses = [];
                  name = "bs_UPDATE__set_add_nexists";
                  conclusion = "UPDATE / x : True : {} : S => { x } : S";
                };
                {
                  premisses =
                    [
                      "COMPARE / x : y : [] => 1 : []";
                      "UPDATE / x : b : tl : S => tl' : S";
                    ];
                  name = "bs_UPDATE__set_cont";
                  conclusion =
                    "UPDATE / x : b : { y ; < tl > } : S => { y ; < tl' > } : S";
                };
                {
                  premisses = ["COMPARE / x : y : [] => 0 : []"];
                  name = "bs_UPDATE__set_remove";
                  conclusion =
                    "UPDATE / x : False : { y ; < tl > } : S => tl : S";
                };
                {
                  premisses = ["COMPARE / x : y : [] => 0 : []"];
                  name = "bs_UPDATE__set_exists";
                  conclusion =
                    "UPDATE / x : True : { y ; < tl > } : S => { y ; < tl > } \
                     : S";
                };
                {
                  premisses = ["COMPARE / x : y : [] => - 1 : []"];
                  name = "bs_UPDATE__set_remove_nexists";
                  conclusion =
                    "UPDATE / x : False : { y ; < tl > } : S => { y ; < tl > } \
                     : S";
                };
                {
                  premisses = ["COMPARE / x : y : [] => - 1 : []"];
                  name = "bs_UPDATE__set_add";
                  conclusion =
                    "UPDATE / x : True : { y ; < tl > } : S => { x ; < { y ; < \
                     tl > } > } : S";
                };
                {
                  premisses = [];
                  name = "bs_UPDATE__map_false";
                  conclusion = "UPDATE / x : None : {} : S => {} : S";
                };
                {
                  premisses = [];
                  name = "bs_UPDATE__map_add_nexists";
                  conclusion = "UPDATE / x : Some y : {} : S => { Elt x y } : S";
                };
                {
                  premisses =
                    [
                      "COMPARE / x : k : [] => 1 : []";
                      "UPDATE / x : opt_y : m : S => m' : S";
                    ];
                  name = "bs_UPDATE__map_cont";
                  conclusion =
                    "UPDATE / x : opt_y : { Elt k v ; < m > } : S => { Elt k v \
                     ; < m' > } : S";
                };
                {
                  premisses = ["COMPARE / x : k : [] => 0 : []"];
                  name = "bs_UPDATE__map_remove";
                  conclusion =
                    "UPDATE / x : None : { Elt k v ; < m > } : S => m : S";
                };
                {
                  premisses = ["COMPARE / x : k : [] => 0 : []"];
                  name = "bs_UPDATE__map_exists";
                  conclusion =
                    "UPDATE / x : Some y : { Elt k v ; < m > } : S => { Elt k \
                     y ; < m > } : S";
                };
                {
                  premisses = ["COMPARE / x : k : [] => - 1 : []"];
                  name = "bs_UPDATE__map_remove_nexists";
                  conclusion =
                    "UPDATE / x : None : { Elt k v ; < m > } : S => { Elt k v \
                     ; < m > } : S";
                };
                {
                  premisses = ["COMPARE / x : k : [] => - 1 : []"];
                  name = "bs_UPDATE__map_add";
                  conclusion =
                    "UPDATE / x : Some y : { Elt k v ; < m > } : S => { Elt x \
                     y ; < { Elt k v ; < m > } > } : S";
                };
              ];
          };
          {
            syntax = "UPDATE ``n``";
            category = Data_structure;
            since_proto = Edo;
            modified_in_proto = [];
            descr_short = "Update an element or a sub comb in a right comb";
            descr_long =
              Some
                {|Update an element or a sub comb in a right comb. The topmost stack element is
the new value to insert in the comb, the second stack element is the right
comb to update. The meaning of ``n`` is the same as for the ``GET n``
instruction.
|};
            examples = [];
            typing_rules =
              [
                {
                  premisses = [];
                  name = "t_instr_UPDATEN__0";
                  conclusion = "ctx :- UPDATE 0 :: ty1 : ty2 : A => ty1 : A";
                };
                {
                  premisses = [];
                  name = "t_instr_UPDATEN__even";
                  conclusion =
                    "ctx :- UPDATE ( 2 * n ) :: ty' : pair ty0 .. tyN ty'' : A \
                     => pair ty0 .. tyN ty' : A";
                };
                {
                  premisses = [];
                  name = "t_instr_UPDATEN__odd";
                  conclusion =
                    "ctx :- UPDATE ( 2 * n + 1 ) :: ty' : pair ty0 .. tyN ty'' \
                     ty''' : A => pair ty0 .. tyN ty' ty''' : A";
                };
              ];
            semantic_rules =
              [
                {
                  premisses = [];
                  name = "bs_UPDATEN__0";
                  conclusion = "UPDATE 0 / d1 : d2 : S => d1 : S";
                };
                {
                  premisses = [];
                  name = "bs_UPDATEN__even";
                  conclusion =
                    "UPDATE ( 2 * n ) / d' : Pair d0 .. dN d'' : S => Pair d0 \
                     .. dN d' : S";
                };
                {
                  premisses = [];
                  name = "bs_UPDATEN__odd";
                  conclusion =
                    "UPDATE ( 2 * n + 1 ) / d' : Pair d0 .. dN d'' d''' : S => \
                     Pair d0 .. dN d' d''' : S";
                };
              ];
          };
        ]
  | I_VOTING_POWER ->
      Instruction
        {
          syntax = "VOTING_POWER";
          category = Blockchain;
          since_proto = Edo;
          modified_in_proto = [];
          descr_short = "Return the voting power of a given contract";
          descr_long =
            Some
              {|Return the voting power of a given contract. This voting power
coincides with the weight of the contract in the voting listings (i.e., the
rolls count) which is calculated at the beginning of every voting period.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_VOTING_POWER";
                conclusion = "ctx :- VOTING_POWER :: key_hash : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_VOTING_POWER";
                conclusion = "VOTING_POWER / s : S => voting_power s : S";
              };
            ];
        }
  | I_XOR ->
      Instruction
        {
          syntax = "XOR";
          category = Logic;
          since_proto = AlphaI;
          modified_in_proto = [];
          descr_short = "Boolean and bitwise eXclusive OR";
          descr_long =
            Some
              {|The instruction ``XOR`` is defined on boolean and natural number operands.
In the former case, the result is the logical XOR of the operands.
In the latter case, the result is the bitwise XOR of the operands.
|};
          examples = [];
          typing_rules =
            [
              {
                premisses = [];
                name = "t_instr_XOR__bool";
                conclusion = "ctx :- XOR :: bool : bool : A => bool : A";
              };
              {
                premisses = [];
                name = "t_instr_XOR__nat";
                conclusion = "ctx :- XOR :: nat : nat : A => nat : A";
              };
            ];
          semantic_rules =
            [
              {
                premisses = [];
                name = "bs_XOR__1";
                conclusion = "XOR / True : True : S => False : S";
              };
              {
                premisses = [];
                name = "bs_XOR__2";
                conclusion = "XOR / False : True : S => True : S";
              };
              {
                premisses = [];
                name = "bs_XOR__3";
                conclusion = "XOR / True : False : S => True : S";
              };
              {
                premisses = [];
                name = "bs_XOR__4";
                conclusion = "XOR / False : False : S => False : S";
              };
              {
                premisses = [];
                name = "bs_XOR__bit";
                conclusion = "XOR / z1 : z2 : S => ( z1 ^ z2 ) : S";
              };
            ];
        }
  | T_bool ->
      document_base_type
        ~syntax:Bool
        ~modified_in_proto:[]
        ~description_short:"A boolean"
        ~description_long:
          "The type for booleans whose values are ``True`` and ``False``."
        ~since_proto:AlphaI
        ~examples:["True"; "False"]
        ~typing_rules:
          [
            {premisses = []; name = "False"; conclusion = "ctx :- False :: bool"};
            {premisses = []; name = "True"; conclusion = "ctx :- True :: bool"};
          ]
        ()
  | T_contract ->
      Type
        {
          syntax = Contract (Abstract_type "t");
          modified_in_proto = [(Babylon, "not storable nor pushable")];
          description_short =
            "Address of a contract, where `type` is the contract's parameter \
             type";
          description_long =
            "A value of type ``contract t`` is guaranteed to be a valid, \
             existing account whose parameter type is ``t``.  This can be \
             opposed to the ``address`` type, that merely gives the guarantee \
             that the value has the form of a Tezos address.\n\n\
             Values of the ``contract`` type cannot be stored. There are not \
             literal values of type contract. Instead, such values are created \
             using instructions such as ``CONTRACT`` or ``IMPLICIT_ACCOUNT``.";
          since_proto = AlphaI;
          attributes =
            {
              comparable = false;
              passable = true;
              storable = false;
              pushable = false;
              packable = true;
              big_map_value = true;
              duplicable = true;
            };
          examples = [];
          typing_rules = [];
        }
  | T_int ->
      document_base_type
        ~syntax:Int
        ~description_short:"An arbitrary-precision integer"
        ~description_long:
          "Integers are arbitrary-precision, meaning that the only size limit \
           is gas."
        ~since_proto:AlphaI
        ~modified_in_proto:[]
        ~examples:["-99999"; "-1"; "0"; "1"; "99999"]
        ~typing_rules:[]
        ()
  | T_key ->
      document_base_type
        ~syntax:Key
        ~description_short:"A public cryptographic key"
        ~since_proto:AlphaI
        ~modified_in_proto:[(Edo, "became comparable")]
        ~examples:
          [
            "edpkuBknW28nW72KG6RoHtYW7p12T6GKc7nAbwYX5m8Wd9sDVC9yav";
            "edpkuJqtDcA2m2muMxViSM47MPsGQzmyjnNTawUPqR8vZTAMcx61ES";
          ]
        ~typing_rules:[]
        ()
  | T_key_hash ->
      document_base_type
        ~syntax:Key_hash
        ~description_short:"A hash of a public cryptographic key"
        ~since_proto:AlphaI
        ~modified_in_proto:[]
        ~examples:
          [
            "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx";
            "tz1XPTDmvT3vVE5Uunngmixm7gj7zmdbPq6k";
          ]
        ~typing_rules:[]
        ()
  | T_lambda ->
      Type
        {
          syntax = Lambda (Abstract_type "ty1", Abstract_type "ty2");
          description_short = "A lambda with given parameter and return types";
          description_long = "A lambda with given parameter and return types";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples =
            [
              ("{ }", Lambda (Unit, Unit));
              ("{ PUSH nat 1 ; ADD }", Lambda (Nat, Nat));
            ];
          typing_rules = [];
        }
  | T_list ->
      Type
        {
          syntax = List (Abstract_type "type");
          description_short = "A single, immutable, homogeneous linked list";
          description_long =
            "A single, immutable, homogeneous linked list, whose elements are \
             of type ``type``, and that we note ``{}`` for the empty list or \
             ``{ first ; ... }``. In the semantics, we use the less-than and \
             greater-than sign (< and >) to denote a subsequence of elements. \
             For instance ``{ head ; <tail> }``.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples =
            [
              ("{}", List Unit);
              ("{ 0 ; 10 }", List Nat);
              ("{ Some 10 ; None }", List (Option Int));
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "list_empty";
                conclusion = "ctx :- :setlist_Nil: {} :: list ty";
              };
              {
                premisses = ["ctx :- x :: ty"; "ctx :- tl :: list ty"];
                name = "list_cons";
                conclusion = "ctx :- { x ; < tl > } :: list ty";
              };
            ];
        }
  | T_map ->
      Type
        {
          syntax = Map (Abstract_type "kty", Abstract_type "vty");
          description_short = "An immutable map from ``kty`` to ``vty``";
          description_long =
            "Immutable maps from keys of type ``kty`` and values of type \
             ``vty`` that we note ``{ Elt key value ; ... }``, with keys \
             sorted.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples =
            [
              ("{}", Map (Nat, Unit));
              ("{ Elt 0 0xCB ; Elt 1 0xAB }", Map (Nat, Bytes));
            ];
          typing_rules =
            [
              {
                premisses = [];
                name = "map_empty";
                conclusion = "ctx :- :setlist_Nil: {} :: map kty vty";
              };
              {
                premisses =
                  [
                    "ctx :- x :: kty";
                    "ctx :- y :: vty";
                    "ctx :- m :: map kty vty";
                  ];
                name = "map_cons";
                conclusion = "ctx :- { Elt x y ; < m > } :: map kty vty";
              };
            ];
        }
  | T_big_map ->
      Type
        {
          syntax = Big_map (Abstract_type "kty", Abstract_type "vty");
          description_short =
            "A lazily deserialized map from ``kty`` to ``vty``";
          description_long =
            "Lazily deserialized maps from keys of type ``kty`` of values of \
             type ``vty`` that we note ``{ Elt key value ; ... }``, with keys \
             sorted.  These maps should be used if you intend to store large \
             amounts of data in a map. Operations on ``big_map`` s have higher \
             gas costs than those over standard maps, as data is lazily \
             deserialized. However, a ``big_map`` has a lower storage cost \
             than a standard map of the same size.\n\n\
             The behavior of ``GET``, ``UPDATE`` and ``MEM`` is the same on \
             ``big_map`` s as on standard maps, except that under the hood, \
             elements are loaded and deserialized on demand.\n\n\
             Literal ``big_map`` s cannot be pushed directly in contract code. \
             Instead, they must be created using ``EMPTY_BIG_MAP`` and \
             manipulated using ``GET``, ``UPDATE`` and ``MEM``. However, \
             literal ``big_map`` s are used when originating and calling \
             contracts using ``tezos-client``.\n\n\
             Values of the ``big_map`` type cannot be serialized using \
             ``PACK``.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = false;
              pushable = false;
              packable = false;
              comparable = false;
              duplicable = true;
            };
          examples = [];
          typing_rules = [];
        }
  | T_nat ->
      document_base_type
        ~syntax:Nat
        ~description_short:"An arbitrary-precision natural number"
        ~description_long:
          "Naturals are arbitrary-precision, meaning that the only size limit \
           is gas."
        ~since_proto:AlphaI
        ~modified_in_proto:[]
        ~examples:["0"; "1"; "99999"]
        ~typing_rules:[]
        ()
  | T_option ->
      Type
        {
          syntax = Option (Abstract_type "ty");
          description_short = "An optional value";
          description_long =
            "Optional value of type ``ty`` that we note ``None`` or ``(Some \
             v)``.";
          since_proto = AlphaI;
          modified_in_proto = [(Edo, "became comparable")];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples = [("None", Option Unit); ("Some \"foo\"", Option String)];
          typing_rules =
            [
              {
                premisses = [];
                name = "None";
                conclusion = "ctx :- None :: option ty1";
              };
              {
                premisses = ["ctx :- x :: ty1"];
                name = "Some";
                conclusion = "ctx :- Some x :: option ty1";
              };
            ];
        }
  | T_or ->
      Type
        {
          syntax = Or (Abstract_type "ty1", Abstract_type "ty2");
          description_short = "A union of two types";
          description_long =
            "A union of two types: a value holding either a value ``a`` of \
             type ``ty1`` or a value ``b`` of type ``ty2``, that we write \
             ``(Left a)`` or ``(Right b)``.";
          since_proto = AlphaI;
          modified_in_proto = [(Edo, "became comparable")];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples =
            [
              ("Left True", Or (Bool, String));
              ("Right \"foo\"", Or (Bool, String));
            ];
          typing_rules =
            [
              {
                premisses = ["ctx :- x :: ty1"];
                name = "Left";
                conclusion = "ctx :- Left x :: or ty1 ty2";
              };
              {
                premisses = ["ctx :- y :: ty2"];
                name = "Right";
                conclusion = "ctx :- Right y :: or ty1 ty2";
              };
            ];
        }
  | T_pair ->
      Type
        {
          syntax =
            Pair (Abstract_type "ty1", Abstract_type_list, Abstract_type "tyN");
          description_short = "A pair or tuple of values";
          description_long =
            "The type ``pair l r`` is the type of binary pairs composed of a \
             left element of type ``l`` and a right element of type ``r``. A \
             value of type ``pair l r`` is written ``Pair x y`` where ``x`` is \
             a value of type ``l`` and ``y`` is a value of type ``r``.\n\n\
             To build tuples of length greater than 2, right combs have \
             specific optimized operations. For any ``n > 2``, the compact \
             notation ``pair t{0} t{1} ... t{n-2} t{n-1}`` is provided for the \
             type of right combs ``pair t{0} (pair t{1} ... (pair t{n-2} \
             t{n-1}) ...)``. Similarly, the compact notation ``Pair x{0} x{1} \
             ... x{n-2} x{n-1}`` is provided for the right-comb value ``Pair \
             x{0} (Pair x{1} ... (Pair x{n-2} x{n-1})...)``.Right-comb values \
             can also be written using sequences; ``Pair x{0} x{1} ... x{n-2} \
             x{n-1}`` can be written ``{x{0}; x{1}; ...; x{n-2}; x{n-1}}``.";
          since_proto = AlphaI;
          modified_in_proto =
            [
              ( Babylon,
                "COMPARE extended to accept pairs and right combs of \
                 comparable data" );
              ( Carthage,
                "pairs and right combs of comparable data became fully \
                 comparable; using them as elements in sets and keys in maps \
                 and big maps became possible" );
              (Edo, "the syntax of right combs was introduced");
            ];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples =
            [
              ("(Pair 0 True)", Pair (Int, Concrete_type_list [], Bool));
              ( "(Pair 0 (Pair True 0x))",
                Pair (Int, Concrete_type_list [Bool], Bytes) );
              ("(Pair 0 True 0x)", Pair (Int, Concrete_type_list [Bool], Bytes));
              ("{0; True; 0x}", Pair (Int, Concrete_type_list [Bool], Bytes));
            ];
          typing_rules =
            [
              {
                premisses = ["ctx :- x1 :: ty1"; "...."; "ctx :- xN :: tyN"];
                name = "Pair";
                conclusion = "ctx :- Pair x1 .... xN :: pair ty1 .... tyN";
              };
            ];
        }
  | T_set ->
      Type
        {
          syntax = Set (Abstract_type "cty");
          description_short =
            "An immutable set of comparable values of type ``cty``";
          description_long =
            "Immutable sets of comparable values of type ``cty`` that we note \
             as lists ``{ item ; ... }``, of course with their elements \
             unique, and sorted.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples = [("{}", Set Bool); ("{ 0 ; 3 ; 4 }", Set Nat)];
          typing_rules =
            [
              {
                premisses = [];
                name = "set_empty";
                conclusion = "ctx :- :setlist_Nil: {} :: set cty";
              };
              {
                premisses = ["ctx :- x :: cty"; "ctx :- tl :: set cty"];
                name = "set_cons";
                conclusion = "ctx :- { x ; < tl > } :: set cty";
              };
            ];
        }
  | T_signature ->
      Type
        {
          syntax = Signature;
          description_short = "A cryptographic signature";
          description_long = "A cryptographic signature";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples =
            [
              ( "\"edsigthTzJ8X7MPmNeEwybRAvdxS1pupqcM5Mk4uCuyZAe7uEk68YpuGDeViW8wSXMrCi5CwoNgqs8V2w8ayB5dMJzrYCHhD8C7\"",
                Signature );
              ( "\"spsig1PPUFZucuAQybs5wsqsNQ68QNgFaBnVKMFaoZZfi1BtNnuCAWnmL9wVy5HfHkR6AeodjVGxpBVVSYcJKyMURn6K1yknYLm\"",
                Signature );
            ];
          typing_rules = [];
        }
  | T_string ->
      Type
        {
          syntax = String;
          description_short = "A string of characters";
          description_long =
            "The current version of Michelson restricts strings to be the \
             printable subset of 7-bit ASCII, namely characters with codes \
             from within `[32, 126]` range, plus the following escape \
             characters ``\\n``,``\\\\``, ``\\\"``. Unescaped line breaks \
             (both ``\\n`` and ``\\r``) cannot appear in a string.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples = [("\"foo\"", String); ("\"ABC\\n123\"", String)];
          typing_rules = [];
        }
  | T_bytes ->
      Type
        {
          syntax = Bytes;
          description_short = "A sequence of bytes";
          description_long =
            "Bytes are used for serializing data, in order to check signatures \
             and compute hashes on them. They can also be used toincorporate \
             data from the wild and untyped outside world.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples = [("0x", Bytes); ("0xABCDEF42", Bytes)];
          typing_rules = [];
        }
  | T_mutez ->
      Type
        {
          syntax = Mutez;
          description_short = "A specific type for manipulating tokens";
          description_long =
            "Mutez (micro-Tez) are internally represented by 64-bit signed \
             integers. These are restricted to prevent creating a negative \
             amount of mutez. Instructions are limited to prevent overflow and \
             mixing  them with other numerical types by mistake. They are also \
             mandatorily  checked for overflows.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples = [("0", Mutez); ("1", Mutez); ("99999", Mutez)];
          typing_rules = [];
        }
  | T_timestamp ->
      Type
        {
          syntax = Timestamp;
          description_short = "A real-world date.";
          description_long =
            "Literal ``timestamp`` s are written either using ``RFC3339`` \
             notation in a string (readable), or as the number of seconds \
             since Epoch in a natural (optimized).";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples =
            [("\"2019-09-26T10:59:51Z\"", Timestamp); ("1571659294", Timestamp)];
          typing_rules = [];
        }
  | T_unit ->
      Type
        {
          syntax = Unit;
          description_short = "The type whose only value is ``Unit``";
          description_long =
            "The type whose only value is ``Unit``, to use as a placeholder \
             when some result or parameter is non-necessary. For instance, \
             when the only goal of a contract is to update its storage.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples = [("Unit", Unit)];
          typing_rules =
            [
              {premisses = []; name = "Unit"; conclusion = "ctx :- Unit :: unit"};
            ];
        }
  | T_operation ->
      Type
        {
          syntax = Operation;
          description_short = "An internal operation emitted by a contract";
          description_long =
            "There are no literal values of type ``operation``. Instead, such \
             values are created using the instructions ``TRANSFER_TOKENS``, \
             ``SET_DELEGATE`` and ``CREATE_CONTRACT``.";
          since_proto = AlphaI;
          modified_in_proto = [];
          attributes =
            {
              passable = false;
              storable = false;
              big_map_value = false;
              pushable = false;
              packable = false;
              comparable = false;
              duplicable = true;
            };
          examples = [];
          typing_rules = [];
        }
  | T_address ->
      Type
        {
          syntax = Address;
          description_short = "Address of an untyped contract";
          description_long =
            "The ``address`` type merely gives the guarantee that the value \
             has the form of a Tezos address, as opposed to ``contract`` that \
             guarantees that the value is indeed a valid, existing account.\n\n\
             A valid Tezos address is a string prefixed by either ``tz1``, \
             ``tz2``, ``tz3`` or ``KT1`` and followed by a Base58 encoded hash \
             and terminated by a 4-byte checksum.\n\n\
             The prefix designates the type of address:\n\n\
             - ``tz1`` addresses are followed by a ed25519 public key hash\n\
             - ``tz2`` addresses are followed by a Secp256k1 public key hash\n\
             - ``tz3`` addresses are followed by a NIST p256r1 public key hash\n\
             - ``KT1`` addresses are followed by a contract hash\n\n\
             Addresses prefixed by ``tz1``, ``tz2`` and ``tz3`` designate \
             implicit accounts, whereas those prefixed ``KT1`` designate \
             originated accounts.\n\n\
             Finally, addresses can specify an entrypoint, with a \
             ``%entrypoint`` suffix.\n";
          since_proto = AlphaI;
          modified_in_proto =
            [(Babylon, "added the optional entrypoint suffix")];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples =
            [
              ("\"KT1ThEdxfUcWUwqsdergy3QnbCWGHSUHeHJq\"", Address);
              ("\"KT1BEqzn5Wx8uJrZNvuS9DVHmLvG9td3fDLi%entrypoint\"", Address);
              ("\"tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx\"", Address);
              ("\"tz2VGBaXuS6rnaa5hpC92qkgadRJKdEbeGwc\"", Address);
              ("\"tz3WEJYwJ6pPwVbSL8FrSoAXRmFHHZTuEnMA\"", Address);
            ];
          typing_rules = [];
        }
  | T_sapling_transaction ->
      Type
        {
          syntax = Sapling_transaction (Abstract_memo_size "n");
          description_short = "A Sapling transaction";
          description_long =
            "``sapling_transaction ms`` is the type of Sapling transactions of \
             memo-size ``ms``.\n\n\
             Please see the `Sapling integration \
             <https://tezos.gitlab.io/008/sapling.html>`_ page for a more \
             comprehensive description of the Sapling protocol.";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples = [];
          typing_rules = [];
        }
  | T_sapling_state ->
      Type
        {
          syntax = Sapling_state (Abstract_memo_size "n");
          description_short = "A Sapling state";
          description_long =
            "``sapling_state ms`` is the type of Sapling states of memo-size \
             ``ms``.\n\n\
             Please see the `Sapling integration \
             <https://tezos.gitlab.io/008/sapling.html>`_ page for a more \
             comprehensive description of the Sapling protocol.";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = false;
              pushable = false;
              packable = false;
              comparable = false;
              duplicable = true;
            };
          examples = [("{}", Sapling_state (Concrete_memo_size 8))];
          typing_rules = [];
        }
  | T_chain_id ->
      Type
        {
          syntax = Chain_id;
          description_short = "A chain identifier";
          description_long =
            "An identifier for a chain, used to distinguish the test and the \
             main chains.\n\n\
             The value is derived from the genesis block hash and will thus be \
             different on the main chains of different networks and on the \
             test chains for which the value depends on the first block of the \
             testchain.";
          since_proto = Babylon;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples =
            [("0x7a06a770", Chain_id); ("\"NetXynUjJNZm7wi\"", Chain_id)];
          typing_rules = [];
        }
  | T_never ->
      Type
        {
          syntax = Never;
          description_short = "The empty type";
          description_long =
            "The empty type. Since ``never`` has no inhabitant, no value of \
             this type is allowed to occur in a well-typed program.\n\n\
             The type ``never`` is the type of forbidden values. The most \
             prominent scenario in which ``never`` is used is when \
             implementing a contract template with no additional entrypoint. A \
             contract template defines a set of basic entrypoints, and its \
             ``parameter`` declaration contains a type variable for additional \
             entrypoints in some branch of an union type, or wrapped inside an \
             option type. Letting this type variable be ``never`` in a \
             particular implementation indicates that the contract template \
             has not been extended, and turns the branch in the code that \
             processes the additional entrypoints into a forbidden branch.\n\n\
             Values of type ``never`` cannot occur in a well-typed program. \
             However, they can be abstracted in the ``parameter`` declaration \
             of a contract—or by using the ``LAMBDA`` operation—thus \
             indicating that the corresponding branches in the code are \
             forbidden. The type ``never`` also plays a role when introducing \
             values of union or option type with ``LEFT never``, ``RIGHT \
             never``, or ``NONE never``. In such cases, the created values can \
             be inspected with the operations ``IF_LEFT``, ``IF_RIGHT``, or \
             ``IF_NONE``, and the corresponding branches in the code are \
             forbidden branches.";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = true;
              duplicable = true;
            };
          examples = [];
          typing_rules = [];
        }
  | T_bls12_381_g1 ->
      Type
        {
          syntax = Bls12_381_g1;
          description_short = "A point on the BLS12-381 curve G :sub:`1`";
          description_long = "A point on the BLS12-381 curve G :sub:`1`";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples =
            [
              ( "0x0572cbea904d67468808c8eb50a9450c9721db309128012543902d0ac358a62ae28f75bb8f1c7c42c39a8c5529bf0f4e166a9d8cabc673a322fda673779d8e3822ba3ecb8670e461f73bb9021d5fd76a4c56d9d4cd16bd1bba86881979749d28",
                Bls12_381_g1 );
            ];
          typing_rules = [];
        }
  | T_bls12_381_g2 ->
      Type
        {
          syntax = Bls12_381_g2;
          description_short = "A point on the BLS12-381 curve G :sub:`2`";
          description_long = "A point on the BLS12-381 curve G :sub:`2`";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples =
            [
              ( "0x0a4edef9c1ed7f729f520e47730a124fd70662a904ba1074728114d1031e1572c6c886f6b57ec72a6178288c47c335771638533957d540a9d2370f17cc7ed5863bc0b995b8825e0ee1ea1e1e4d00dbae81f14b0bf3611b78c952aacab827a0530f6d4552fa65dd2638b361543f887136a43253d9c66c411697003f7a13c308f5422e1aa0a59c8967acdefd8b6e36ccf30468fb440d82b0630aeb8dca2b5256789a66da69bf91009cbfe6bd221e47aa8ae88dece9764bf3bd999d95d71e4c9899",
                Bls12_381_g2 );
            ];
          typing_rules = [];
        }
  | T_bls12_381_fr ->
      Type
        {
          syntax = Bls12_381_fr;
          description_short =
            "An element of the BLS12-381 scalar field F :sub:`r`";
          description_long =
            "An element of the scalar field F :sub:`r`, used for scalar \
             multiplication on the BLS12-381 curves G :sub:`1` and G :sub:`2`.";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = true;
              packable = true;
              comparable = false;
              duplicable = true;
            };
          examples =
            [
              ("0", Bls12_381_fr);
              ("1", Bls12_381_fr);
              ("0x01", Bls12_381_fr);
              ("0x0001", Bls12_381_fr);
            ];
          typing_rules = [];
        }
  | T_ticket ->
      Type
        {
          syntax = Ticket (Abstract_type "cty");
          description_short =
            "A ticket used to authenticate information of type ``cty``";
          description_long =
            "Tickets are a way for smart contracts to authenticate data with \
             respect to a Tezos address. This authentication can then be used \
             to build composable permission systems.\n\n\
             A contract can create a ticket from a comparable value and an \
             amount. The ticket, when inspected, reveals the value, the \
             amount, and the address of the ticketer (the contract that \
             created the ticket). It is impossible for a contract to “forge” a \
             ticket that appears to have been created by another ticketer.\n\n\
             The amount is a metadata that can be used to implement UTXOs.\n\n\
             Tickets cannot be duplicated using the ``DUP`` instruction.\n\n\
             For example, a ticket could represent a Non-Fungible Token (NFT) \
             or a Unspent Transaction Output (UTXO) which can then be passed \
             around and behave like a value.This process can happen without \
             the need to interact with a centralized NFT contract, simplifying \
             the code.";
          since_proto = Edo;
          modified_in_proto = [];
          attributes =
            {
              passable = true;
              storable = true;
              big_map_value = true;
              pushable = false;
              packable = false;
              comparable = false;
              duplicable = false;
            };
          examples =
            [
              ( "Pair \"KT1ThEdxfUcWUwqsdergy3QnbCWGHSUHeHJq\" 0x01 42",
                Ticket Bytes );
              ( "Pair \"KT1ThEdxfUcWUwqsdergy3QnbCWGHSUHeHJq\" Unit 42",
                Ticket Unit );
            ];
          typing_rules = [];
        }
  | I_CREATE_ACCOUNT ->
      Instruction
        {
          syntax = "CREATE_ACCOUNT";
          category = Deprecated Babylon;
          descr_short = "Deprecated: Originate an account without script";
          descr_long = None;
          since_proto = AlphaI;
          modified_in_proto = [];
          typing_rules = [];
          semantic_rules = [];
          examples = [];
        }
  | I_STEPS_TO_QUOTA ->
      Instruction
        {
          syntax = "STEPS_TO_QUOTA";
          category = Deprecated Babylon;
          descr_short =
            "Deprecated: Number of atomic computation steps that can be \
             performed with the remain gas";
          descr_long = None;
          since_proto = AlphaI;
          modified_in_proto = [];
          typing_rules = [];
          semantic_rules = [];
          examples = [];
        }
  | I_CAST | I_RENAME | K_view | D_Lambda_rec | I_VIEW | I_LAMBDA_REC
  | I_MIN_BLOCK_TIME | I_SUB_MUTEZ | I_TICKET_DEPRECATED | I_OPEN_CHEST | I_EMIT
  | I_BYTES | I_NAT | T_tx_rollup_l2_address | T_sapling_transaction_deprecated
  | T_chest_key | T_chest | H_constant ->
      Undocumented

let pp_instruction_short fmt (i : instruction_doc) =
  Format.fprintf fmt "@[<2>%s: %s@]" i.syntax i.descr_short

let pp_sapling_memo_size fmt = function
  | Abstract_memo_size s -> Format.fprintf fmt "%s" s
  | Concrete_memo_size n -> Format.fprintf fmt "%d" n

let rec pp_ty fmt = function
  | Abstract_type s -> Format.fprintf fmt "%s" s
  | Bool -> Format.fprintf fmt "bool"
  | Contract a -> Format.fprintf fmt "(contract %a)" pp_ty a
  | Int -> Format.fprintf fmt "int"
  | Key -> Format.fprintf fmt "key"
  | Key_hash -> Format.fprintf fmt "key_hash"
  | Lambda (a, b) -> Format.fprintf fmt "(lambda %a %a)" pp_ty a pp_ty b
  | List a -> Format.fprintf fmt "(list %a)" pp_ty a
  | Map (a, b) -> Format.fprintf fmt "(map %a %a)" pp_ty a pp_ty b
  | Big_map (a, b) -> Format.fprintf fmt "(big_map %a %a)" pp_ty a pp_ty b
  | Nat -> Format.fprintf fmt "nat"
  | Option a -> Format.fprintf fmt "(option %a)" pp_ty a
  | Or (a, b) -> Format.fprintf fmt "(or %a %a)" pp_ty a pp_ty b
  | Pair (a, l, b) ->
      Format.fprintf fmt "(pair %a %a %a)" pp_ty a pp_tys l pp_ty b
  | Set a -> Format.fprintf fmt "(set %a)" pp_ty a
  | Signature -> Format.fprintf fmt "signature"
  | String -> Format.fprintf fmt "string"
  | Bytes -> Format.fprintf fmt "bytes"
  | Mutez -> Format.fprintf fmt "mutez"
  | Timestamp -> Format.fprintf fmt "timestamp"
  | Unit -> Format.fprintf fmt "unit"
  | Operation -> Format.fprintf fmt "operation"
  | Address -> Format.fprintf fmt "address"
  | Sapling_transaction n ->
      Format.fprintf fmt "(sapling_transaction %a)" pp_sapling_memo_size n
  | Sapling_state n ->
      Format.fprintf fmt "(sapling_state %a)" pp_sapling_memo_size n
  | Chain_id -> Format.fprintf fmt "chain_id"
  | Never -> Format.fprintf fmt "never"
  | Bls12_381_g1 -> Format.fprintf fmt "bls12_381_g1"
  | Bls12_381_g2 -> Format.fprintf fmt "bls12_381_g2"
  | Bls12_381_fr -> Format.fprintf fmt "bls12_381_fr"
  | Ticket a -> Format.fprintf fmt "(ticket %a)" pp_ty a

and pp_tys fmt = function
  | Abstract_type_list -> Format.fprintf fmt "..."
  | Concrete_type_list l ->
      Format.pp_print_list
        ~pp_sep:(fun fmt () -> Format.fprintf fmt " ")
        pp_ty
        fmt
        l

let pp_type_short fmt (t : ty_doc) =
  Format.fprintf fmt "@[<2>%a: %s@]" pp_ty t.syntax t.description_short

let pp_prim_doc_short fmt p =
  match document_primitive p with
  | Keyword s ->
      Format.fprintf fmt "%s: %s" (Michelson_v1_primitives.string_of_prim p) s
  | Data_constructor s ->
      Format.fprintf fmt "%s: %s" (Michelson_v1_primitives.string_of_prim p) s
  | Instructions l ->
      Format.pp_print_list
        ~pp_sep:(fun fmt () -> Format.fprintf fmt "@;")
        pp_instruction_short
        fmt
        l
  | Instruction l -> pp_instruction_short fmt l
  | Type t -> pp_type_short fmt t
  | Undocumented ->
      Format.fprintf
        fmt
        "%s: Undocumented"
        (Michelson_v1_primitives.string_of_prim p)

let pp_category fmt = function
  | Control_structure -> Format.fprintf fmt "control structure"
  | Stack -> Format.fprintf fmt "stack manipulation"
  | Arithmetic -> Format.fprintf fmt "arithmetic"
  | Logic -> Format.fprintf fmt "logic"
  | Crypto -> Format.fprintf fmt "cryptography"
  | Blockchain -> Format.fprintf fmt "blockchain"
  | Data_structure -> Format.fprintf fmt "data structure"
  | Deprecated p ->
      Format.fprintf fmt "deprecated since %a" Protocol_naming.pp_protocol p
  | Tickets -> Format.fprintf fmt "ticket"

let pp_since fmt since_proto =
  let since_message =
    if since_proto <= Protocol_naming.current_proto then "Since"
    else "Proposed in"
  in
  Format.fprintf
    fmt
    "@[<2>%s %a@]"
    since_message
    Protocol_naming.pp_protocol
    since_proto

let pp_history fmt (since_proto, changes) =
  let pp_sep fmt () = Format.fprintf fmt "@;" in
  let pp_change fmt (proto, change) =
    Format.fprintf
      fmt
      "@[<2>Changed in %a:@ %s@]"
      Protocol_naming.pp_protocol
      proto
      change
  in
  Format.fprintf
    fmt
    "@[<0>%a@;%a@]"
    pp_since
    since_proto
    (Format.pp_print_list ~pp_sep pp_change)
    changes

let pp_rule fmt r =
  let len =
    List.fold_left
      (fun m s -> max m (String.length s))
      0
      (r.conclusion :: r.premisses)
  in
  let dashes = String.make len '-' in
  Format.fprintf
    fmt
    "@[<v>%a@;%s :: %s@;%s@]@;"
    (Format.pp_print_list
       ~pp_sep:(fun fmt () -> Format.fprintf fmt "@;")
       (fun fmt s -> Format.fprintf fmt "%s" s))
    r.premisses
    dashes
    r.name
    r.conclusion

let pp_rules =
  Format.pp_print_list ~pp_sep:(fun fmt () -> Format.fprintf fmt "@;") pp_rule

let pp_long_descr fmt = function
  | None -> ()
  | Some descr -> Format.fprintf fmt "@[<v 2>Description:@;%s@]@;" descr

let pp_instruction_long fmt i =
  Format.fprintf
    fmt
    "@[<v 2>%s: %s@;\
     @[<v 2>Category: %a@]@;\
     %a@[<v 2>History:@;\
     %a@]@;\
     @[<v 2>Typing:@;\
     %a@]@;\
     @[<v 2>Semantics:@;\
     %a@]@]"
    i.syntax
    i.descr_short
    pp_category
    i.category
    pp_long_descr
    i.descr_long
    pp_history
    (i.since_proto, i.modified_in_proto)
    pp_rules
    i.typing_rules
    pp_rules
    i.semantic_rules

let pp_attributes fmt attr =
  let {
    comparable;
    passable;
    storable;
    pushable;
    packable;
    big_map_value;
    duplicable;
  } =
    attr
  in
  let pp_bool fmt b = Format.fprintf fmt (if b then "yes" else "no") in
  Format.fprintf
    fmt
    "@[<v>Comparable: %a@;\
     Passable: %a@;\
     Storable: %a@;\
     Pushable: %a@;\
     Packable: %a@;\
     Big map value: %a@;\
     Duplicable: %a@]"
    pp_bool
    comparable
    pp_bool
    passable
    pp_bool
    storable
    pp_bool
    pushable
    pp_bool
    packable
    pp_bool
    big_map_value
    pp_bool
    duplicable

let pp_type_long fmt (t : ty_doc) =
  Format.fprintf
    fmt
    "@[<v 2>%a: %s@;\
     @[<v 2>Description:@;\
     %s@]@;\
     @[<v 2>History:@;\
     %a@]@;\
     @[<v 2>Attributes:@;\
     %a@]@;\
     @[<v 2>Typing:@;\
     %a@]@]"
    pp_ty
    t.syntax
    t.description_short
    t.description_long
    pp_history
    (t.since_proto, t.modified_in_proto)
    pp_attributes
    t.attributes
    pp_rules
    t.typing_rules

let pp_prim_doc_long fmt p =
  match document_primitive p with
  | Keyword s ->
      Format.fprintf fmt "%s: %s" (Michelson_v1_primitives.string_of_prim p) s
  | Data_constructor s ->
      Format.fprintf fmt "%s: %s" (Michelson_v1_primitives.string_of_prim p) s
  | Instructions l ->
      Format.pp_print_list
        ~pp_sep:(fun fmt () -> Format.fprintf fmt "@;")
        pp_instruction_long
        fmt
        l
  | Instruction l -> pp_instruction_long fmt l
  | Type t -> pp_type_long fmt t
  | Undocumented ->
      Format.fprintf
        fmt
        "%s: Undocumented"
        (Michelson_v1_primitives.string_of_prim p)

let pp_prim_doc fmt ~short p =
  if short then pp_prim_doc_short fmt p else pp_prim_doc_long fmt p
