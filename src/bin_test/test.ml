open Tezos_base
open TzPervasives

let () =
  match Tezos_base_unix.Profiler_instance.selected_backend () with
  | Some profiler_maker -> (
      match profiler_maker ~directory:"/tmp" ~name:"main" with
      | Some instance -> Profiler.plug Profiler.main instance
      | None -> ())
  | None -> ()

module Profiler = (val Profiler.wrap Profiler.main)

let msg_size = 138 + 4

let number = 200

let[@warning "-26-27"] main env version worker label algo =
  let mk_msg i =
    let buf = Bytes.create msg_size in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let bls_keys =
    (* Profiler.record_f "generate all keys" @@ fun () -> *)
    List.map
      (fun i ->
        let _pkh, pk, sk =
          (* Profiler.aggregate_f "generate key" @@ fun () -> *)
          Signature.generate_key ~algo ()
        in
        let msg = mk_msg i in
        (i, (pk, sk, msg)))
      (1 -- number)
  in
  let bls_keys_and_signatures =
    List.map
      (fun (_i, (pk, sk, msg)) ->
        (* Profiler.aggregate_f "sign single message" @@ fun () -> *)
        (pk, sk, msg, Signature.sign sk msg))
      bls_keys
  in
  let old_version () =
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (assert (
       Stdlib.List.for_all
         (fun (pk, _sk, msg, signature) ->
           (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
           Signature.check pk signature msg)
         bls_keys_and_signatures)
     [@profiler.aggregate_f
       {verbosity = Notice} (Printf.sprintf "lwt_version%s" label)])
  in
  let lwt_eio_version () =
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (Lwt_list.iter_p
       (fun (pk, _sk, msg, signature) ->
         (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
         Tezos_workers_next.Workers.Neo.push_request_lwt
           ~label:"check_signature"
           worker
           (fun () -> assert (Signature.check pk signature msg))
           ())
       bls_keys_and_signatures
     [@profiler.aggregate_s
       {verbosity = Notice} (Printf.sprintf "eio32_version%s" label)])
  in
  let eio_version () =
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (Eio.Fiber.all
       (List.map
          (fun (pk, _sk, msg, signature) () ->
            (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
            Eio.Promise.await_exn
            @@ Tezos_workers_next.Workers.Neo.push_request
                 ~label:"check_signature"
                 worker
                 (fun () ->
                   (* Eio.Time.sleep env#clock 0.01 ; *)
                   assert (Signature.check pk signature msg))
                 ())
          bls_keys_and_signatures)
     [@profiler.aggregate_s
       {verbosity = Notice} (Printf.sprintf "eio32_version%s" label)])
  in
  match version with
  | "old" -> old_version ()
  | "eio" -> eio_version ()
  | _ -> Lwt_eio.run_lwt @@ lwt_eio_version

let () =
  let () = (() [@profiler.record {verbosity = Notice} "check"]) in
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun switch ->
  let worker =
    Tezos_workers_next.Workers.Neo.create ~domains:4 switch env#domain_mgr
  in
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun _token ->
  (* Profiler.record "Secp256k1" ; *)
  let version = Sys.argv.(1) in
  for _ = 1 to 100 do
    main env version worker "Secp256k1" Signature.Secp256k1 ;

    (* Profiler.stop () ; *)
    (* Profiler.record "Ed25519" ; *)
    main env version worker "Ed255519" Signature.Ed25519 ;
    (* Tezos_workers_next.Workers.Neo.shutdown worker ; *)
    (* Profiler.stop () ; *)
    (* Profiler.record "P256" ; *)
    main env version worker "P256" Signature.P256 ;
    (* Profiler.stop () ; *)
    (* Profiler.record "BLS" ; *)
    main env version worker "BLS" Signature.Bls
  done ;
  let () = (() [@profiler.stop]) in
  ()
