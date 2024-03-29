(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Functori, <contact@functori.com>                       *)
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

module type S = sig
  module Parameters : Injector_sigs.PARAMETERS

  include Injector_sigs.TYPES with module Parameters := Parameters

  type simple_kind = Internal_process | External_process

  type kind =
    | Internal of {cctxt : Client_context.full; l1_ctxt : Layer_1.t}
    | External of {base_dir : string; endpoint : Uri.t; process_path : string}

  val init :
    data_dir:string ->
    ?retention_period:int ->
    ?allowed_attempts:int ->
    ?injection_ttl:int ->
    signers:
      (Signature.public_key_hash list
      * Injector_sigs.injection_strategy
      * Parameters.Tag.t list)
      list ->
    Parameters.state ->
    kind ->
    unit tzresult Lwt.t

  val kind : unit -> simple_kind

  val add_pending_operation :
    Parameters.Operation.t -> Inj_operation.id tzresult Lwt.t

  val inject : ?tags:Parameters.Tag.t list -> unit -> unit tzresult Lwt.t

  val operation_status : Inj_operation.Id.t -> status option tzresult Lwt.t

  val shutdown : unit -> unit Lwt.t
end

module Make (I : Injector_sigs.S) = struct
  include I

  type simple_kind = Internal_process | External_process

  type kind =
    | Internal of {cctxt : Client_context.full; l1_ctxt : Layer_1.t}
    | External of {base_dir : string; endpoint : Uri.t; process_path : string}

  module type S = sig
    val kind : simple_kind

    val add_pending_operation :
      Parameters.Operation.t -> Inj_operation.Id.t tzresult Lwt.t

    val inject : ?tags:Parameters.Tag.t list -> unit -> unit tzresult Lwt.t

    val operation_status : Inj_operation.Id.t -> status option tzresult Lwt.t

    val shutdown : unit -> unit Lwt.t
  end

  module Internal_injector = struct
    let kind = Internal_process

    include I

    let operation_status h = Lwt_result_syntax.return (operation_status h)

    let inject ?tags () =
      let open Lwt_result_syntax in
      let*! () = inject ?tags () in
      return_unit
  end

  module External_injection = External_injection.Make (I)

  module External_injector_process = struct
    include Tezos_base_unix.External_process.Make (External_injection)

    let add_operation injector o =
      let request = External_injection.Add_operation o in
      send_request injector request

    let inject injector =
      let request = External_injection.Inject in
      send_request injector request

    let operation_status injector h =
      let request = External_injection.Operation_status h in
      send_request injector request
  end

  module External_injectors = struct
    module Tags = Injector_tags.Make (Parameters.Tag)
    module Tags_table = Hashtbl.Make (Parameters.Tag)

    let kind = External_process

    let injector_processes : (External_injector_process.t * Tags.t) list ref =
      ref []

    let injector_processes_table : External_injector_process.t Tags_table.t =
      Tags_table.create 7

    let init ~base_dir ~endpoint ~data_dir ~retention_period ~allowed_attempts
        ~injection_ttl
        ~(signers :
           (Signature.public_key_hash list
           * Injector_sigs.injection_strategy
           * Parameters.Tag.t list)
           list) state ~process_path =
      let open Lwt_result_syntax in
      let internal_events =
        Tezos_base_unix.Internal_event_unix.make_with_defaults
          ~enable_default_daily_logs_at:
            Filename.Infix.(data_dir // "daily_logs")
          ()
      in
      let* inj_processes =
        List.map_ep
          (fun (signers, strategy, tags) ->
            let parameters =
              {
                External_injection.base_dir;
                endpoint;
                data_dir;
                retention_period;
                allowed_attempts;
                injection_ttl;
                signers;
                strategy;
                tags;
                internal_events;
                state;
              }
            in
            let* injector_process =
              External_injector_process.init parameters ~process_path
            in
            return (injector_process, Tags.of_list tags))
          signers
      in
      List.iter
        (fun (injector_process, tags) ->
          Tags.iter
            (fun tag ->
              Tags_table.replace injector_processes_table tag injector_process)
            tags)
        inj_processes ;
      injector_processes := inj_processes ;
      return_unit

    let get_injector_process tag =
      match Tags_table.find injector_processes_table tag with
      | None ->
          error_with "No injector process for tag %a" Parameters.Tag.pp tag
      | Some p -> Ok p

    let add_pending_operation op =
      let open Lwt_result_syntax in
      let tag = Parameters.operation_tag op in
      let*? injector_process = get_injector_process tag in
      External_injector_process.add_operation injector_process op

    let has_tag_in ~tags proc_tags =
      match tags with
      | None ->
          (* Not filtering on tags *)
          true
      | Some tags -> not (Tags.disjoint proc_tags tags)

    let inject ?tags () =
      let open Lwt_result_syntax in
      let tags = Option.map Tags.of_list tags in
      List.iter_ep
        (fun (proc, proc_tags) ->
          if has_tag_in ~tags proc_tags then
            External_injector_process.inject proc
          else return_unit)
        !injector_processes

    let operation_status h =
      List.find_map_es
        (fun (injector_process, _) ->
          External_injector_process.operation_status injector_process h)
        !injector_processes

    let shutdown () =
      List.iter_p
        (fun (proc, _) -> External_injector_process.close proc)
        !injector_processes
  end

  let module_ = ref (module Internal_injector : S)

  let init ~data_dir ?retention_period ?allowed_attempts ?injection_ttl
      ~(signers :
         (Signature.public_key_hash list
         * Injector_sigs.injection_strategy
         * Parameters.Tag.t list)
         list) state =
    let open Lwt_result_syntax in
    function
    | Internal {cctxt; l1_ctxt} ->
        let* () =
          Internal_injector.init
            cctxt
            ~data_dir
            ?retention_period
            ?allowed_attempts
            ?injection_ttl
            l1_ctxt
            state
            ~signers
        in
        module_ := (module Internal_injector) ;
        return_unit
    | External {base_dir; endpoint; process_path} ->
        let* () =
          External_injectors.init
            ~base_dir
            ~endpoint
            ~data_dir
            ~retention_period
            ~allowed_attempts
            ~injection_ttl
            ~signers
            state
            ~process_path
        in
        module_ := (module External_injectors) ;
        return_unit

  let kind () =
    let (module IP) = !module_ in
    IP.kind

  let add_pending_operation o =
    let (module IP) = !module_ in
    IP.add_pending_operation o

  let operation_status o =
    let (module IP) = !module_ in
    IP.operation_status o

  let inject ?tags () =
    let (module IP) = !module_ in
    IP.inject ?tags ()

  let shutdown () =
    let (module IP) = !module_ in
    IP.shutdown ()
end
