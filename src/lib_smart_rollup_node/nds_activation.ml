(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

module Block_services = Tezos_shell_services.Block_services.Empty

type status = No_backend | Not_enabled | Pending of int32 | Active of int32

type mismatch = Needs_dual of int32 | Needs_irmin of int32

let backend_mismatch status ~level =
  match status with
  | No_backend | Not_enabled -> None
  | Pending activation_level ->
      if Compare.Int32.(level > activation_level) then
        Some (Needs_dual activation_level)
      else None
  | Active activation_level ->
      if Compare.Int32.(level <= activation_level) then
        Some (Needs_irmin activation_level)
      else None

let signals_path = ["smart_rollup"; "signals"]

(* This path exists on every chain that has a smart rollup. *)
let signals_parent_path = ["smart_rollup"]

let raw_signals_path = "context/raw/bytes/" ^ String.concat "/" signals_path

let signals_rpc_path = "context/smart_rollups/all/signals"

(* Same binary form as the protocol encoding of the stored signals. *)
let signals_encoding = Data_encoding.(list (tup2 string int32))

(* Copy of [Plugin.RPC.Sc_rollup.S.signals]: no protocol dependency here. *)
let signals_service =
  Tezos_rpc.Service.get_service
    ~description:"Signals recorded by Layer 1 for the canonical smart rollup."
    ~query:Tezos_rpc.Query.empty
    ~output:
      Data_encoding.(
        list (obj2 (req "name" (string' Plain)) (req "level" int32)))
    Tezos_rpc.Path.(
      Block_services.path / "context" / "smart_rollups" / "all" / "signals")

let signal_name = Tezos_scoru_wasm.Wasm_pvm_config.nds_host_functions_signal

(* Empty 404: no value at the path, or the endpoint does not serve it. *)
let is_missing_key trace =
  List.exists
    (function Tezos_rpc.Context.Not_found _ -> true | _ -> false)
    trace

let unserved_rpc_reason trace =
  let open Tezos_rpc_http.RPC_client_errors in
  let describe = function
    | Unauthorized_uri | Unexpected_status_code {code = `Unauthorized; _} ->
        Some "the endpoint refused it (401)"
    | Forbidden | Unexpected_status_code {code = `Forbidden; _} ->
        Some "the endpoint refused it (403)"
    | Method_not_allowed _ -> Some "the endpoint allows no GET on it (405)"
    | Unexpected_status_code {code = `Not_found; _} ->
        Some "the endpoint has no such path (404)"
    (* Any status code: a 500 or 200 proxy error page also reads as unserved. *)
    | Unexpected_content_type {received; _} ->
        Some
          (Format.sprintf
             "the endpoint answered %s rather than JSON, which is what a proxy \
              error page looks like"
             received)
    | _ -> None
  in
  List.find_map
    (function
      | Request_failed {error; uri; _} ->
          describe error
          |> Option.map (fun reason ->
                 Format.sprintf "%s: %s" (Uri.to_string uri) reason)
      | _ -> None)
    trace

(* A served signals RPC always answers, so its empty 404 means unserved. *)
let not_served_reason trace =
  match unserved_rpc_reason trace with
  | Some reason -> Some reason
  | None ->
      List.find_map
        (function
          | Tezos_rpc.Context.Not_found {uri; _} ->
              Some
                (Format.sprintf
                   "%s: the endpoint has no such path (404)"
                   (Uri.to_string uri))
          | _ -> None)
        trace

let of_raw_context raw_context =
  let open Result_syntax in
  match raw_context with
  | Tezos_shell_services.Block_services.Proof.Key bytes ->
      let* signals =
        Data_encoding.Binary.of_bytes signals_encoding bytes
        |> Result.map_error (fun error ->
               [
                 error_of_fmt
                   "Nds_activation: cannot decode the signal set at %s: %a"
                   (String.concat "/" signals_path)
                   Data_encoding.Binary.pp_read_error
                   error;
               ])
      in
      return (List.assoc_opt ~equal:String.equal signal_name signals)
  | Dir _ | Cut ->
      (* A [Dir] means that the Layer 1 storage layout changed. *)
      error_with
        "Nds_activation: %s is not a storage key"
        (String.concat "/" signals_path)

type reader = {
  signals_rpc :
    Tezos_shell_services.Block_services.block ->
    (string * int32) list tzresult Lwt.t;
  raw :
    Tezos_shell_services.Block_services.block ->
    depth:int ->
    string list ->
    Tezos_shell_services.Block_services.Proof.raw_context tzresult Lwt.t;
}

let reader_of_rpc cctxt ~chain =
  {
    signals_rpc =
      (fun block ->
        Tezos_rpc.Context.make_call2 signals_service cctxt chain block () ());
    raw =
      (fun block ~depth path ->
        Block_services.Context.read cctxt ~chain ~block ~depth path);
  }

let unserved ~reason =
  let path = Format.sprintf "%s and %s" signals_rpc_path raw_signals_path in
  Lwt_result_syntax.tzfail
    (Rollup_node_errors.Nds_signals_unreadable {path; reason})

let read_raw_signals ~signals_rpc_reason reader block =
  let open Lwt_result_syntax in
  let unserved reason =
    unserved ~reason:(signals_rpc_reason ^ ", then " ^ reason)
  in
  let*! read =
    (* At depth 0 the shell answers [Cut] for any value, so use depth 1. *)
    reader.raw block ~depth:1 signals_path
  in
  match read with
  | Ok raw_context -> Lwt.return (of_raw_context raw_context)
  | Error trace when is_missing_key trace -> (
      (* An unserved path gives the same 404, so read the parent path too. *)
      let*! parent = reader.raw block ~depth:0 signals_parent_path in
      match parent with
      | Ok _ -> return_none
      | Error trace -> (
          match not_served_reason trace with
          | Some reason ->
              unserved
                (Format.sprintf
                   "%s answered 404, and %s"
                   raw_signals_path
                   reason)
          | None -> fail trace))
  | Error trace -> (
      match unserved_rpc_reason trace with
      | Some reason -> unserved reason
      | None ->
          (* An unreachable Layer 1 must not read as "not activated". *)
          fail trace)

let read_with reader ~block =
  let open Lwt_result_syntax in
  let*! signals = reader.signals_rpc block in
  match signals with
  | Ok signals ->
      return (List.assoc_opt ~equal:String.equal signal_name signals)
  | Error trace -> (
      match not_served_reason trace with
      | Some signals_rpc_reason ->
          let*! () =
            Event.nds_signals_read_from_raw_context ~reason:signals_rpc_reason
          in
          read_raw_signals ~signals_rpc_reason reader block
      | None -> fail trace)

let read_signals cctxt ~chain ~block =
  read_with (reader_of_rpc cctxt ~chain) ~block

let of_row signal ~dual_open =
  match signal with
  | None -> Not_enabled
  | Some level -> if dual_open then Active level else Pending level

let select ~signal ~l2_head_level ~genesis_level =
  match signal with
  | None -> Not_enabled
  | Some activation_level ->
      let first_unprocessed_level =
        match l2_head_level with
        | Some level -> Int32.succ level
        | None -> genesis_level
      in
      if Compare.Int32.(first_unprocessed_level > activation_level) then
        Active activation_level
      else Pending activation_level

let check_import ~stored ~layer1 ~head_level =
  let expected =
    match layer1 with
    | Some level when Compare.Int32.(level <= head_level) -> Some level
    | Some _ | None -> None
  in
  let pp_level =
    Format.pp_print_option
      ~none:(fun ppf () -> Format.pp_print_string ppf "none")
      (fun ppf -> Format.fprintf ppf "level %ld")
  in
  Result_syntax.(
    if Option.equal Int32.equal stored expected then return_unit
    else
      error_with
        "The snapshot holds the NDS signal %a, but Layer 1 holds %a at or \
         below the snapshot head %ld."
        pp_level
        stored
        pp_level
        expected
        head_level)

let wasm_config = function
  | Active level | Pending level ->
      Tezos_scoru_wasm.Wasm_pvm_config.of_signals [(signal_name, level)]
  | No_backend | Not_enabled ->
      (* Unknown level: NDS is not activated on chain at any level. *)
      Tezos_scoru_wasm.Wasm_pvm_config.empty

let has_nds_marker context context_hash =
  let open Lwt_syntax in
  let* ctxt = Context.checkout context context_hash in
  match ctxt with
  | None -> return_false
  | Some ctxt -> (
      let* state = Context.PVMState.find ctxt in
      match state with
      | None -> return_false
      | Some state ->
          let+ marker =
            Context.PVMState.lookup
              state
              Tezos_smart_rollup_wasm_dual_state.nds_hash_path
          in
          Option.is_some marker)

module Internal_for_tests = struct
  type nonrec reader = reader = {
    signals_rpc :
      Tezos_shell_services.Block_services.block ->
      (string * int32) list tzresult Lwt.t;
    raw :
      Tezos_shell_services.Block_services.block ->
      depth:int ->
      string list ->
      Tezos_shell_services.Block_services.Proof.raw_context tzresult Lwt.t;
  }

  let read_with = read_with

  let signals_encoding = signals_encoding

  let of_raw_context = of_raw_context
end
