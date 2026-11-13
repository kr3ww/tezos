(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let current_level_path = "/evm/world_state/blocks/current/number"

let durable_lookup state key_str =
  let open Lwt_syntax in
  let key = Tezos_scoru_wasm.Durable.key_of_string_exn key_str in
  let* storage = Wasm_2_0_0_utilities.decode_storage state in
  let durable =
    Tezos_scoru_wasm.Wasm_pvm_state.Internal_state.durable_of storage
  in
  let* res_opt = Tezos_scoru_wasm.Durable.find_value durable key in
  match res_opt with
  | None -> return_none
  | Some v ->
      let+ b = Tezos_lazy_containers.Chunked_byte_vector.to_bytes v in
      Some b

let pvm_state_lookup ctxt path =
  let open Lwt_syntax in
  let* state = Context.PVMState.find ctxt in
  match state with
  | None -> return_none
  | Some state -> durable_lookup state path

let current_level ctxt =
  let open Lwt_syntax in
  let+ bytes = pvm_state_lookup ctxt current_level_path in
  Option.map (fun bytes -> Bytes.to_string bytes |> Z.of_bits |> Z.to_int) bytes

type kernel_upgrade = {
  root_hash : Hex.t;
  activation_timestamp : Time.Protocol.t;
}

let kernel_upgrade_paths = ["/base/kernel_upgrade"; "/evm/kernel_upgrade"]

let fail_when cond reason = if cond then Error reason else Ok ()

let timestamp_size = 8

(* Returns whether the RLP item at [pos] in [s] is a list, with the offset and
   length of its payload. *)
let rlp_item s pos =
  let open Result_syntax in
  let len = String.length s in
  let* () = fail_when (pos >= len) "truncated value" in
  let long_header ~is_list len_of_len =
    let* () =
      fail_when (len_of_len > 4 || pos + 1 + len_of_len > len) "invalid length"
    in
    let payload_len = ref 0 in
    for i = 1 to len_of_len do
      payload_len := (!payload_len lsl 8) lor Char.code s.[pos + i]
    done ;
    return (is_list, pos + 1 + len_of_len, !payload_len)
  in
  let* is_list, offset, payload_len =
    match Char.code s.[pos] with
    | b when b < 0x80 -> return (false, pos, 1)
    | b when b <= 0xb7 -> return (false, pos + 1, b - 0x80)
    | b when b <= 0xbf -> long_header ~is_list:false (b - 0xb7)
    | b when b <= 0xf7 -> return (true, pos + 1, b - 0xc0)
    | b -> long_header ~is_list:true (b - 0xf7)
  in
  let* () = fail_when (offset + payload_len > len) "truncated value" in
  return (is_list, offset, payload_len)

let rlp_string s pos ~name =
  let open Result_syntax in
  let* is_list, offset, size = rlp_item s pos in
  let* () = fail_when is_list (name ^ " is not a string") in
  return (String.sub s offset size, offset + size)

let decode_kernel_upgrade bytes =
  let open Result_syntax in
  let s = Bytes.to_string bytes in
  let* is_list, offset, size = rlp_item s 0 in
  let* () = fail_when (not is_list) "not a list" in
  let* () =
    fail_when (offset + size <> String.length s) "trailing bytes after list"
  in
  let* root_hash, pos = rlp_string s offset ~name:"root hash" in
  let* root_hash = Kernel_download.root_hash_of_string root_hash in
  let* timestamp, pos = rlp_string s pos ~name:"timestamp" in
  let* () =
    fail_when
      (String.length timestamp <> timestamp_size)
      (Format.sprintf
         "timestamp has %d bytes instead of %d"
         (String.length timestamp)
         timestamp_size)
  in
  let* () = fail_when (pos <> offset + size) "not a two-field list" in
  return
    {
      root_hash;
      activation_timestamp =
        Time.Protocol.of_seconds (String.get_int64_le timestamp 0);
    }

module Events = struct
  include Internal_event.Simple

  let section = ["smart_rollup_node"; "etherlink"]

  let malformed_kernel_upgrade =
    declare_2
      ~section
      ~name:"smart_rollup_node_etherlink_malformed_kernel_upgrade"
      ~msg:"ignoring malformed kernel upgrade at {path}: {reason}"
      ~level:Warning
      ("path", Data_encoding.string)
      ("reason", Data_encoding.string)
end

let pending_kernel_upgrade ctxt =
  let open Lwt_syntax in
  let rec find = function
    | [] -> return_none
    | path :: paths -> (
        let* value = pvm_state_lookup ctxt path in
        match value with
        | None -> find paths
        | Some bytes -> (
            match decode_kernel_upgrade bytes with
            | Ok upgrade -> return_some upgrade
            | Error reason ->
                let* () =
                  Events.(emit malformed_kernel_upgrade) (path, reason)
                in
                return_none))
  in
  find kernel_upgrade_paths
