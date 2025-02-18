(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_workers

let two_seconds = Ptime.Span.of_int_s 2

type parameters = {
  relay_endpoint : Uri.t;
  keep_alive : bool;
  tx_per_addr_limit : int64;
}

type callback =
  [`Accepted of Ethereum_types.hash | `Confirmed | `Dropped | `Refused] ->
  unit Lwt.t

type request = {
  payload : Ethereum_types.hex;
  tx_object : Ethereum_types.legacy_transaction_object;
  callback : callback;
}

type pending = {
  tx_object : Ethereum_types.legacy_transaction_object;
  callback : callback;
  since : Ptime.t;
}

module Pending_transactions = struct
  open Ethereum_types
  module S = String.Hashtbl

  type t = pending S.t

  let empty () = S.create 1000

  let add htbl
      (({hash; _} : Ethereum_types.legacy_transaction_object) as tx_object)
      callback =
    let (Hash (Hex hash)) = hash in
    S.add
      htbl
      hash
      ({tx_object; callback; since = Time.System.now ()} : pending)

  let find htbl (Hash (Hex hash)) = S.find htbl hash

  let pop htbl (Hash (Hex hash)) =
    match S.find htbl hash with
    | Some pending ->
        S.remove htbl hash ;
        Some pending
    | None -> None

  let drop htbl =
    let now = Time.System.now () in
    let dropped = ref [] in
    S.filter_map_inplace
      (fun _hash pending ->
        let lifespan = Ptime.diff now pending.since in
        if Ptime.Span.compare lifespan two_seconds > 0 then (
          dropped := pending :: !dropped ;
          None)
        else Some pending)
      htbl ;
    !dropped

  let fold = S.fold
end

module Transactions_per_addr = struct
  module S = String.Hashtbl

  type t = int64 S.t

  let empty () = S.create 1000

  let remove s (Ethereum_types.Address (Hex h)) = S.remove s h

  let find s (Ethereum_types.Address (Hex h)) = S.find s h

  let add s (Ethereum_types.Address (Hex h)) i = S.add s h i

  let pred s address =
    let current = find s address in
    match current with
    | Some i when i <= 0L -> remove s address
    | Some i -> add s address (Int64.pred i)
    | None -> ()
end

type state = {
  relay_endpoint : Uri.t;
  mutable queue : request Queue.t;
  pending : Pending_transactions.t;
  keep_alive : bool;
  tx_per_addr_limit : int64;
  tx_per_address : Transactions_per_addr.t;
}

module Types = struct
  type nonrec state = state

  type nonrec parameters = parameters
end

module Name = struct
  type t = unit

  let encoding = Data_encoding.unit

  let base = ["evm_node_worker"; "tx_queue"]

  let pp _fmt () = ()

  let equal () () = true
end

module Request = struct
  type ('a, 'b) t =
    | Inject : {
        payload : Ethereum_types.hex;
        tx_object : Ethereum_types.legacy_transaction_object;
        callback : callback;
      }
        -> (unit, tztrace) t
    | Confirm : {txn_hash : Ethereum_types.hash} -> (unit, tztrace) t
    | Find : {
        txn_hash : Ethereum_types.hash;
      }
        -> (Ethereum_types.legacy_transaction_object option, tztrace) t
    | Nonce : {
        current_nonce : Ethereum_types.quantity;
        address : Ethereum_types.address;
      }
        -> (Ethereum_types.quantity, tztrace) t
    | Tick : (unit, tztrace) t

  type view = View : _ t -> view

  let view req = View req

  let encoding =
    let open Data_encoding in
    (* This encoding is used to encode only *)
    union
      [
        case
          Json_only
          ~title:"Inject"
          (obj2
             (req "request" (constant "inject"))
             (req "payload" Ethereum_types.hex_encoding))
          (function
            | View (Inject {payload; _}) -> Some ((), payload) | _ -> None)
          (fun _ -> assert false);
        case
          Json_only
          ~title:"Confirm"
          (obj2
             (req "request" (constant "confirm"))
             (req "transaction_hash" Ethereum_types.hash_encoding))
          (function
            | View (Confirm {txn_hash}) -> Some ((), txn_hash) | _ -> None)
          (fun _ -> assert false);
        case
          Json_only
          ~title:"Tick"
          (obj1 (req "request" (constant "flush")))
          (function View Tick -> Some () | _ -> None)
          (fun _ -> assert false);
        case
          Json_only
          ~title:"Find"
          (obj2
             (req "request" (constant "find"))
             (req "transaction_hash" Ethereum_types.hash_encoding))
          (function View (Find {txn_hash}) -> Some ((), txn_hash) | _ -> None)
          (fun _ -> assert false);
      ]

  let pp fmt (View r) =
    let open Format in
    match r with
    | Inject {payload = Hex txn; _} -> fprintf fmt "Inject %s" txn
    | Confirm {txn_hash = Hash (Hex txn_hash)} ->
        fprintf fmt "Confirm %s" txn_hash
    | Find {txn_hash = Hash (Hex txn_hash)} -> fprintf fmt "Find %s" txn_hash
    | Tick -> fprintf fmt "Tick"
    | Nonce {current_nonce = _; address = Address (Hex address)} ->
        fprintf fmt "Nonce %s" address
end

module Worker = Worker.MakeSingle (Name) (Request) (Types)

type worker = Worker.infinite Worker.queue Worker.t

let uuid_seed = Random.get_state ()

let send_transactions_batch ~relay_endpoint ~keep_alive transactions =
  let open Lwt_result_syntax in
  let module M = Map.Make (String) in
  let module Srt = Rpc_encodings.Send_raw_transaction in
  if Seq.is_empty transactions then return_unit
  else
    let rev_batch, callbacks =
      Seq.fold_left
        (fun (rev_batch, callbacks) {payload; tx_object = _; callback} ->
          let req_id = Uuidm.(v4_gen uuid_seed () |> to_string ~upper:false) in
          let txn =
            Rpc_encodings.JSONRPC.
              {
                method_ = Srt.method_;
                parameters =
                  Some (Data_encoding.Json.construct Srt.input_encoding payload);
                id = Some (Id_string req_id);
              }
          in

          (txn :: rev_batch, M.add req_id callback callbacks))
        ([], M.empty)
        transactions
    in
    let batch = List.rev rev_batch in

    let*! () = Tx_queue_events.injecting_transactions (List.length batch) in

    let* responses =
      Rollup_services.call_service
        ~keep_alive
        ~base:relay_endpoint
        (Batch.dispatch_batch_service ~path:Resto.Path.root)
        ()
        ()
        (Batch batch)
    in

    let responses =
      match responses with Singleton r -> [r] | Batch rs -> rs
    in

    let* missed_callbacks =
      List.fold_left_es
        (fun callbacks (response : Rpc_encodings.JSONRPC.response) ->
          match response with
          | {id = Some (Id_string req); value} -> (
              match (value, M.find_opt req callbacks) with
              | value, Some callback ->
                  let* () =
                    match value with
                    | Ok res ->
                        let hash =
                          Data_encoding.Json.destruct Srt.output_encoding res
                        in
                        Lwt_result.ok (callback (`Accepted hash))
                    | Error error ->
                        let*! () = Tx_queue_events.rpc_error error in
                        Lwt_result.ok (callback `Refused)
                  in
                  return (M.remove req callbacks)
              | _ -> return callbacks)
          | _ -> failwith "Inconsistent response from the server")
        callbacks
        responses
    in

    assert (M.is_empty missed_callbacks) ;
    return_unit

module Handlers = struct
  open Request

  type self = worker

  let on_request :
      type r request_error.
      worker -> (r, request_error) Request.t -> (r, request_error) result Lwt.t
      =
   fun self request ->
    let open Lwt_result_syntax in
    let state = Worker.state self in
    match request with
    | Inject {payload; tx_object; callback} ->
        let instrumented_callback reason =
          (match reason with
          | `Accepted _hash ->
              Pending_transactions.add state.pending tx_object callback
          | _ -> ()) ;
          Transactions_per_addr.pred state.tx_per_address tx_object.from ;
          callback reason
        in
        let nb_address_txs_in_queue =
          Transactions_per_addr.find state.tx_per_address tx_object.from
        in
        let request = {payload; tx_object; callback = instrumented_callback} in
        let* () =
          match nb_address_txs_in_queue with
          | Some i when i >= state.tx_per_addr_limit ->
              let*! () =
                Tx_pool_events.txs_per_user_threshold_reached
                  ~address:(Ethereum_types.Address.to_string tx_object.from)
              in
              failwith ""
          | Some i ->
              Transactions_per_addr.add
                state.tx_per_address
                tx_object.from
                (Int64.succ i) ;
              Queue.add request state.queue ;
              return_unit
          | None ->
              Queue.add request state.queue ;
              return_unit
        in
        return_unit
    | Confirm {txn_hash} -> (
        match Pending_transactions.pop state.pending txn_hash with
        | Some {callback; _} ->
            Lwt.async (fun () -> callback `Confirmed) ;
            return_unit
        | None -> return_unit)
    | Find {txn_hash} -> (
        match Pending_transactions.find state.pending txn_hash with
        | Some {tx_object; _} -> return_some tx_object
        | None -> return_none)
    | Tick ->
        let previous_queue = state.queue in
        state.queue <- Queue.create () ;

        let+ () =
          send_transactions_batch
            ~keep_alive:state.keep_alive
            ~relay_endpoint:state.relay_endpoint
            (Queue.to_seq previous_queue)
        in

        let txns = Pending_transactions.drop state.pending in
        List.iter
          (fun {callback; _} -> Lwt.async (fun () -> callback `Dropped))
          txns
    | Nonce {current_nonce = Qty nonce; address} ->
        let known_nonces =
          Queue.fold
            (fun nonces ({tx_object; _} : request) ->
              if tx_object.from = address then
                let (Qty nonce) = tx_object.nonce in
                nonce :: nonces
              else nonces)
            []
            state.queue
        in
        let known_nonces =
          Pending_transactions.fold
            (fun _hash ({tx_object; _} : pending) nonces ->
              if tx_object.from = address then
                let (Qty nonce) = tx_object.nonce in
                nonce :: nonces
              else nonces)
            state.pending
            known_nonces
        in
        let next_gap_nonce =
          let rec aux next_nonce = function
            | [] -> next_nonce
            | nonce :: tl when nonce = next_nonce -> aux nonce tl
            | _ -> next_nonce
          in
          aux (Z.succ nonce) @@ List.sort_uniq Z.compare known_nonces
        in
        return @@ Ethereum_types.Qty next_gap_nonce

  type launch_error = tztrace

  let on_launch _self ()
      ({relay_endpoint; keep_alive; tx_per_addr_limit} : parameters) =
    let open Lwt_result_syntax in
    return
      {
        relay_endpoint;
        queue = Queue.create ();
        pending = Pending_transactions.empty ();
        keep_alive;
        tx_per_addr_limit;
        tx_per_address = Transactions_per_addr.empty ();
      }

  let on_error (type a b) _self _status_request (_r : (a, b) Request.t)
      (_errs : b) : [`Continue | `Shutdown] tzresult Lwt.t =
    Lwt_result_syntax.return `Continue

  let on_completion _ _ _ _ = Lwt.return_unit

  let on_no_request _ = Lwt.return_unit

  let on_close _ = Lwt.return_unit
end

let table = Worker.create_table Queue

let worker_promise, worker_waker = Lwt.task ()

type error += No_worker

type error += Tx_queue_is_closed

type error += Tx_queue_terminated

let () =
  register_error_kind
    `Permanent
    ~id:"tx_queue_is_closed"
    ~title:"Tx_queue_is_closed"
    ~description:"Failed to add a request to the Tx queue, it's closed."
    Data_encoding.unit
    (function Tx_queue_is_closed -> Some () | _ -> None)
    (fun () -> Tx_queue_is_closed)

let worker =
  lazy
    (match Lwt.state worker_promise with
    | Lwt.Return worker -> Ok worker
    | Lwt.Fail e -> Result_syntax.tzfail (error_of_exn e)
    | Lwt.Sleep -> Result_syntax.tzfail No_worker)

let handle_request_error rq =
  let open Lwt_syntax in
  let* rq in
  match rq with
  | Ok res -> return_ok res
  | Error (Worker.Request_error errs) -> Lwt.return_error errs
  | Error (Closed None) -> Lwt.return_error [Tx_queue_terminated]
  | Error (Closed (Some errs)) -> Lwt.return_error errs
  | Error (Any exn) -> Lwt.return_error [Exn exn]

let bind_worker f =
  let open Lwt_result_syntax in
  let res = Lazy.force worker in
  match res with
  | Error [No_worker] ->
      (* There is no worker, nothing to do *)
      return_unit
  | Error errs -> fail errs
  | Ok w -> f w

let push_request worker request =
  let open Lwt_result_syntax in
  let*! (pushed : bool) = Worker.Queue.push_request worker request in
  if not pushed then tzfail Tx_queue_is_closed else return_unit

let tick () = bind_worker @@ fun w -> push_request w Tick

let rec beacon ~tick_interval =
  let open Lwt_result_syntax in
  let* () = tick () in
  let*! () = Lwt_unix.sleep tick_interval in
  beacon ~tick_interval

let inject ?(callback = fun _ -> Lwt_syntax.return_unit) tx_object txn =
  let open Lwt_syntax in
  let* worker = worker_promise in
  push_request worker (Inject {payload = txn; tx_object; callback})

let confirm txn_hash =
  bind_worker @@ fun w -> push_request w (Confirm {txn_hash})

let find txn_hash =
  let open Lwt_result_syntax in
  let*? w = Lazy.force worker in
  Worker.Queue.push_request_and_wait w (Find {txn_hash}) |> handle_request_error

let nonce ~current_nonce address =
  let open Lwt_result_syntax in
  let*? w = Lazy.force worker in
  Worker.Queue.push_request_and_wait w (Nonce {current_nonce; address})
  |> handle_request_error

let start ~relay_endpoint ~keep_alive ~tx_per_addr_limit () =
  let open Lwt_result_syntax in
  let* worker =
    Worker.launch
      table
      ()
      {relay_endpoint; keep_alive; tx_per_addr_limit}
      (module Handlers)
  in
  Lwt.wakeup worker_waker worker ;
  let*! () = Tx_queue_events.is_ready () in
  return_unit

let shutdown () =
  let open Lwt_result_syntax in
  bind_worker @@ fun w ->
  let*! () = Tx_queue_events.shutdown () in
  let*! () = Worker.shutdown w in
  return_unit
