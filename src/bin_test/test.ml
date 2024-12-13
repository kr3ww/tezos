(* run with

   TEZOS_PPX_PROFILER=t dune build src/bin_test && PROFILING="main->debug" PROFILING_BACKEND=txt _build/default/src/bin_test/test.exe eio 32
*)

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

module Name = struct
  type t = string

  let encoding = Data_encoding.string

  let base = ["test"; "main"]

  let pp = Format.pp_print_string

  let equal = String.equal
end

module Request = struct
  type (_, _) t =
    | Check_signature :
        Signature.public_key * Signature.t * Bytes.t
        -> (bool, exn) t

  type view = Signature.public_key

  let encoding = Signature.Public_key.encoding

  let pp = Signature.Public_key.pp

  let view (type a b) (req : (a, b) t) : view =
    match req with Check_signature (pk, _signature, _msg) -> pk
end

module Types = struct
  type parameters = unit

  type state = unit
end

module Worker = Tezos_workers_next.Workers.Worker (Name) (Request) (Types)

type t = Worker.infinite Worker.queue Worker.t

let on_request : type a b. t -> (a, b) Request.t -> (a, b) result =
 fun _w req ->
  match req with
  | Request.Check_signature (pk, signature, msg) ->
      Ok (Signature.check pk signature msg)

let msg_size = 138 + 4

let number = 20000

