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

module Make (I : Injector_sigs.S) = struct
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
    module Tags = Injector_tags.Make (I.Parameters.Tag)
    module Tags_table = Hashtbl.Make (I.Parameters.Tag)

    type t = {
      injector_processes : External_injector_process.t list;
      injector_processes_table : External_injector_process.t Tags_table.t;
    }

    let init ~base_dir ~endpoint ~data_dir ~retention_period ~allowed_attempts
        ~injection_ttl
        ~(signers :
           (Signature.public_key_hash list
           * Injector_sigs.injection_strategy
           * I.Parameters.Tag.t list)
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
            return (tags, injector_process))
          signers
      in
      List.iter
        (fun (tags, injector_process) ->
          List.iter
            (fun tag ->
              Tags_table.replace injector_processes_table tag injector_process)
            tags)
        inj_processes ;
      let injector_processes = List.map snd inj_processes in
      return {injector_processes; injector_processes_table}

    let get_injector_process {injector_processes_table; _} tag =
      match Tags_table.find injector_processes_table tag with
      | None ->
          error_with "No injector process for tag %a" I.Parameters.Tag.pp tag
      | Some p -> Ok p

    let add_operation state op =
      let open Lwt_result_syntax in
      let tag = I.Parameters.operation_tag op in
      let*? injector_process = get_injector_process state tag in
      External_injector_process.add_operation injector_process op

    let operation_status state h =
      List.find_map_es
        (fun injector_process ->
          External_injector_process.operation_status injector_process h)
        state.injector_processes

    let close state =
      List.iter_s External_injector_process.close state.injector_processes
  end
end
