(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

(* Conveniences to construct RPC directory
   against a subcontext of the Node_context *)

open Tezos_rpc

module type PARAM = sig
  type prefix

  type context

  type subcontext

  val trace_with :
    ?service_name:string ->
    ?kind:Opentelemetry_proto.Trace.span_span_kind ->
    subcontext ->
    string ->
    (subcontext -> 'b Lwt.t) ->
    'b Lwt.t

  val scope_of_subcontext : subcontext -> Opentelemetry.Scope.t option

  val context_of_prefix : context -> prefix -> subcontext tzresult Lwt.t
end

module type PARAM_PREFIX = sig
  include PARAM

  val prefix : (unit, prefix) Path.t
end

module type SUBDIRECTORY = sig
  type prefix

  type context

  type subcontext

  val register0 :
    ([< Resto.meth], 'prefix, 'prefix, 'query, 'input, 'output) Service.t ->
    (subcontext -> 'query -> 'input -> 'output tzresult Lwt.t) ->
    unit

  val register1 :
    ( [< Resto.meth],
      'prefix,
      'prefix * 'param1,
      'query,
      'input,
      'output )
    Service.t ->
    (subcontext -> 'param1 -> 'query -> 'input -> 'output tzresult Lwt.t) ->
    unit

  val gen_register0 :
    ([< Resto.meth], 'prefix, 'prefix, 'query, 'input, 'output) Service.t ->
    (subcontext -> 'query -> 'input -> 'output Answer.t Lwt.t) ->
    unit

  val build_sub_directory : context -> prefix Directory.t
end

module Make_sub_directory (S : PARAM_PREFIX) = struct
  open S

  let directory : subcontext tzresult Tezos_rpc.Directory.t ref =
    ref Tezos_rpc.Directory.empty

  let service_name = "Rpc_server"

  let trace_name service =
    let prefix = Resto.Path.to_string prefix in
    let path = Tezos_rpc.Service.path service |> Resto.Path.to_string in
    let route = prefix ^ path in
    let meth =
      Tezos_rpc.Service.meth service |> Tezos_rpc.Service.string_of_meth
    in
    (meth, route, String.concat " " [meth; route])

  let trace_with trace_name ctx =
    trace_with ~kind:Span_kind_server ~service_name ctx trace_name

  let add_scope_attrs scope service a q meth route =
    match scope with
    | None -> ()
    | Some scope ->
        Opentelemetry.Scope.add_attrs scope (fun () ->
            let req = Tezos_rpc.Service.forge_partial_request service a q in
            let path, query =
              match String.split_on_char '?' (Uri.path_and_query req.uri) with
              | [] -> ("", "")
              | [p] -> (p, "")
              | p :: q :: _ -> (p, q)
            in
            [
              ("http.request.method", `String meth);
              ("http.route", `String route);
              ("url.path", `String path);
              ("url.query", `String query);
            ])

  let register service f =
    directory := Tezos_rpc.Directory.register !directory service f

  let register0 service f =
    let open Lwt_result_syntax in
    let service = Tezos_rpc.Service.subst0 service in
    let meth, route, trace_name = trace_name service in
    register service @@ fun (ctxt as a) query input ->
    let*? ctxt in
    trace_with trace_name ctxt @@ fun ctxt ->
    add_scope_attrs (scope_of_subcontext ctxt) service a query meth route ;
    f ctxt query input

  let register1 service f =
    let open Lwt_result_syntax in
    let service = Tezos_rpc.Service.subst1 service in
    let meth, route, trace_name = trace_name service in
    register service @@ fun ((ctxt, arg) as a) query input ->
    let*? ctxt in
    trace_with trace_name ctxt @@ fun ctxt ->
    add_scope_attrs (scope_of_subcontext ctxt) service a query meth route ;
    f ctxt arg query input

  let build_sub_directory node_ctxt =
    !directory
    |> Tezos_rpc.Directory.map (fun prefix ->
           context_of_prefix node_ctxt prefix)

  let gen_register service f =
    directory := Tezos_rpc.Directory.gen_register !directory service f

  let gen_register0 service f =
    let service = Tezos_rpc.Service.subst0 service in
    let meth, route, trace_name = trace_name service in
    gen_register service @@ fun (ctxt as a) query input ->
    match ctxt with
    | Error e -> Tezos_rpc.Answer.fail e
    | Ok ctxt ->
        trace_with trace_name ctxt @@ fun ctxt ->
        add_scope_attrs (scope_of_subcontext ctxt) service a query meth route ;
        f ctxt query input
end

module Make_directory (S : PARAM_PREFIX) = struct
  include Make_sub_directory (S)

  let of_subdirectory = Tezos_rpc.Directory.prefix S.prefix

  let build_directory node_ctxt =
    build_sub_directory node_ctxt |> Tezos_rpc.Directory.prefix S.prefix
end
