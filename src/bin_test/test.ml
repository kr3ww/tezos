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

let on_request : type a b. t -> (a, b) Request.t -> unit -> (a, b) result =
 fun _w req ->
  match req with
  | Request.Check_signature (pk, signature, msg) ->
      fun () -> Ok (Signature.check pk signature msg)

let msg_size = 138 + 4

let number = 2000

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
  let old_version w =
    (* Profiler.record_f "check verify single message" @@ fun () -> *)
    (assert (
       Stdlib.List.for_all
         (fun (pk, _sk, msg, signature) ->
           (* Profiler.aggregate_f "verify single message" @@ fun () -> *)
           Signature.check pk signature msg)
         bls_keys_and_signatures)
     [@profiler.aggregate_f
       {verbosity = Notice} (Printf.sprintf "lwt_%s" label)])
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
     [@profiler.aggregate_s
       {verbosity = Notice} (Printf.sprintf "lwt_eio_%s" label)])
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
     [@profiler.aggregate_f
       {verbosity = Notice} (Printf.sprintf "eio_%s" label)])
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

  let on_launch _ _ _ = Lwt.return @@ Ok ()

  let on_close _ = Lwt.return @@ ()

  let on_error _ _ _ _ = Lwt.return @@ Error []

  let on_completion _ _ _ _ = Lwt.return @@ ()

  let on_no_request _ = Lwt.return @@ ()

  let on_request w req () = Lwt.return @@ on_request w req ()
end

let () =
  let () = (() [@profiler.record {verbosity = Notice} "check"]) in
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun switch ->
  let worker =
    Worker.create
      Worker.Queue
      ~domains:1
      ~name:"main_worker"
      ()
      ~sw:switch
      env#domain_mgr
      (module Handlers)
  in
  let worker = match worker with Ok w -> w | Error _ -> assert false in
  Lwt_eio.with_event_loop ~clock:env#clock @@ fun _token ->
  (* Profiler.record "Secp256k1" ; *)
  let version = Sys.argv.(1) in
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
  main env version worker "BLS" Signature.Bls ;
  let () = (() [@profiler.stop]) in
  ()
