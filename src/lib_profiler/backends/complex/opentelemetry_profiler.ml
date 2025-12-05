(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let initialize ?unique_identifier ?env ?telemetry_config ?data_dir
    ?service_namespace ?version ?level ?sections service_name =
  let service_name =
    match unique_identifier with
    | None -> service_name
    | Some id -> Format.sprintf "%s-%s" service_name id
  in
  let telemetry_config =
    let base_config =
      match telemetry_config with
      | Some config -> config
      | None ->
          let open Octez_telemetry.Opentelemetry_config in
          let c = default |> enable true in
          let gc_telemetry = {c.gc_telemetry with enable = true} in
          {c with gc_telemetry}
    in
    let base_config =
      match (unique_identifier, base_config.instance_id) with
      | Some id, None -> {base_config with instance_id = Some id}
      | _ -> base_config
    in
    match env with
    | Some environment -> {base_config with environment = Some environment}
    | None -> base_config
  in
  let data_dir =
    match data_dir with
    | Some dir -> dir
    | None -> Filename.concat (Filename.get_temp_dir_name ()) "octez-telemetry"
  in
  let service_namespace =
    match service_namespace with Some ns -> ns | None -> service_name
  in
  let version =
    match version with
    | Some v -> v
    | None -> Tezos_version_value.Bin_version.octez_version_string
  in
  (* Always delegate to the shared telemetry setup. Failures are logged but do
     not abort the caller. *)
  let setup () =
    Octez_telemetry.Opentelemetry_setup.setup
      ~data_dir
      ~service_namespace
      ~service_name
      ~version
      ?level
      ?sections
      telemetry_config
  in
  Lwt.dont_wait
    (fun () ->
      let open Lwt_syntax in
      let* res = setup () in
      match res with
      | Ok _cleanup -> Lwt.return_unit
      | Error err ->
          Format.eprintf
            "Failed to setup opentelemetry (%s): %a@."
            service_name
            Error_monad.pp_print_trace
            err ;
          Lwt.return_unit)
    (fun exn ->
      Format.eprintf
        "Failed to setup opentelemetry (%s): %s@."
        service_name
        (Printexc.to_string exn)) ;
  ()

let op_hash_to_trace_id op_hash =
  (* A trace id must be of 16 bytes. We use the first 16 bytes of an operation
     hash to make it replicable and unique enough. *)
  Bytes.sub (Tezos_crypto.Hashed.Operation_hash.to_bytes op_hash) 0 16
  |> Opentelemetry.Trace_id.of_bytes

let add_event ?attrs name =
  Octez_telemetry.Trace.add_event (fun () ->
      Opentelemetry.Event.make ?attrs name)

let add_attribute attrs id value =
  match attrs with None -> [(id, value)] | Some attrs -> (id, value) :: attrs

let trace ?force_new_trace_id ?trace_state ?service_name ?attrs ?kind ?trace_id
    ?parent ?scope ?links name k =
  Opentelemetry.Trace.with_
    ?force_new_trace_id
    ?trace_state
    ?service_name
    ?attrs
    ?kind
    ?trace_id
    ?parent
    ?scope
    ?links
    name
  @@ fun _scope -> k ()

let trace_operation op ?attrs =
  let op_hash =
    match op with `Operation op -> Operation.hash op | `Hash oph -> oph
  in
  let attrs =
    add_attribute
      attrs
      "operation_hash"
      (`String (Tezos_crypto.Hashed.Operation_hash.to_b58check op_hash))
  in
  trace ~trace_id:(op_hash_to_trace_id op_hash) ~attrs

let update_scope s f =
  match s with
  | Some s ->
      Opentelemetry_ambient_context.with_binding
        Opentelemetry.Scope.ambient_scope_key
        s
        f
  | None -> f ()

type config = {service_name : string; verbosity : Profiler.verbosity}

type state = State

type (_, _) Profiler.kind +=
  | Opentelemetry_profiler : (config, state) Profiler.kind

module Driver : Profiler.DRIVER with type config = config = struct
  type nonrec config = config

  type nonrec state = state

  let kind = Opentelemetry_profiler

  let encoding_case =
    Data_encoding.(
      case
        Json_only
        ~title:"opentelemetry"
        ~description:"Opentelemetry driver"
        (constant "opentelemetry")
        (function Profiler.View Opentelemetry_profiler -> Some () | _ -> None)
        (fun () -> Profiler.View Opentelemetry_profiler))

  let create _ = State

  let time ~cpu:_ _ = Simple_profiler.time ~cpu:None ()

  let record ~cpu:_ _ _ _ = ()

  let aggregate ~cpu:_ _ _ _ = ()

  let stop _ = ()

  let stamp ~cpu:_ _ _ _ = ()

  let mark _ _ _ = ()

  let span ~cpu:_ _ _ _ _ = ()

  let inc _ _ = ()

  let report ~cpu:_ _ = None

  let close _ = ()
end

let opentelemetry : config Profiler.driver =
  (module Driver : Profiler.DRIVER with type config = config)

let instance_maker driver ~verbosity ~directory:_ ~name =
  Profiler.instance driver {verbosity; service_name = name}

let () =
  Profiler_instance.register_backend
    ["opentelemetry"]
    instance_maker
    opentelemetry
