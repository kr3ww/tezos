(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

module Events = struct
  include Internal_event.Simple

  let section = ["smart_rollup_node"; "kernel_predownload"]

  let started =
    declare_2
      ~section
      ~name:"smart_rollup_node_predownload_kernel_started"
      ~msg:
        "started predownloading kernel {root_hash}, which activates at \
         {activation_timestamp}"
      ~level:Notice
      ("root_hash", Data_encoding.string)
      ("activation_timestamp", Time.Protocol.encoding)

  let succeeded =
    declare_1
      ~section
      ~name:"smart_rollup_node_predownload_kernel"
      ~msg:"kernel {root_hash} successfully predownloaded"
      ~level:Notice
      ("root_hash", Data_encoding.string)

  let failed =
    declare_3
      ~section
      ~name:"smart_rollup_node_predownload_kernel_failed"
      ~msg:
        "failed to predownload kernel {root_hash}, retrying in {delay} \
         seconds: {error}"
      ~level:Warning
      ~pp3:Error_monad.pp_print_trace
      ("root_hash", Data_encoding.string)
      ("delay", Data_encoding.float)
      ("error", Error_monad.trace_encoding)

  let crashed =
    declare_2
      ~section
      ~name:"smart_rollup_node_predownload_kernel_crashed"
      ~msg:"predownload of kernel {root_hash} stopped on exception {exn}"
      ~level:Error
      ("root_hash", Data_encoding.string)
      ("exn", Data_encoding.string)

  let lookup_failed =
    declare_1
      ~section
      ~name:"smart_rollup_node_kernel_upgrade_lookup_failed"
      ~msg:"failed to read the pending kernel upgrade: {exn}"
      ~level:Warning
      ("exn", Data_encoding.string)
end

type download = {root_hash : Hex.t; stopped : bool ref; promise : unit Lwt.t}

type t = download option Reference.rw

let init () = Reference.new_ None

let stop t =
  match Reference.get t with
  | None -> ()
  | Some download ->
      download.stopped := true ;
      Lwt.cancel download.promise ;
      Reference.set t None

let request_timeout = 10.

let max_retry_delay = 300.

let start t ~preimages_endpoint ~preimages ~concurrency ~retry_delay
    Etherlink_specific.{root_hash; activation_timestamp} =
  let open Lwt_syntax in
  let stopped = ref false in
  let hex = Hex.show root_hash in
  let max_retry_delay = Float.max retry_delay max_retry_delay in
  let download () =
    Lwt.catch
      (fun () ->
        let* () = Lwt_utils_unix.create_dir preimages in
        Kernel_download.download
          ~preimages_endpoint
          ~preimages
          ~root_hash
          ~concurrency
          ~timeout:request_timeout
          ())
      (function
        | (Stack_overflow | Out_of_memory) as exn -> Lwt.reraise exn
        | exn -> Lwt.return (error_of_exn exn |> TzTrace.make |> Result.error))
  in
  let rec loop retry_delay =
    let* result = download () in
    if !stopped then return_unit
    else
      match result with
      | Ok () -> Events.(emit succeeded) hex
      | Error trace ->
          let* () = Events.(emit failed) (hex, retry_delay, trace) in
          let* () = Lwt_unix.sleep retry_delay in
          loop (Float.min max_retry_delay (Float.max 1. (2. *. retry_delay)))
  in
  let promise =
    let* () = Events.(emit started) (hex, activation_timestamp) in
    loop retry_delay
  in
  Lwt.dont_wait
    (fun () -> promise)
    (function
      | Lwt.Canceled -> ()
      | exn ->
          Events.(emit__dont_wait__use_with_care crashed)
            (hex, Printexc.to_string exn)) ;
  Reference.set t (Some {root_hash; stopped; promise})

let on_head t (node_ctxt : _ Node_context.t) ctxt =
  let open Lwt_syntax in
  match node_ctxt.config.pre_images_endpoint with
  | Some preimages_endpoint
    when node_ctxt.config.etherlink && Kind.equal node_ctxt.kind Wasm_2_0_0 -> (
      let* upgrade =
        Lwt.catch
          (fun () ->
            let+ upgrade = Etherlink_specific.pending_kernel_upgrade ctxt in
            Some upgrade)
          (function
            | (Stack_overflow | Out_of_memory) as exn -> Lwt.reraise exn
            | exn ->
                let+ () =
                  Events.(emit lookup_failed) (Printexc.to_string exn)
                in
                None)
      in
      match (upgrade, Reference.get t) with
      | None, _ | Some None, None -> return_unit
      | Some None, Some _ ->
          stop t ;
          return_unit
      | Some (Some {root_hash; _}), Some download
        when Hex.show download.root_hash = Hex.show root_hash ->
          return_unit
      | Some (Some upgrade), _ ->
          stop t ;
          start
            t
            ~preimages_endpoint
            ~preimages:
              (Filename.concat node_ctxt.data_dir (Kind.to_string Wasm_2_0_0))
            ~concurrency:node_ctxt.config.pre_images_download_concurrency
            ~retry_delay:node_ctxt.config.loop_retry_delay
            upgrade ;
          return_unit)
  | _ -> return_unit
