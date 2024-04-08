(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 TriliTech <contact@ntrili.tech>                        *)
(*                                                                           *)
(*****************************************************************************)

module type S = sig
  type parameters

  (** [start parameters] starts the events follower. *)
  val start : parameters -> unit tzresult Lwt.t

  (** [shutdown ()] stops the events follower. *)
  val shutdown : unit -> unit Lwt.t

  (** [produce_block  ~force ~timestamp] takes the transactions
    in the tx pool and produces a block from it, returns the number of
    transaction in the block. The block is not produced if the list of
    transactions is empty and [force] is set to [false]. *)
  val produce_block :
    force:bool -> timestamp:Time.Protocol.t -> int tzresult Lwt.t
end

module Make (Blueprint_producer : Blueprint_producer.Client) = struct
  type parameters = Blueprint_producer.t

  module Types = struct
    type nonrec parameters = parameters

    type state = parameters
  end

  module Name = struct
    type t = unit

    let encoding = Data_encoding.unit

    let base =
      ["evm_node"; "dev"; "threshold_encryption"; "block"; "producer"; "worker"]

    let pp _ _ = ()

    let equal () () = true
  end

  module Request = struct
    type ('a, 'b) t =
      | Produce_block : (Time.Protocol.t * bool) -> (int, tztrace) t

    type view = View : _ t -> view

    let view (req : _ t) = View req

    let encoding =
      let open Data_encoding in
      union
        [
          case
            (Tag 0)
            ~title:"Produce_block"
            (obj3
               (req "request" (constant "produce_block"))
               (req "timestamp" Time.Protocol.encoding)
               (req "force" bool))
            (function
              | View (Produce_block (timestamp, force)) ->
                  Some ((), timestamp, force))
            (fun ((), timestamp, force) ->
              View (Produce_block (timestamp, force)));
        ]

    let pp _ppf (View _) = ()
  end

  module Worker = Worker.MakeSingle (Name) (Request) (Types)

  type worker = Worker.infinite Worker.queue Worker.t

  let produce_block ~timestamp ~force bp_client =
    let open Lwt_result_syntax in
    let* blueprint_opt =
      Blueprint_producer.make_blueprint bp_client ~force ~timestamp
    in
    match blueprint_opt with
    | None -> return 0
    | Some
        ( {payload; number = Qty number; timestamp},
          delayed_transactions,
          number_of_transactions ) ->
        let* () =
          Evm_context.apply_blueprint timestamp payload delayed_transactions
        in
        let* () = Blueprints_publisher.publish number payload in
        return number_of_transactions

  module Handlers = struct
    type self = worker

    let on_request :
        type r request_error.
        worker ->
        (r, request_error) Request.t ->
        (r, request_error) result Lwt.t =
     fun w request ->
      let blueprint_producer = Worker.state w in
      match request with
      | Request.Produce_block (timestamp, force) ->
          protect @@ fun () ->
          produce_block ~force ~timestamp blueprint_producer

    type launch_error = error trace

    let on_launch _w () (parameters : Types.parameters) =
      Lwt_result_syntax.return parameters

    let on_error (type a b) _w _st (_r : (a, b) Request.t) (_errs : b) :
        unit tzresult Lwt.t =
      Lwt_result_syntax.return_unit

    let on_completion _ _ _ _ = Lwt.return_unit

    let on_no_request _ = Lwt.return_unit

    let on_close _ = Lwt.return_unit
  end

  let table = Worker.create_table Queue

  let worker_promise, worker_waker = Lwt.task ()

  type error += No_block_producer

  type error += Block_producer_terminated

  let worker =
    lazy
      (match Lwt.state worker_promise with
      | Lwt.Return worker -> Ok worker
      | Lwt.Fail e -> Error (TzTrace.make @@ error_of_exn e)
      | Lwt.Sleep -> Error (TzTrace.make No_block_producer))

  let handle_request_error rq =
    let open Lwt_syntax in
    let* rq in
    match rq with
    | Ok res -> return_ok res
    | Error (Worker.Request_error errs) -> Lwt.return_error errs
    | Error (Closed None) -> Lwt.return_error [Block_producer_terminated]
    | Error (Closed (Some errs)) -> Lwt.return_error errs
    | Error (Any exn) -> Lwt.return_error [Exn exn]

  let start parameters =
    let open Lwt_result_syntax in
    let*! () = Block_producer_events.started () in
    let+ worker = Worker.launch table () parameters (module Handlers) in
    Lwt.wakeup worker_waker worker

  let shutdown () =
    let open Lwt_syntax in
    let w = Lazy.force worker in
    match w with
    | Error _ -> Lwt.return_unit
    | Ok w ->
        let* () = Block_producer_events.shutdown () in
        Worker.shutdown w

  let produce_block ~force ~timestamp =
    let open Lwt_result_syntax in
    let*? worker = Lazy.force worker in
    Worker.Queue.push_request_and_wait
      worker
      (Request.Produce_block (timestamp, force))
    |> handle_request_error
end
