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

let with_scope f = f (Opentelemetry.Scope.get_ambient_scope ())

let update_scope s f =
  match s with
  | Some s ->
      Ambient_context.with_binding Opentelemetry.Scope.ambient_scope_key s f
  | None -> f ()

type (_, _) Profiler.kind += Opentelemetry_profiler : ('a, 'b) Profiler.kind

type config = {service_name : string; verbosity : Profiler.verbosity}

module Encoding = struct
  let trace_id_encoding =
    let open Data_encoding in
    conv Opentelemetry.Trace_id.to_bytes Opentelemetry.Trace_id.of_bytes bytes

  let span_id_encoding =
    let open Data_encoding in
    conv Opentelemetry.Span_id.to_bytes Opentelemetry.Span_id.of_bytes bytes

  let value_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"Int"
          (Tag 0)
          int31
          (function `Int i -> Some i | _ -> None)
          (fun i -> `Int i);
        case
          ~title:"String"
          (Tag 1)
          string
          (function `String s -> Some s | _ -> None)
          (fun s -> `String s);
        case
          ~title:"Bool"
          (Tag 2)
          bool
          (function `Bool b -> Some b | _ -> None)
          (fun b -> `Bool b);
        case
          ~title:"Float"
          (Tag 3)
          float
          (function `Float f -> Some f | _ -> None)
          (fun f -> `Float f);
        case
          ~title:"None"
          (Tag 4)
          unit
          (function `None -> Some () | _ -> None)
          (fun () -> `None);
      ]

  let attr_encoding = Data_encoding.(tup2 string value_encoding)

  module Proto = struct
    open Opentelemetry_proto.Common

    let array_value_encoding any_value_encoding : array_value Data_encoding.t =
      let open Data_encoding in
      conv
        (fun ({values} : array_value) -> values)
        (fun values -> {values})
        (list any_value_encoding)

    let key_value_encoding any_value_encoding =
      let open Data_encoding in
      conv
        (fun {key; value} -> (key, value))
        (fun (key, value) -> {key; value})
        (tup2 string (option any_value_encoding))

    let key_no_value_encoding =
      let open Data_encoding in
      conv (fun {key; _} -> key) (fun key -> {key; value = None}) string

    let kvlist_value_encoding : key_value_list Data_encoding.t =
      let open Data_encoding in
      conv
        (fun ({values} : key_value_list) -> values)
        (fun values -> {values})
        (list key_no_value_encoding)

    let any_value_encoding =
      let open Data_encoding in
      mu "any_value_encoding" (fun any_value_encoding ->
          dynamic_size
          @@ union
               [
                 case
                   ~title:"String_value"
                   (Tag 0)
                   string
                   (function String_value s -> Some s | _ -> None)
                   (fun s -> String_value s);
                 case
                   ~title:"Bool_value"
                   (Tag 1)
                   bool
                   (function Bool_value b -> Some b | _ -> None)
                   (fun b -> Bool_value b);
                 case
                   ~title:"Int_value"
                   (Tag 2)
                   int64
                   (function Int_value i -> Some i | _ -> None)
                   (fun i -> Int_value i);
                 case
                   ~title:"Double_value"
                   (Tag 3)
                   float
                   (function Double_value f -> Some f | _ -> None)
                   (fun f -> Double_value f);
                 case
                   ~title:"Array_value"
                   (Tag 4)
                   (array_value_encoding any_value_encoding)
                   (function Array_value a -> Some a | _ -> None)
                   (fun a -> Array_value a);
                 case
                   ~title:"Kvlist_value_value"
                   (Tag 5)
                   kvlist_value_encoding
                   (function Kvlist_value a -> Some a | _ -> None)
                   (fun a -> Kvlist_value a);
                 case
                   ~title:"Bytes_value"
                   (Tag 6)
                   bytes
                   (function Bytes_value b -> Some b | _ -> None)
                   (fun b -> Bytes_value b);
               ])
  end

  let event_encoding =
    let open Data_encoding in
    let open Opentelemetry_proto.Trace in
    conv
      (fun {time_unix_nano; name; attributes; dropped_attributes_count} ->
        (time_unix_nano, name, attributes, dropped_attributes_count))
      (fun (time_unix_nano, name, attributes, dropped_attributes_count) ->
        {time_unix_nano; name; attributes; dropped_attributes_count})
      (obj4
         (req "time_unix_nano" int64)
         (req "name" string)
         (req
            "attributes"
            (list (Proto.key_value_encoding Proto.any_value_encoding)))
         (req "dropped_attributes_count" int32))

  let scope_encoding : Opentelemetry.Scope.t Data_encoding.t =
    let open Data_encoding in
    let open Opentelemetry.Scope in
    conv
      (fun {trace_id; span_id; events; attrs} ->
        (trace_id, span_id, events, attrs))
      (fun (trace_id, span_id, events, attrs) ->
        {trace_id; span_id; events; attrs})
      (obj4
         (req "trace_id" trace_id_encoding)
         (req "span_id" span_id_encoding)
         (req "events" (list event_encoding))
         (req "attrs" (list attr_encoding)))
end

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
