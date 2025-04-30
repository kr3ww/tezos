(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type level = {level : int32; cycle : int32; cycle_position : int32}

type error += Serialization_for_conversion of string * string

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.dev.tezlink.conversion_failure"
    ~title:"Failed to convert a value through serialization"
    ~description:
      "Failed to convert a value to a protocol private datatype through \
       serialization."
    ~pp:(fun ppf (name, error) ->
      Format.fprintf
        ppf
        "Failed to convert a value of type %s to a protocol private datatype \
         through serialization: %s"
        name
        error)
    Data_encoding.(obj2 (req "type_name" string) (req "error_msg" string))
    (function
      | Serialization_for_conversion (name, error) -> Some (name, error)
      | _ -> None)
    (fun (name, error) -> Serialization_for_conversion (name, error))

let convert_using_serialization ~name ~dst ~src value =
  let open Result_syntax in
  let* bytes =
    Data_encoding.Binary.to_bytes src value
    |> Result.map_error_e (fun e ->
           tzfail
           @@ Serialization_for_conversion
                ( name,
                  Format.asprintf "%a" Data_encoding.Binary.pp_write_error e ))
  in
  Data_encoding.Binary.of_bytes dst bytes
  |> Result.map_error_e (fun e ->
         tzfail
         @@ Serialization_for_conversion
              (name, Format.asprintf "%a" Data_encoding.Binary.pp_read_error e))

module Contract = struct
  type t = Tezlink_imports.Alpha_context.Contract.t

  let encoding = Tezlink_imports.Alpha_context.Contract.encoding

  let of_implicit c = Tezlink_imports.Alpha_context.Contract.Implicit c

  let of_b58check s =
    Tezlink_imports.Imported_env.wrap_tzresult
    @@ Tezlink_imports.Alpha_context.Contract.of_b58check s
end

module Operation = struct
  module ImportedOperation = Tezlink_imports.Alpha_context.Operation

  type t = Tezlink_imports.Alpha_context.packed_operation

  let encoding = Tezlink_imports.Alpha_context.Operation.encoding

  let hash_operation op =
    let hash = ImportedOperation.hash_packed op in
    let (`Hex hex) = Operation_hash.to_hex hash in
    Ethereum_types.Hash (Ethereum_types.Hex hex)

  let simple_transfer =
    let open Result_syntax in
    let* branch =
      Tezos_crypto.Hashed.Block_hash.of_hex
        (`Hex
          "8fcf233671b6a04fcf679d2a381c2544ea6c1ea29ba6157776ed8423e7c02934")
    in
    let shell = Operation.{branch} in
    let open Tezlink_imports.Alpha_context in
    let content =
      Manager_operation
        {
          source =
            Tezlink_imports.Imported_env.Signature.Public_key_hash
            .of_b58check_exn
              "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx";
          fee = Tez.zero;
          counter = Manager_counter.Internal_for_tests.of_int 0;
          operation =
            Transaction
              {
                amount = Tez.of_mutez_exn 10L;
                parameters = Script.unit_parameter;
                entrypoint = Entrypoint.default;
                destination =
                  Contract.Implicit
                    (Tezlink_imports.Imported_env.Signature.Public_key_hash
                     .of_b58check_exn
                       "tz1gjaF81ZRRvdzjobyfVNsAeSC6PScjfQwN");
              };
          gas_limit = Gas.Arith.zero;
          storage_limit = Z.zero;
        }
    in
    let contents = Single content in
    let protocol_data = {contents; signature = None} in
    Ok {shell; protocol_data = Operation_data protocol_data}

  let to_bytes_exn op = Data_encoding.Binary.to_bytes_exn encoding op
end

module Tez = struct
  include Tezlink_imports.Alpha_context.Tez

  let of_string_exn str =
    match of_string str with
    | None ->
        raise (Invalid_argument (Printf.sprintf "Invalid tez value: %s" str))
    | Some s -> s
end