let[@warning "-26-27"] main env version worker label algo =
  let label = Printf.sprintf "%s" label in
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
  let old_version w =
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (assert (
       Stdlib.List.for_all
         (fun (pk, _sk, msg, signature) ->
           (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
           Signature.check pk signature msg)
         bls_keys_and_signatures)
     [@profiler.aggregate_f {verbosity = Notice} (Printf.sprintf "%s" label)])
  in
  let lwt_eio_version () =
    let open Lwt_syntax in
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (Lwt_list.for_all_p
       (fun (pk, _sk, msg, signature) ->
         (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
         let* r =
           Worker.push_request_lwt
             ~label:"check_signature"
             worker
             (Request.Check_signature (pk, signature, msg))
         in
         match r with Ok b -> Lwt.return b | Error _ -> Lwt.return_false)
       bls_keys_and_signatures
     [@profiler.aggregate_s {verbosity = Notice} (Printf.sprintf "%s" label)])
  in
  let eio_version () =
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (Eio.Fiber.all
       (Stdlib.List.map
          (fun (pk, _sk, msg, signature) () ->
            (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
            let res =
              Eio.Promise.await
                (Worker.push_request
                   ~label:"check_signature"
                   worker
                   (* Eio.Time.sleep env#clock 0.01 ; *)
                   (Request.Check_signature (pk, signature, msg)))
            in
            match res with Ok b -> assert b | Error _ -> assert false)
          bls_keys_and_signatures)
     [@profiler.aggregate_f {verbosity = Notice} (Printf.sprintf "%s" label)])
  in
  match version with
  | "old" -> old_version ()
  | "eio" -> eio_version ()
  | _ -> assert (Lwt_eio.run_lwt @@ lwt_eio_version)

(* module Handlers = struct *)
(*   type self = t *)

(*   type launch_error = error list *)

(*   let on_launch _ _ _ = Ok () *)

(*   let on_close _ = () *)

(*   let on_error _ _ _ _ = Error [] *)

(*   let on_completion _ _ _ _ = () *)

(*   let on_no_request _ = () *)

(*   let on_request w req = on_request w req *)
(* end *)

module Handlers = struct
  type self = t

  type launch_error = error list

  let on_launch _ _ _ =
    (* Eio.traceln "on launch@." ; *)
    Lwt.return @@ Ok ()

  let on_close _ =
    (* Eio.traceln "on close@." ; *)
    Lwt.return @@ ()

  let on_error _ _ _ _ =
    (* Eio.traceln "on error@." ; *)
    Lwt.return @@ Error []

  let on_completion (type a b) _w (req : (a, b) Request.t) (res : a) status =
    ignore req ;
    ignore res ;
    ignore status ;
    (* Eio.traceln "on completion@." ; *)
    (* Eio.traceln "status: %a@." Worker_types.pp_status status ; *)
    (* (match req with *)
    (* | Request.Check_signature (_, _, _) -> *)
    (*     Eio.traceln *)
    (*       "Check_signature %a -> res: %b@." *)
    (*       Request.pp *)
    (*       (Request.view req) *)
    (*       res) ; *)
    Lwt.return @@ ()

  let on_no_request _ = Lwt.return @@ ()

  let on_request w req = Lwt.return @@ on_request w req
end

module Eio_Handlers = struct
  type self = t

  type launch_error = error list

  let on_launch _ _ _ =
    (* Eio.traceln "on launch@." ; *)
    Ok ()

  let on_close _ =
    (* Eio.traceln "on close@." ; *)
    ()

  let on_error _ _ _ _ =
    (* Eio.traceln "on error@." ; *)
    Error []

  let on_completion (type a b) _w (req : (a, b) Request.t) (res : a) status =
    ignore req ;
    ignore res ;
    ignore status ;
    (* Eio.traceln "on completion@." ; *)
    (* Eio.traceln "status: %a@." Worker_types.pp_status status ; *)
    (* (match req with *)
    (* | Request.Check_signature (_, _, _) -> *)
    (*     Eio.traceln *)
    (*       "Check_signature %a -> res: %b@." *)
    (*       Request.pp *)
    (*       (Request.view req) *)
    (*       res) ; *)
    ()

  let on_no_request _ = ()

  let on_request w req = on_request w req
end

module Lwt_worker = Tezos_workers.Worker.MakeSingle (Name) (Request) (Types)

let table = Lwt_worker.create_table Lwt_worker.Queue

type lwt_t = Lwt_worker.infinite Lwt_worker.queue Lwt_worker.t

let lwt_on_request : type a b. lwt_t -> (a, b) Request.t -> (a, b) result =
 fun _w req ->
  match req with
  | Request.Check_signature (pk, signature, msg) ->
      Ok (Signature.check pk signature msg)

module Lwt_Handlers = struct
  type self = lwt_t

  type launch_error = error list

  let on_launch _ _ _ =
    (* Eio.traceln "on launch@." ; *)
    Lwt.return @@ Ok ()

  let on_close _ =
    (* Eio.traceln "on close@." ; *)
    Lwt.return @@ ()

  let on_error _ _ _ _ =
    (* Eio.traceln "on error@." ; *)
    Lwt.return @@ Error []

  let on_completion (type a b) _w (req : (a, b) Request.t) (res : a) status =
    ignore req ;
    ignore res ;
    ignore status ;
    (* Eio.traceln "on completion@." ; *)
    (* Eio.traceln "status: %a@." Worker_types.pp_status status ; *)
    (* (match req with *)
    (* | Request.Check_signature (_, _, _) -> *)
    (*     Eio.traceln *)
    (*       "Check_signature %a -> res: %b@." *)
    (*       Request.pp *)
    (*       (Request.view req) *)
    (*       res) ; *)
    Lwt.return @@ ()

  let on_no_request _ = Lwt.return @@ ()

  let on_request w req = Lwt.return @@ lwt_on_request w req
end

let[@warning "-26-27"] main_lwt env version worker label algo =
  let label = Printf.sprintf "%s" label in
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
  let lwt_eio_version () =
    let open Lwt_syntax in
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (Lwt_list.for_all_p
       (fun (pk, _sk, msg, signature) ->
         (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
         let* r =
           Lwt_worker.Queue.push_request_and_wait
             worker
             (Request.Check_signature (pk, signature, msg))
         in
         match r with Ok b -> Lwt.return b | Error _ -> Lwt.return_false)
       bls_keys_and_signatures
     [@profiler.aggregate_s {verbosity = Notice} (Printf.sprintf "%s" label)])
  in
  assert (Lwt_eio.run_lwt @@ lwt_eio_version)

let run worker env version =
  (* Profiler.record "Secp256k1" ; *)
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

let () =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun switch ->
  let version = Sys.argv.(1) in
  ( Lwt_eio.with_event_loop ~clock:env#clock @@ fun _token ->
    (* Lwt worker running with lwt handlers@. *)
    let () =
      (() [@profiler.record {verbosity = Notice} "lwt_worker_lwt_handlers"])
    in
    let worker =
      Lwt_eio.run_lwt @@ fun () ->
      Lwt_worker.launch
        table
        "main_worker"
        ()
        (* Worker.Queue *)
        (* ~name:"main_worker" *)
        (* () *)
        (* ~sw:switch *)
        (* env#domain_mgr *)
        (module Lwt_Handlers)
    in
    Eio.traceln "Lwt Worker running with lwt handlers@." ;
    let worker = match worker with Ok w -> w | Error _ -> assert false in

    (* Profiler.record "Secp256k1" ; *)
    main_lwt env version worker "Secp256k1" Signature.Secp256k1 ;

    (* Profiler.stop () ; *)
    (* Profiler.record "Ed25519" ; *)
    main_lwt env version worker "Ed255519" Signature.Ed25519 ;
    (* Tezos_workers_next.Workers.Neo.shutdown worker ; *)
    (* Profiler.stop () ; *)
    (* Profiler.record "P256" ; *)
    main_lwt env version worker "P256" Signature.P256 ;
    (* Profiler.stop () ; *)
    (* Profiler.record "BLS" ; *)
    main_lwt env version worker "BLS" Signature.Bls ;
    (* Eio.traceln "Calling shutdown@." ; *)
    let _ = Lwt_worker.shutdown worker in

    (* Profiler.stop () ; *)
    let () = (() [@profiler.stop]) in

    (* Eio Worker running with Lwt handler *)
    let () =
      (() [@profiler.record {verbosity = Notice} "eio_worker_lwt_handlers"])
    in
    let worker =
      Worker.create
        Worker.Queue
        ~name:"main_worker"
        ()
        ~sw:switch
        env#domain_mgr
        (module Handlers)
    in
    Eio.traceln "Eio Worker running with lwt handlers@." ;
    let worker = match worker with Ok w -> w | Error _ -> assert false in

    run worker env version ;
    let _ = Worker.shutdown worker in

    (* Profiler.stop () ; *)
    let () = (() [@profiler.stop]) in
    () ) ;

  (* Eio Worker running with Eio handler *)
  let rec bench_all domains =
    if domains > int_of_string Sys.argv.(2) then ()
    else (
      Eio.traceln
        "Eio Worker running with eio handlers and %d domains@."
        domains ;
      let () =
        (()
        [@profiler.record
          {verbosity = Notice}
            (Format.sprintf "eio_worker_eio_handler_%d_domains" domains)])
      in
      Eio_main.run @@ fun env ->
      Eio.Switch.run @@ fun switch ->
      let worker =
        Worker.create_eio
          Worker.Queue
          ~domains
          ~name:"main_worker"
          ()
          ~sw:switch
          env#domain_mgr
          (module Eio_Handlers)
      in

      let worker = match worker with Ok w -> w | Error _ -> assert false in
      (* Profiler.record "Secp256k1" ; *)
      run worker env version ;
      let _ = Worker.shutdown worker in

      (* Profiler.stop () ; *)
      let () = (() [@profiler.stop]) in

      bench_all (domains * 2))
  in
  bench_all 1
