(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

open Cohttp_lwt_unix
open Errors

(* RPC helper functions *)

(* [catch_connection_errors ~node_addr f] runs [f], turning the connection
   errors it raises into [Cannot_connect_to_node]: [Unix.Unix_error]
   (connection refused or reset, host unreachable, timeout, ...) and Cohttp
   IO errors. Other exceptions are not connection errors and are re-raised. *)
let catch_connection_errors ~node_addr f =
  Lwt.catch f (function
    | Unix.Unix_error _ ->
        Lwt_result_syntax.tzfail (Cannot_connect_to_node node_addr)
    | e -> (
        (* Ugly hack to catch Cohttp IO errors (Cohttp_lwt_unix.IO.Io_error)
           that are not exported from the Cohttp library *)
        match Printexc.to_string e with
        | msg when String.starts_with ~prefix:"IO error:" msg ->
            Lwt_result_syntax.tzfail (Cannot_connect_to_node node_addr)
        | _ -> Lwt.reraise e))

let request_uri ~node_addr ~uri =
  let open Lwt_result_syntax in
  catch_connection_errors ~node_addr (fun () ->
      let*! resp = Client.get (Uri.of_string uri) in
      return resp)

(** [call_and_wrap_rpc ~node_addr ~uri ~f] makes the RPC call given
    by the [~uri] against [~node_addr], and in case of a well-formed
    response, it applies [~f] to it. *)
let call_and_wrap_rpc ~node_addr ~uri ~f =
  let open Lwt_result_syntax in
  let* resp, body = request_uri ~node_addr ~uri in
  (* The body is read lazily: the connection may be lost meanwhile. *)
  let* body_str =
    catch_connection_errors ~node_addr (fun () ->
        let*! body_str = Cohttp_lwt.Body.to_string body in
        return body_str)
  in
  match resp.status with
  | `OK ->
      let* json =
        match Data_encoding.Json.from_string body_str with
        | Ok json -> return json
        | Error e -> tzfail (Cannot_decode_node_data e)
      in
      f json
  | #Cohttp.Code.status_code ->
      tzfail
        (Unexpected_node_response
           {uri; status = Cohttp.Code.code_of_status resp.status})

(* Field extraction helpers *)

(** [get_field ~name json] extracts the field [~name] from the JSON object [json].
    It fails if [json] is not an object or if the field is missing. *)
let get_field ~name =
  let open Lwt_result_syntax in
  function
  | `O fields -> (
      match List.assoc_opt ~equal:( = ) name fields with
      | None -> tzfail (Cannot_decode_node_data ("missing field " ^ name))
      | Some v -> return v)
  | _ -> tzfail (Cannot_decode_node_data "not an object")

(** [get_int_field ~name json] extracts an integer field named [~name] from [json]. *)
let get_int_field ~name json =
  let open Lwt_result_syntax in
  let* v = get_field ~name json in
  match v with
  | `Float f when Float.is_integer f -> return (int_of_float f)
  | _ ->
      tzfail (Cannot_decode_node_data ("field " ^ name ^ " is not an integer"))

(** [get_string_field ~name json] extracts a string field named [~name] from [json]. *)
let get_string_field ~name json =
  let open Lwt_result_syntax in
  let* v = get_field ~name json in
  match v with
  | `String s -> return s
  | _ -> tzfail (Cannot_decode_node_data ("field " ^ name ^ " is not a string"))

(** [of_b58check ~name ~of_b58check_opt s] decodes the value [s] of the field
    [~name] with [of_b58check_opt]. *)
let of_b58check ~name ~of_b58check_opt s =
  let open Lwt_result_syntax in
  match of_b58check_opt s with
  | Some v -> return v
  | None ->
      tzfail
        (Cannot_decode_node_data ("field " ^ name ^ " is not a valid hash"))

(* RPC specific functions *)

let get_level ~node_addr =
  let uri =
    Format.sprintf "%s/chains/main/blocks/head/header/shell" node_addr
  in
  call_and_wrap_rpc ~node_addr ~uri ~f:(get_int_field ~name:"level")

let get_block_hash ~node_addr =
  let open Lwt_result_syntax in
  let uri = Format.sprintf "%s/chains/main/blocks/head/header" node_addr in
  call_and_wrap_rpc ~node_addr ~uri ~f:(fun json ->
      let* block_hash = get_string_field ~name:"hash" json in
      of_b58check
        ~name:"hash"
        ~of_b58check_opt:Block_hash.of_b58check_opt
        block_hash)

let get_next_protocol_hash ~node_addr =
  let open Lwt_result_syntax in
  let uri = Format.sprintf "%s/chains/main/blocks/head/metadata" node_addr in
  call_and_wrap_rpc ~node_addr ~uri ~f:(fun json ->
      let* next_protocol = get_string_field ~name:"next_protocol" json in
      of_b58check
        ~name:"next_protocol"
        ~of_b58check_opt:Protocol_hash.of_b58check_opt
        next_protocol)

let get_current_period ~node_addr =
  let open Lwt_result_syntax in
  let uri =
    Format.sprintf "%s/chains/main/blocks/head/votes/current_period" node_addr
  in
  call_and_wrap_rpc ~node_addr ~uri ~f:(fun json ->
      let* voting_period = get_field ~name:"voting_period" json in
      let* kind = get_string_field ~name:"kind" voting_period in
      let+ remaining = get_int_field ~name:"remaining" json in
      (kind, remaining))

let get_dal_health dal_node_rpc_ctxt =
  Tezos_rpc.Context.make_call
    Tezos_dal_node_services.Services.health
    dal_node_rpc_ctxt
    ()
    ()
    ()
