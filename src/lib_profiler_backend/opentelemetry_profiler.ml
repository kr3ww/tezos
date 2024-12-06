(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type context = {peer_id : Opentelemetry.value Ambient_context.key}

let context = {peer_id = Ambient_context.create_key ()}

let initialize service_name =
  Opentelemetry.Globals.service_name := service_name ;
  Opentelemetry.GC_metrics.basic_setup () ;

  Ambient_context.set_storage_provider (Ambient_context_lwt.storage ()) ;
  Opentelemetry_client_cohttp_lwt.setup ()

let set_peer_id peer_id k =
  Ambient_context.with_binding
    context.peer_id
    (`String (P2p_peer.Id.to_b58check peer_id))
    k

let oph_to_trace_id oph =
  Bytes.sub (Tezos_crypto.Hashed.Operation_hash.to_bytes oph) 0 16
  |> Opentelemetry.Trace_id.of_bytes

let add_event ?attrs name =
  Opentelemetry.(
    Scope.get_ambient_scope ()
    |> Option.iter @@ fun scope ->
       Trace.add_event scope @@ fun () -> Event.make ?attrs name)

let add_attribute attrs id value =
  match attrs with None -> [(id, value)] | Some attrs -> (id, value) :: attrs

let add_peer_id attrs =
  match Ambient_context.get context.peer_id with
  | Some peer_id -> Some (add_attribute attrs "peer_id" peer_id)
  | None -> attrs

let add_context attrs = add_peer_id attrs

let trace ?force_new_trace_id ?trace_state ?service_name ?attrs ?kind ?trace_id
    ?parent ?scope ?links name k =
  let attrs = add_context attrs in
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
  let oph =
    match op with `Operation op -> Operation.hash op | `Hash oph -> oph
  in
  let attrs =
    add_attribute
      attrs
      "operation_hash"
      (`String (Tezos_crypto.Hashed.Operation_hash.to_b58check oph))
  in
  trace ~trace_id:(oph_to_trace_id oph) ~attrs

type (_, _) Profiler.kind += Opentelemetry_profiler : ('a, 'b) Profiler.kind

type config = {service_name : string; verbosity : Profiler.verbosity}

module Driver = struct
  type nonrec config = config

  type state = State

  let kind = Opentelemetry_profiler

  let create _ = State

  let time _ = Simple_profiler.time ()

  let record _ _ _ = ()

  let aggregate _ _ _ = ()

  let stop _ = ()

  let stamp _ _ _ = ()

  let mark _ _ _ = ()

  let span _ _ _ _ = ()

  let inc _ _ = ()

  let report _ = None

  let close _ = ()
end

let opentelemetry : config Profiler.driver =
  (module Driver : Profiler.DRIVER with type config = config)

let () =
  Profiler_instance.register_backend
    ["opentelemetry"]
    (fun ~verbosity ~directory:_ ~name ->
      Profiler.instance opentelemetry {verbosity; service_name = name})
