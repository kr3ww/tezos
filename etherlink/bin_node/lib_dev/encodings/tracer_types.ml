(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type error +=
  | Not_supported
  | Transaction_not_found of Ethereum_types.hash
  | Block_not_found of Ethereum_types.quantity
  | Trace_not_found

type tracer_config = {
  enable_return_data : bool;
  enable_memory : bool;
  disable_stack : bool;
  disable_storage : bool;
}

let default_tracer_config =
  {
    enable_return_data = false;
    enable_memory = false;
    disable_stack = false;
    disable_storage = false;
  }

let tracer_config_encoding =
  let open Data_encoding in
  conv
    (fun {enable_return_data; enable_memory; disable_stack; disable_storage} ->
      ( enable_return_data,
        enable_memory,
        disable_stack,
        disable_storage,
        false,
        5 ))
    (fun ( enable_return_data,
           enable_memory,
           disable_stack,
           disable_storage,
           _,
           _ ) ->
      {enable_return_data; enable_memory; disable_stack; disable_storage})
    (obj6
       (dft "enableReturnData" bool default_tracer_config.enable_return_data)
       (dft "enableMemory" bool default_tracer_config.enable_memory)
       (dft "disableStack" bool default_tracer_config.disable_stack)
       (dft "disableStorage" bool default_tracer_config.disable_storage)
       (dft "debug" bool false)
       (dft "limit" int31 5))

type tracer_kind = StructLogger

(* TODO: (#7212) make it return an error so that we can return an understadable
   error to the user. *)
(* Cannot be made a string_enum due to `"data_encoding.string_enum: cannot have a
   single case, use constant instead"`. *)
let tracer_kind_encoding =
  Data_encoding.(
    conv
      (fun StructLogger -> ())
      (fun () -> StructLogger)
      (constant "structLogger"))

type config = {
  tracer : tracer_kind;
  tracer_config : tracer_config;
  timeout : Time.System.Span.t;
  reexec : int64;
}

let default_config =
  {
    tracer = StructLogger;
    tracer_config = default_tracer_config;
    timeout = Time.System.Span.of_seconds_exn 5.;
    reexec = 128L;
  }

let config_encoding =
  let open Data_encoding in
  conv
    (fun {tracer; tracer_config; timeout; reexec} ->
      (tracer, tracer_config, timeout, reexec))
    (fun (tracer, tracer_config, timeout, reexec) ->
      {tracer; tracer_config; timeout; reexec})
    (obj4
       (dft "tracer" tracer_kind_encoding default_config.tracer)
       (dft "tracerConfig" tracer_config_encoding default_config.tracer_config)
       (dft "timeout" Time.System.Span.encoding default_config.timeout)
       (dft "reexec" int64 default_config.reexec))

type input = Ethereum_types.hash * config

let input_encoding =
  Helpers.encoding_with_optional_second_param
    Ethereum_types.hash_encoding
    config_encoding
    default_config

let input_rlp_encoder hash config =
  let open Rlp in
  (* See bool encoding for RLP: https://docs.rs/ethereum-rlp/latest/src/rlp/impls.rs.html#36-44 *)
  let bool_encoding b =
    if b then Value (Bytes.make 1 '\001') else Value Bytes.empty
  in
  let hash = Value (Ethereum_types.hash_to_bytes hash |> Bytes.of_string) in
  let return_data = bool_encoding config.tracer_config.enable_return_data in
  let memory = bool_encoding config.tracer_config.enable_memory in
  let stack = bool_encoding config.tracer_config.disable_stack in
  let storage = bool_encoding config.tracer_config.disable_storage in
  List [hash; return_data; memory; stack; storage] |> encode |> Bytes.to_string

let hex_encoding =
  let open Data_encoding in
  conv Hex.to_bytes_exn Hex.of_bytes bytes

type opcode_log = {
  pc : int64;
  op : string;
  gas : int64;
  gas_cost : int64;
  memory : Hex.t list;
  mem_size : int32 option;
  stack : Hex.t list;
  return_data : bytes;
  storage : (Hex.t * Hex.t) list;
  depth : int64;
  refund : int64;
  error : string;
}

let opcode_rlp_decoder bytes =
  let open Result_syntax in
  let* rlp = Rlp.decode bytes in
  match rlp with
  | Rlp.List
      [
        Value pc;
        Value op;
        Value gas;
        Value gas_cost;
        Value depth;
        Value error;
        List stack;
        Value memory;
        List storage;
      ] ->
      let pc = Bytes.to_string pc |> Z.of_bits |> Z.to_int64 in
      let op = Bytes.to_string op in
      let gas = Bytes.to_string gas |> Z.of_bits |> Z.to_int64 in
      let gas_cost = Bytes.to_string gas_cost |> Z.of_bits |> Z.to_int64 in
      let depth = Bytes.to_string depth |> Z.of_bits |> Z.to_int64 in
      let error = Bytes.to_string error in
      let stack =
        List.filter_map
          (function Rlp.List _ -> None | Rlp.Value v -> Some (Hex.of_bytes v))
          stack
      in
      let mem_size = Bytes.length memory |> Int32.of_int in
      let* chunks = TzString.chunk_bytes 32 memory in
      let memory = List.map Hex.of_string chunks in
      let storage =
        let parse_storage_index = function
          | Rlp.List [Value _; Value index; Value value] ->
              Some (Hex.of_bytes index, Hex.of_bytes value)
          | _ -> None
        in
        List.filter_map parse_storage_index storage
      in
      return
        {
          pc;
          op;
          gas;
          gas_cost;
          memory;
          mem_size = Some mem_size;
          stack;
          return_data = Bytes.empty;
          storage;
          depth;
          refund = 0L;
          error;
        }
  | _ -> tzfail (error_of_fmt "Invalid rlp encoding for opcode")

let opcode_encoding =
  let open Data_encoding in
  conv
    (fun {
           pc;
           op;
           gas;
           gas_cost;
           memory;
           mem_size;
           stack;
           return_data;
           storage;
           depth;
           refund;
           error;
         } ->
      ( ( pc,
          op,
          gas,
          gas_cost,
          memory,
          mem_size,
          stack,
          return_data,
          storage,
          depth ),
        (refund, error) ))
    (fun ( ( pc,
             op,
             gas,
             gas_cost,
             memory,
             mem_size,
             stack,
             return_data,
             storage,
             depth ),
           (refund, error) ) ->
      {
        pc;
        op;
        gas;
        gas_cost;
        memory;
        mem_size;
        stack;
        return_data;
        storage;
        depth;
        refund;
        error;
      })
    (merge_objs
       (obj10
          (req "pc" int64)
          (req "op" string)
          (req "gas" int64)
          (req "gasCost" int64)
          (req "memory" (list hex_encoding))
          (req "memSize" (option int32))
          (req "stack" (list hex_encoding))
          (req "returnData" bytes)
          (req "storage" (list (tup2 hex_encoding hex_encoding)))
          (req "depth" int64))
       (obj2 (req "refund" int64) (req "error" string)))

type output = {
  gas : int64;
  failed : (bool, Ethereum_types.hash) Either.t;
  return_value : Ethereum_types.hash;
  struct_logs : opcode_log list;
}

let failed_encoding =
  let open Data_encoding in
  union
    [
      case
        ~title:"bool"
        Json_only
        bool
        (function Either.Left b -> Some b | _ -> None)
        (fun b -> Either.Left b);
      case
        ~title:"hashed_error"
        Json_only
        Ethereum_types.hash_encoding
        (function Either.Right b -> Some b | _ -> None)
        (fun b -> Either.Right b);
    ]

let output_encoding =
  let open Data_encoding in
  conv
    (fun {gas; failed; return_value; struct_logs} ->
      (gas, failed, return_value, struct_logs))
    (fun (gas, failed, return_value, struct_logs) ->
      {gas; failed; return_value; struct_logs})
    (obj4
       (req "gas" int64)
       (req "failed" failed_encoding)
       (req "returnValue" Ethereum_types.hash_encoding)
       (req "structLogs" (list opcode_encoding)))

let output_binary_decoder ~gas ~failed ~return_value ~struct_logs =
  let open Result_syntax in
  let gas =
    Ethereum_types.decode_number gas |> fun (Ethereum_types.Qty z) ->
    Z.to_int64 z
  in
  let failed =
    if Bytes.length failed = 0 then Either.Left false
    else
      let (`Hex hex_value) = Hex.of_bytes failed in
      Either.Right (Ethereum_types.hash_of_string hex_value)
  in
  let return_value =
    let (`Hex hex_value) = Hex.of_bytes return_value in
    Ethereum_types.hash_of_string hex_value
  in
  let* struct_logs = List.map_e opcode_rlp_decoder struct_logs in
  return {gas; failed; return_value; struct_logs}
