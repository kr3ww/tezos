(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type parameters = {config : Configuration.tx_queue; keep_alive : bool}

type queue_variant = [`Accepted | `Refused]

type pending_variant = [`Confirmed | `Dropped]

type all_variant = [queue_variant | pending_variant]

type 'a variant_callback = 'a -> unit Lwt.t

type callback = all_variant variant_callback

(** Inject transactions with either RPCs or on a websocket connection. *)
type endpoint = Services_backend_sig.endpoint =
  | Rpc of Uri.t
  | Websocket of Websocket_client.t

module Address_nonce = struct
  module S = String.Hashtbl

  (** [t] contains the nonces of transactions from the tx_queue. If an
      address has no transactions in the tx_queue, it will have no
      value here. In other words, the bitset for that address is
      removed when the last transaction from an address is either
      confirmed or dropped. *)
  type t = Nonce_bitset.t S.t

  let empty ~start_size = S.create start_size

  let find nonces ~addr = S.find nonces addr

  let update nonces addr nonce_bitset =
    if Nonce_bitset.is_empty nonce_bitset then S.remove nonces addr
    else S.replace nonces addr nonce_bitset

  let add nonces ~addr ~next_nonce ~nonce ~add =
    let open Result_syntax in
    let nonce_bitset = S.find nonces addr in
    let* nonce_bitset =
      match nonce_bitset with
      | Some nonce_bitset ->
          (* Only shifts if the next_nonce we want to confirm is
             superior of equal to current next nonce.

             Checking here prevents a possible race condition where a
             transaction is submitted a second time and the
             confirmation of the first try is received while the
             validation of that transaction is processed. In that case
             we could add a transaction in the tx_queue that is
             already confirmed. In such rare case the [bitset_nonce]
             would have a [next_nonce] already superior to the given
             one.

             If [nonce_bitset.next_nonce > next_nonce] then there is no
             need to shift because [next_nonce] is already in the past. *)
          if Z.gt nonce_bitset.Nonce_bitset.next_nonce next_nonce then
            return nonce_bitset
          else Nonce_bitset.shift nonce_bitset ~nonce:next_nonce
      | None -> return @@ Nonce_bitset.create ~next_nonce
    in
    let* nonce_bitset =
      (* [add] should take care of only adding [nonce] if
         [bitset_nonce.next_nonce] is inferior or equal. If
         [nonce_bitset.next_nonce > nonce] then there is no need to
         add because [nonce] is already in the past.

         This is follow-up to the previous comment where we are in a
         rare ce condition of the transaction is being validated while
         a transaction with a superior nonce is being confirmed. In
         such case we simply don't register the nonce, and the
         transaction will be dropped by the upstream node when
         receiving it. *)
      add nonce_bitset nonce
    in
    let () = S.replace nonces addr nonce_bitset in
    return_unit

  let confirm_nonce nonces ~addr ~nonce ~next =
    let open Result_syntax in
    let nonce_bitset = S.find nonces addr in
    match nonce_bitset with
    | Some nonce_bitset ->
        let next_nonce = next nonce in
        if Z.gt nonce_bitset.Nonce_bitset.next_nonce next_nonce then
          (* A tx with a superior nonce was already confirmed, nothing
             to confirm.

             This a an unexpected case but if it occurs it's not a
             problem and the tx_queue is not corrupted. *)
          return_unit
        else
          let* nonce_bitset =
            Nonce_bitset.shift nonce_bitset ~nonce:next_nonce
          in
          update nonces addr nonce_bitset ;
          return_unit
    | None -> return_unit

  let remove nonces ~addr ~nonce ~rm =
    let open Result_syntax in
    let nonce_bitset = S.find nonces addr in
    match nonce_bitset with
    | Some nonce_bitset ->
        let* nonce_bitset = rm nonce_bitset nonce in
        update nonces addr nonce_bitset ;
        return_unit
    | None -> return_unit

  let next_gap nonces ~addr ~next_nonce =
    let open Result_syntax in
    let nonce_bitset = S.find nonces addr in
    match nonce_bitset with
    | Some nonce_bitset ->
        Nonce_bitset.shift_then_next_gap nonce_bitset ~shift_nonce:next_nonce
    | None -> return next_nonce
end

module Tx_container
    (Tx : Tx_queue_types.L2_transaction)
    (ChainName : sig
      val chain_name : string
    end) =
struct
  module Transaction_objects = struct
    open Ethereum_types
    module S = String.Hashtbl

    type t = Tx.legacy S.t

    let empty ~start_size = S.create start_size

    let add htbl tx_object =
      let (Hash (Hex hash)) = Tx.hash_of_tx_object tx_object in
      (* Here we uses `add` and not `replace`. If a transaction is
         submitted multiple times then we register it each time in the
         hashtable. Meaning that for `find` to returns None, we must
         call `remove` as many times as the transaction was added. *)
      S.add htbl hash tx_object

    let find htbl (Hash (Hex hash)) = S.find htbl hash

    let remove htbl (Hash (Hex hash)) = S.remove htbl hash

    let length s = S.length s
  end

  module Transactions_per_addr = struct
    module S = String.Hashtbl

    type t = int64 S.t

    let empty ~start_size = S.create start_size

    let remove s a = S.remove s (Tx.address_to_string a)

    let find s a = S.find s (Tx.address_to_string a)

    let add s a i = S.replace s (Tx.address_to_string a) i

    let decrement s address =
      let current = find s address in
      match current with
      | Some i when i <= 1L -> remove s address
      | Some i -> add s address (Int64.pred i)
      | None -> ()

    let increment s address =
      let current = find s address in
      match current with
      | Some i -> add s address (Int64.succ i)
      | None -> add s address 1L

    let length s = S.length s
  end

  type shared_info = {
    tx_object : Transaction_objects.t;
    tx_per_address : Transactions_per_addr.t;
    address_nonce : Address_nonce.t;
  }

  let shared_info, shared_info_waker = Lwt.task ()

  let mutex = Lwt_mutex.create ()

  let with_shared_info f =
    Lwt_mutex.with_lock mutex (fun () ->
        let open Lwt_syntax in
        let* shared_info = shared_info in
        f shared_info)

  (** tx is in the queue and wait to be injected into the upstream
    node. *)
  type queue_request = {
    hash : Ethereum_types.hash;
    payload : Ethereum_types.hex;  (** payload of the transaction *)
    queue_callback : shared_info -> queue_variant variant_callback;
        (** callback to call with the response given by the upstream
          node. *)
    pending_callback : shared_info -> pending_variant variant_callback;
        (** callback to call when the pending transaction have been confirmed or is dropped. *)
  }

  (** tx have been forwarded to the upstream node, now it's pending until confirmed. *)
  type pending_request = {
    since : Time.System.t;
        (** time when the transaction was injected into the upstream node. *)
    pending_callback : shared_info -> pending_variant variant_callback;
        (** callback to call when the pending transaction have been confirmed or is dropped. *)
  }

  module Pending_transactions = struct
    open Ethereum_types
    module S = String.Hashtbl

    type t = pending_request S.t

    let empty ~start_size = S.create start_size

    let add htbl (Hash (Hex hash)) pending_callback =
      S.replace
        htbl
        hash
        ({pending_callback; since = Time.System.now ()} : pending_request)

    let pop htbl (Hash (Hex hash)) =
      match S.find htbl hash with
      | Some pending ->
          S.remove htbl hash ;
          Some pending
      | None -> None

    let drop ~max_lifespan htbl =
      let now = Time.System.now () in
      let dropped = ref [] in
      S.filter_map_inplace
        (fun _hash pending ->
          let lifespan = Ptime.diff now pending.since in
          if Ptime.Span.compare lifespan max_lifespan > 0 then (
            dropped := pending :: !dropped ;
            None)
          else Some pending)
        htbl ;
      !dropped

    let to_seq = S.to_seq_values

    let clear = S.clear
  end

  let process_transactions tx_map lookup_fn acc =
    String.Hashtbl.fold
      (fun hash value acc ->
        match lookup_fn hash value with
        | Some (obj : Tx.legacy) ->
            let existing_nonce_map =
              Tx.AddressMap.find_opt (Tx.from_address_of_tx_object obj) acc
              |> Option.value ~default:Ethereum_types.NonceMap.empty
            in
            let tx_nonce_opt = Tx.nonce_of_tx_object obj |> Tx.nonce_to_z_opt in
            let updated_nonce_map =
              match tx_nonce_opt with
              | Some tx_nonce ->
                  Ethereum_types.NonceMap.add tx_nonce obj existing_nonce_map
              | None -> existing_nonce_map
            in
            Tx.AddressMap.add
              (Tx.from_address_of_tx_object obj)
              updated_nonce_map
              acc
        | None -> acc)
      tx_map
      acc

  type injector_state = {
    pending : Pending_transactions.t;
    keep_alive : bool;
    max_lifespan_s : int;
  }

  module Injector_types = struct
    type nonrec state = injector_state

    type nonrec parameters = parameters
  end

  module Injector_name = struct
    type t = unit

    let encoding = Data_encoding.unit

    let base = ["evm_node_worker"; "tx_queue"; "injector"; ChainName.chain_name]

    let pp _fmt () = ()

    let equal () () = true
  end

  module Injector_request = struct
    type ('a, 'b) t =
      | Inject : {
          evm_node_endpoint : endpoint;
          transactions : queue_request Seq.t;
        }
          -> (unit, tztrace) t
      | Pending : {transactions : queue_request list} -> (unit, tztrace) t
      (* This request is only for the sequencer to have a notion of
         pending txs. *)
      | Drop : (unit, tztrace) t
      | Confirm_transactions : {
          confirmed_txs : Ethereum_types.hash Seq.t;
          clear_pending_queue_after : bool;
        }
          -> (unit, tztrace) t
      | Clear : (unit, tztrace) t
      | Content : (Ethereum_types.txpool, tztrace) t

    let name (type a b) (t : (a, b) t) =
      match t with
      | Inject _ -> "Inject"
      | Pending _ -> "Pending"
      | Drop -> "Drop"
      | Confirm_transactions _ -> "Confirm_transactions"
      | Content -> "Content"
      | Clear -> "Clear"

    type view = View : _ t -> view

    let view req = View req

    let endpoint_encoding =
      let open Data_encoding in
      conv
        (function Rpc uri -> Uri.to_string uri | Websocket _ -> "[websocket]")
        (fun _ -> assert false)
        string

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
               (req "evm_node_endpoint" endpoint_encoding))
            (function
              | View (Inject {evm_node_endpoint; transactions = _}) ->
                  Some ((), evm_node_endpoint)
              | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Pending"
            (obj1 (req "request" (constant "pending")))
            (function View (Pending _) -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Drop"
            (obj1 (req "request" (constant "drop")))
            (function View Drop -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Clear"
            (obj1 (req "request" (constant "clear")))
            (function View Clear -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Content"
            (obj1 (req "request" (constant "content")))
            (function View Content -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Confirm_transactions"
            (obj3
               (req "request" (constant "confirm_transactions"))
               (req "confirmed_txs" (list Ethereum_types.hash_encoding))
               (req "clear_pending_queue_after" bool))
            (function
              | View
                  (Confirm_transactions
                     {confirmed_txs; clear_pending_queue_after}) ->
                  Some ((), List.of_seq confirmed_txs, clear_pending_queue_after)
              | _ -> None)
            (fun _ -> assert false);
        ]

    let pp fmt (View r) =
      let open Format in
      match r with
      | Inject _ -> fprintf fmt "Inject"
      | Pending _ -> fprintf fmt "Pending"
      | Drop -> fprintf fmt "Drop"
      | Clear -> fprintf fmt "Clear"
      | Content -> fprintf fmt "Content"
      | Confirm_transactions _ -> fprintf fmt "Confirming transactions"
  end

  module Injector_worker =
    Octez_telemetry.Worker.MakeSingle (Injector_name) (Injector_request)
      (Injector_types)

  type injector_worker =
    Injector_worker.infinite Injector_worker.queue Injector_worker.t

  let injector_tx_queue_event ?attrs name =
    Opentelemetry_lwt.Event.make
      ?attrs
      Format.(sprintf "%s/%s" (String.concat "." Injector_name.base) name)

  module Injector_handlers = struct
    open Injector_request

    type self = injector_worker

    let uuid_seed = Random.get_state ()

    let send_transactions_batch state ~evm_node_endpoint transactions =
      let open Lwt_result_syntax in
      let module M = Map.Make (String) in
      let module Srt = Rpc_encodings.Send_raw_transaction in
      if Seq.is_empty transactions then return_unit
      else
        let rev_batch, callbacks =
          Seq.fold_left
            (fun (rev_batch, callbacks)
                 {hash; payload; queue_callback; pending_callback}
               ->
              Octez_telemetry.Trace.add_event (fun () ->
                  injector_tx_queue_event
                    ~attrs:Telemetry.Attributes.[Transaction.hash hash]
                    "selected_transaction") ;
              let req_id =
                Uuidm.(v4_gen uuid_seed () |> to_string ~upper:false)
              in
              let txn =
                Rpc_encodings.JSONRPC.
                  {
                    method_ = Srt.method_;
                    parameters =
                      Some
                        (Data_encoding.Json.construct
                           Srt.input_encoding
                           payload);
                    id = Some (Id_string req_id);
                  }
              in
              ( txn :: rev_batch,
                M.add req_id (hash, queue_callback, pending_callback) callbacks
              ))
            ([], M.empty)
            transactions
        in
        let batch = List.rev rev_batch in

        let*! () = Tx_queue_events.injecting_transactions (List.length batch) in

        let* responses =
          match evm_node_endpoint with
          | Rpc base ->
              let* batch_response =
                Rollup_services.call_service
                  ~keep_alive:state.keep_alive
                  ~base
                  (Batch.dispatch_batch_service ~path:Resto.Path.root)
                  ()
                  ()
                  (Batch batch)
              in
              return
                (match batch_response with
                | Singleton r -> [r]
                | Batch rs -> rs)
          | Websocket ws_client ->
              List.map_ep
                (fun req ->
                  let*! response =
                    Websocket_client.send_jsonrpc_request ws_client req
                  in
                  return Rpc_encodings.JSONRPC.{value = response; id = req.id})
                batch
        in

        let* missed_callbacks =
          with_shared_info @@ fun shared_info ->
          List.fold_left_es
            (fun callbacks (response : Rpc_encodings.JSONRPC.response) ->
              match response with
              | {id = Some (Id_string req); value} -> (
                  match (value, M.find_opt req callbacks) with
                  | value, Some (hash, queue_callback, pending_callback) ->
                      let* () =
                        match value with
                        | Ok _hash_encoded ->
                            Pending_transactions.add
                              state.pending
                              hash
                              pending_callback ;
                            Lwt_result.ok (queue_callback shared_info `Accepted)
                        | Error error ->
                            let*! () = Tx_queue_events.rpc_error error in
                            Lwt_result.ok (queue_callback shared_info `Refused)
                      in
                      return (M.remove req callbacks)
                  | _ -> return callbacks)
              | _ -> failwith "Inconsistent response from the server")
            callbacks
            responses
        in

        assert (M.is_empty missed_callbacks) ;
        return_unit

    let on_request : type r request_error.
        injector_worker ->
        (r, request_error) Injector_request.t ->
        (r, request_error) result Lwt.t =
     fun self request ->
      let open Lwt_result_syntax in
      let state = Injector_worker.state self in
      match request with
      | Inject {evm_node_endpoint; transactions} ->
          protect @@ fun () ->
          send_transactions_batch state ~evm_node_endpoint transactions
      | Pending {transactions} ->
          protect @@ fun () ->
          List.iter
            (fun {hash; pending_callback; payload = _; queue_callback = _} ->
              Pending_transactions.add state.pending hash pending_callback)
            transactions ;
          return_unit
      | Drop ->
          protect @@ fun () ->
          let txns =
            Pending_transactions.drop
              ~max_lifespan:(Ptime.Span.of_int_s state.max_lifespan_s)
              state.pending
          in
          let*! () =
            with_shared_info @@ fun shared_info ->
            List.iter_s
              (fun {pending_callback; _} ->
                pending_callback shared_info `Dropped)
              txns
          in
          return_unit
      | Clear ->
          protect @@ fun () ->
          String.Hashtbl.clear state.pending ;
          return_unit
      | Content ->
          protect @@ fun () ->
          (* Process pending and collect found transactions *)
          with_shared_info @@ fun shared_info ->
          let pending =
            process_transactions
              state.pending
              (fun hash _v ->
                String.Hashtbl.find_opt shared_info.tx_object hash)
              Tx.AddressMap.empty
          in
          (* Process tx_object separately to collect the queued (unmatched) transactions *)
          let queued =
            process_transactions
              shared_info.tx_object
              (fun hash obj ->
                if String.Hashtbl.mem state.pending hash then None else Some obj)
              Tx.AddressMap.empty
          in
          return (Tx.make_txpool ~pending ~queued)
      | Confirm_transactions {confirmed_txs; clear_pending_queue_after} ->
          protect @@ fun () ->
          let*! () =
            with_shared_info @@ fun shared_info ->
            Seq.S.iter
              (fun hash ->
                let callback = Pending_transactions.pop state.pending hash in
                match callback with
                | Some {pending_callback; _} ->
                    pending_callback shared_info `Confirmed
                | None ->
                    (* delayed transactions hashes are part of confirmed
                       txs *)
                    Lwt.return_unit)
              confirmed_txs
          in
          if clear_pending_queue_after then (
            let dropped = Pending_transactions.to_seq state.pending in
            let*! () =
              with_shared_info @@ fun shared_info ->
              Seq.S.iter
                (fun {pending_callback; _} ->
                  pending_callback shared_info `Dropped)
                dropped
            in
            (* Emptying the pending the dropped transactions *)
            Pending_transactions.clear state.pending ;
            return_unit)
          else return_unit

    type launch_error = tztrace

    let on_launch _self () ({config; keep_alive} : parameters) =
      let open Lwt_result_syntax in
      return
        {
          pending = Pending_transactions.empty ~start_size:(config.max_size / 4);
          (* start with /4 and let it grow if necessary to not allocate
             too much at start. *)
          keep_alive;
          max_lifespan_s = config.max_lifespan_s;
        }

    let on_error (type a b) _self _status_request
        (_r : (a, b) Injector_request.t) (_errs : b) :
        [`Continue | `Shutdown] tzresult Lwt.t =
      Lwt_result_syntax.return `Continue

    let on_completion _ _ _ _ = Lwt.return_unit

    let on_no_request _ = Lwt.return_unit

    let on_close _ = Lwt.return_unit
  end

  type error += No_worker

  type error += Tx_queue_is_closed

  let () =
    register_error_kind
      `Permanent
      ~id:(Format.sprintf "tx_queue_%s_is_closed" ChainName.chain_name)
      ~title:"Tx_queue_is_closed"
      ~description:"Failed to add a request to the Tx queue, it's closed."
      Data_encoding.unit
      (function Tx_queue_is_closed -> Some () | _ -> None)
      (fun () -> Tx_queue_is_closed)

  let injector_table = Injector_worker.create_table Queue

  let injector_worker_promise, injector_worker_waker = Lwt.task ()

  let injector_worker =
    lazy
      (match Lwt.state injector_worker_promise with
      | Lwt.Return worker -> Ok worker
      | Lwt.Fail e -> Result_syntax.tzfail (error_of_exn e)
      | Lwt.Sleep -> Result_syntax.tzfail No_worker)

  let bind_injector_worker f =
    let open Lwt_result_syntax in
    let res = Lazy.force injector_worker in
    match res with
    | Error [No_worker] ->
        (* There is no worker, nothing to do *)
        return_unit
    | Error errs -> fail errs
    | Ok w -> f w

  let injector_push_request worker request =
    let open Lwt_result_syntax in
    let*! (pushed : bool) = Injector_worker.Queue.push_request worker request in
    if not pushed then tzfail Tx_queue_is_closed else return_unit

  let handle_injector_request_error rq =
    let open Lwt_syntax in
    let* rq in
    match rq with
    | Ok res -> return_ok res
    | Error (Injector_worker.Request_error errs) -> Lwt.return_error errs
    | Error (Closed None) -> Lwt.return_error [Tx_queue_is_closed]
    | Error (Closed (Some errs)) -> Lwt.return_error errs
    | Error (Any exn) -> Lwt.return_error [Exn exn]

  let inject ~evm_node_endpoint ~transactions =
    bind_injector_worker @@ fun w ->
    injector_push_request w (Inject {evm_node_endpoint; transactions})

  let pending ~transactions =
    bind_injector_worker @@ fun w ->
    injector_push_request w (Pending {transactions})

  let injector_drop () =
    bind_injector_worker @@ fun w -> injector_push_request w Drop

  let confirm_transactions ~clear_pending_queue_after ~confirmed_txs =
    bind_injector_worker @@ fun w ->
    Injector_worker.Queue.push_request_and_wait
      w
      (Confirm_transactions {confirmed_txs; clear_pending_queue_after})
    |> handle_injector_request_error

  let content () =
    let open Lwt_result_syntax in
    let*? w = Lazy.force injector_worker in
    Injector_worker.Queue.push_request_and_wait w Injector_request.Content
    |> handle_injector_request_error

  let injector_clear () =
    let open Lwt_result_syntax in
    let*? w = Lazy.force injector_worker in
    Injector_worker.Queue.push_request_and_wait w Clear
    |> handle_injector_request_error

  type queue_state = {
    mutable queue : queue_request Queue.t;
    config : Configuration.tx_queue;
    mutable locked : bool;
  }

  module Queue_types = struct
    type nonrec state = queue_state

    type nonrec parameters = Configuration.tx_queue
  end

  module Queue_name = struct
    type t = unit

    let encoding = Data_encoding.unit

    let base = ["evm_node_worker"; "tx_queue"; "queue"; ChainName.chain_name]

    let pp _fmt () = ()

    let equal () () = true
  end

  module Queue_request = struct
    type request = {
      next_nonce : Ethereum_types.quantity;
      payload : Ethereum_types.hex;
      tx_object : Tx.legacy;
      callback : callback;
    }

    type ('a, 'b) t =
      | Add : request -> ((unit, string) result, tztrace) t
      | Tick : {evm_node_endpoint : endpoint} -> (unit, tztrace) t
      | Clear : (unit, tztrace) t
      | Lock_transactions : (unit, tztrace) t
      | Unlock_transactions : (unit, tztrace) t
      | Is_locked : (bool, tztrace) t
      | Pop_transactions : {
          validation_state : 'a;
          validate_tx :
            'a ->
            string ->
            Tx.legacy ->
            [`Keep of 'a | `Drop | `Stop] tzresult Lwt.t;
        }
          -> ((string * Tx.legacy) list, tztrace) t

    let name (type a b) (t : (a, b) t) =
      match t with
      | Add _ -> "Add"
      | Tick _ -> "Tick"
      | Clear -> "Clear"
      | Lock_transactions -> "Lock_transactions"
      | Unlock_transactions -> "Unlock_transactions"
      | Is_locked -> "Is_locked"
      | Pop_transactions _ -> "Pop_transactions"

    type view = View : _ t -> view

    let view req = View req

    let endpoint_encoding =
      let open Data_encoding in
      conv
        (function Rpc uri -> Uri.to_string uri | Websocket _ -> "[websocket]")
        (fun _ -> assert false)
        string

    let encoding =
      let open Data_encoding in
      (* This encoding is used to encode only *)
      union
        [
          case
            Json_only
            ~title:"Add"
            (obj2
               (req "request" (constant "add"))
               (req "payload" Ethereum_types.hex_encoding))
            (function
              | View (Add {payload; _}) -> Some ((), payload) | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Tick"
            (obj2
               (req "request" (constant "tick"))
               (req "evm_node_endpoint" endpoint_encoding))
            (function
              | View (Tick {evm_node_endpoint}) -> Some ((), evm_node_endpoint)
              | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Clear"
            (obj1 (req "request" (constant "clear")))
            (function View Clear -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Lock_transactions"
            (obj1 (req "request" (constant "lock_transactions")))
            (function View Lock_transactions -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Unlock_transactions"
            (obj1 (req "request" (constant "unlock_transactions")))
            (function View Unlock_transactions -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Is_locked"
            (obj1 (req "request" (constant "is_locked")))
            (function View Is_locked -> Some () | _ -> None)
            (fun _ -> assert false);
          case
            Json_only
            ~title:"Pop_transactions"
            (obj1 (req "request" (constant "pop_transactions")))
            (function
              | View (Pop_transactions {validation_state = _; validate_tx = _})
                ->
                  Some ()
              | _ -> None)
            (fun _ -> assert false);
        ]

    let pp fmt (View r) =
      let open Format in
      match r with
      | Add _ -> fprintf fmt "Add"
      | Tick _ -> fprintf fmt "Tick"
      | Clear -> fprintf fmt "Clear"
      | Lock_transactions -> Format.fprintf fmt "Locking the transactions"
      | Unlock_transactions -> Format.fprintf fmt "Unlocking the transactions"
      | Is_locked -> Format.fprintf fmt "Checking if the tx queue is locked"
      | Pop_transactions {validation_state = _; validate_tx = _} ->
          fprintf fmt "Popping transactions with validation function"
  end

  module Queue_worker =
    Octez_telemetry.Worker.MakeSingle (Queue_name) (Queue_request) (Queue_types)

  type queue_worker = Queue_worker.infinite Queue_worker.queue Queue_worker.t

  module Queue_handlers = struct
    open Queue_request

    type self = queue_worker

    let lock_transactions state = state.locked <- true

    let unlock_transactions state = state.locked <- false

    let is_locked state = state.locked

    let pop_queue_until state ~validation_state ~validate_tx =
      let open Lwt_result_syntax in
      with_shared_info @@ fun shared_info ->
      let rec aux validation_state (pending_txs, rev_selected) =
        match Queue.peek_opt state.queue with
        | None -> return (pending_txs, rev_selected)
        | Some
            ({hash; payload; queue_callback; pending_callback = _} as
             full_tx_info) -> (
            (* caller_callback is already part of queue_callback, no
               necessary to recall it *)
            let raw_tx = Ethereum_types.hex_to_bytes payload in
            let tx_object =
              Transaction_objects.find shared_info.tx_object hash
            in
            match tx_object with
            | None ->
                (* Drop that tx because no tx_object associated. this is
                   an inpossible case, we log it to investigate. *)
                let*! () = Tx_queue_events.missing_tx_object hash in
                let _ = Queue.take state.queue in
                let*! () = queue_callback shared_info `Refused in
                aux validation_state (pending_txs, rev_selected)
            | Some tx_object -> (
                let* is_valid = validate_tx validation_state raw_tx tx_object in
                match is_valid with
                | `Stop -> return (pending_txs, rev_selected)
                (* `Stop means that we don't pop transaction anymore. We
                   don't remove the last peek tx because it could be valid
                   for another call. *)
                | `Drop ->
                    (* `Drop, the current tx was evaluated and was refused
                       by the caller. *)
                    let _ = Queue.take state.queue in
                    let*! () = queue_callback shared_info `Refused in
                    aux validation_state (pending_txs, rev_selected)
                | `Keep validation_state ->
                    (* `Keep, the current tx was evaluated and was validated
                       by the caller. *)
                    let _ = Queue.take state.queue in
                    let*! () = queue_callback shared_info `Accepted in
                    aux
                      validation_state
                      ( full_tx_info :: pending_txs,
                        (raw_tx, tx_object) :: rev_selected )))
      in
      let* txs_to_mark_pending, rev_selected = aux validation_state ([], []) in
      let* () = pending ~transactions:txs_to_mark_pending in
      return @@ List.rev rev_selected

    let pending_callback ~tx_nonce ~addr ~tx_hash ~caller_callback =
     fun shared_info (reason : pending_variant) ->
      let open Lwt_syntax in
      let addr_str = Tx.address_to_string addr in
      let* res =
        match reason with
        | `Dropped ->
            let* () = Tx_queue_events.transaction_dropped tx_hash in
            return
            @@ Address_nonce.remove
                 shared_info.address_nonce
                 ~addr:addr_str
                 ~nonce:tx_nonce
                 ~rm:Tx.bitset_remove_nonce
        | `Confirmed ->
            let* () = Tx_queue_events.transaction_confirmed tx_hash in
            return
            @@ Address_nonce.confirm_nonce
                 shared_info.address_nonce
                 ~addr:addr_str
                 ~nonce:tx_nonce
                 ~next:Tx.next_nonce
      in
      let* () =
        match res with
        | Ok () -> return_unit
        | Error errs -> Tx_queue_events.callback_error errs
      in
      Transactions_per_addr.decrement shared_info.tx_per_address addr ;
      Transaction_objects.remove shared_info.tx_object tx_hash ;
      Lwt.dont_wait
        (fun () -> caller_callback (reason :> all_variant))
        (fun exn ->
          Tx_queue_events.callback_error__dont_wait__use_with_care
            [Error_monad.error_of_exn exn]) ;
      Lwt.return_unit

    let queue_callback ~tx_nonce ~addr ~tx_hash ~caller_callback =
      let addr_str = Tx.address_to_string addr in
      fun shared_info (reason : queue_variant) ->
        let open Lwt_syntax in
        let* res =
          match reason with
          | `Accepted -> return_ok_unit
          | `Refused ->
              Transactions_per_addr.decrement shared_info.tx_per_address addr ;
              Transaction_objects.remove shared_info.tx_object tx_hash ;
              return
              @@ Address_nonce.remove
                   shared_info.address_nonce
                   ~addr:addr_str
                   ~nonce:tx_nonce
                   ~rm:Tx.bitset_remove_nonce
        in
        let* () =
          match res with
          | Ok () -> return_unit
          | Error errs -> Tx_queue_events.callback_error errs
        in
        Lwt.dont_wait
          (fun () -> caller_callback (reason :> all_variant))
          (fun exn ->
            Tx_queue_events.callback_error__dont_wait__use_with_care
              [Error_monad.error_of_exn exn]) ;
        Lwt.return_unit

    let add_tx_to_queue state
        {next_nonce; payload; tx_object; callback = caller_callback} =
      let open Lwt_result_syntax in
      let addr = Tx.from_address_of_tx_object tx_object in
      let tx_nonce = Tx.nonce_of_tx_object tx_object in
      let tx_hash = Tx.hash_of_tx_object tx_object in
      let pending_callback =
        pending_callback ~tx_nonce ~addr ~tx_hash ~caller_callback
      in
      let queue_callback =
        queue_callback ~tx_nonce ~addr ~tx_hash ~caller_callback
      in
      let*! () =
        Tx_queue_events.add_transaction (Tx.hash_of_tx_object tx_object)
      in
      with_shared_info @@ fun shared_info ->
      Transactions_per_addr.increment
        shared_info.tx_per_address
        (Tx.from_address_of_tx_object tx_object) ;
      Transaction_objects.add shared_info.tx_object tx_object ;
      let (Qty next_nonce) = next_nonce in
      let*? () =
        Address_nonce.add
          shared_info.address_nonce
          ~addr:(Tx.address_to_string addr)
          ~next_nonce
          ~nonce:tx_nonce
          ~add:Tx.bitset_add_nonce
      in
      Queue.add
        {hash = tx_hash; payload; queue_callback; pending_callback}
        state.queue ;
      return_unit

    let add state ({tx_object; _} as tx_info) =
      let open Lwt_result_syntax in
      Tx_watcher.notify (Tx.hash_of_tx_object tx_object) ;
      if Compare.Int.(Queue.length state.queue < state.config.max_size) then
        (* Check number of txs by user in tx_queue. *)
        let* nb_txs_in_queue =
          with_shared_info @@ fun shared_info ->
          return
          @@ Transactions_per_addr.find
               shared_info.tx_per_address
               (Tx.from_address_of_tx_object tx_object)
        in
        match nb_txs_in_queue with
        | Some i when i >= state.config.tx_per_addr_limit ->
            let*! () =
              Tx_pool_events.txs_per_user_threshold_reached
                ~address:
                  (Ethereum_types.hex_to_string
                     (Ethereum_types.Hex
                        (Tx.address_to_string
                           (Tx.from_address_of_tx_object tx_object))))
            in
            return
              (Error
                 "Limit of transaction for a user was reached. Transaction is \
                  rejected.")
        | Some _ | None ->
            let* () = add_tx_to_queue state tx_info in
            return (Ok ())
      else
        return (Error "Transaction limit was reached. Transaction is rejected.")

    let on_request : type r request_error.
        queue_worker ->
        (r, request_error) Queue_request.t ->
        (r, request_error) result Lwt.t =
     fun self request ->
      let open Lwt_result_syntax in
      let state = Queue_worker.state self in
      match request with
      | Add tx_info -> protect @@ fun () -> add state tx_info
      | Tick {evm_node_endpoint} ->
          protect @@ fun () ->
          let all_transactions = Queue.to_seq state.queue in
          let* transactions_to_inject, remaining_transactions =
            match state.config.max_transaction_batch_length with
            | None -> return (all_transactions, Seq.empty)
            | Some max_transaction_batch_length ->
                let when_negative_length =
                  TzTrace.make
                    (Exn (Failure "Negative max_transaction_batch_length"))
                in
                let*? transactions_to_inject =
                  Seq.take
                    ~when_negative_length
                    max_transaction_batch_length
                    all_transactions
                in
                let*? remaining_transactions =
                  Seq.drop
                    ~when_negative_length
                    max_transaction_batch_length
                    all_transactions
                in
                return (transactions_to_inject, remaining_transactions)
          in

          state.queue <- Queue.of_seq remaining_transactions ;
          let* () =
            if Seq.is_empty transactions_to_inject then return_unit
            else inject ~evm_node_endpoint ~transactions:transactions_to_inject
          in
          injector_drop ()
      | Clear ->
          protect @@ fun () ->
          Queue.clear state.queue ;
          return_unit
      | Lock_transactions ->
          protect @@ fun () -> return (lock_transactions state)
      | Unlock_transactions ->
          protect @@ fun () -> return (unlock_transactions state)
      | Is_locked -> protect @@ fun () -> return (is_locked state)
      | Pop_transactions {validation_state; validate_tx} ->
          protect @@ fun () ->
          if is_locked state then return []
          else pop_queue_until state ~validate_tx ~validation_state

    type launch_error = tztrace

    let on_launch _self () config =
      let open Lwt_result_syntax in
      return {queue = Queue.create (); config; locked = false}

    let on_error (type a b) _self _status_request (_r : (a, b) Queue_request.t)
        (_errs : b) : [`Continue | `Shutdown] tzresult Lwt.t =
      Lwt_result_syntax.return `Continue

    let on_completion _ _ _ _ = Lwt.return_unit

    let on_no_request _ = Lwt.return_unit

    let on_close _ = Lwt.return_unit
  end

  type address = Tx.address

  type legacy_transaction_object = Tx.legacy

  type transaction_object = Tx.t

  let queue_table = Queue_worker.create_table Queue

  let queue_worker_promise, queue_worker_waker = Lwt.task ()

  let queue_worker =
    lazy
      (match Lwt.state queue_worker_promise with
      | Lwt.Return worker -> Ok worker
      | Lwt.Fail e -> Result_syntax.tzfail (error_of_exn e)
      | Lwt.Sleep -> Result_syntax.tzfail No_worker)

  let handle_queue_request_error rq =
    let open Lwt_syntax in
    let* rq in
    match rq with
    | Ok res -> return_ok res
    | Error (Queue_worker.Request_error errs) -> Lwt.return_error errs
    | Error (Closed None) -> Lwt.return_error [Tx_queue_is_closed]
    | Error (Closed (Some errs)) -> Lwt.return_error errs
    | Error (Any exn) -> Lwt.return_error [Exn exn]

  let bind_queue_worker f =
    let open Lwt_result_syntax in
    let res = Lazy.force queue_worker in
    match res with
    | Error [No_worker] ->
        (* There is no worker, nothing to do *)
        return_unit
    | Error errs -> fail errs
    | Ok w -> f w

  let queue_push_request worker request =
    let open Lwt_result_syntax in
    let*! (pushed : bool) = Queue_worker.Queue.push_request worker request in
    if not pushed then tzfail Tx_queue_is_closed else return_unit

  let nonce ~next_nonce address =
    let open Lwt_result_syntax in
    with_shared_info @@ fun shared_info ->
    let (Ethereum_types.Qty next_nonce) = next_nonce in
    let*? next_gap =
      Address_nonce.next_gap
        shared_info.address_nonce
        ~addr:(Tx.address_to_string address)
        ~next_nonce
    in
    return @@ Ethereum_types.Qty next_gap

  let add ?(callback = fun _ -> Lwt_syntax.return_unit) ~next_nonce tx_object
      txn =
    let open Lwt_syntax in
    let* queue_worker = queue_worker_promise in
    Queue_worker.Queue.push_request_and_wait
      queue_worker
      (Add {next_nonce; payload = txn; tx_object; callback})
    |> handle_queue_request_error

  let add ~next_nonce tx_object ~raw_tx =
    let open Lwt_result_syntax in
    let* res = add ~next_nonce tx_object raw_tx in
    match res with
    | Ok () -> return (Ok (Tx.hash_of_tx_object tx_object))
    | Error errs -> return (Error errs)

  let find txn_hash =
    let open Lwt_result_syntax in
    with_shared_info @@ fun shared_info ->
    let legacy_tx_object =
      Transaction_objects.find shared_info.tx_object txn_hash
    in
    (* TODO: https://gitlab.com/tezos/tezos/-/issues/7747
       We should instrument the TX queue to return the real
       transaction objects. *)
    return (Option.map Tx.transaction_object_from_legacy legacy_tx_object)

  let size_info () =
    let open Lwt_result_syntax in
    with_shared_info @@ fun shared_info ->
    return
      Metrics.Tx_pool.
        {
          number_of_transactions =
            Transaction_objects.length shared_info.tx_object;
          number_of_addresses =
            Transactions_per_addr.length shared_info.tx_per_address;
        }

  let shutdown () =
    let open Lwt_result_syntax in
    let* () =
      bind_injector_worker @@ fun w ->
      let*! () = Injector_worker.shutdown w in
      return_unit
    in
    let* () =
      bind_queue_worker @@ fun w ->
      let*! () = Queue_worker.shutdown w in
      return_unit
    in
    let*! () = Tx_queue_events.shutdown () in
    return_unit

  let queue_clear () =
    let open Lwt_result_syntax in
    let*? w = Lazy.force queue_worker in
    Queue_worker.Queue.push_request_and_wait w Clear
    |> handle_queue_request_error

  let clear () =
    let open Lwt_result_syntax in
    let* () = queue_clear () in
    let* () = injector_clear () in
    let*! () = Tx_queue_events.cleared () in
    return_unit

  let tx_queue_tick ~evm_node_endpoint =
    bind_queue_worker @@ fun w ->
    queue_push_request w (Tick {evm_node_endpoint})

  let tx_queue_beacon ~evm_node_endpoint ~tick_interval =
    let open Lwt_result_syntax in
    let rec loop () =
      let* () = tx_queue_tick ~evm_node_endpoint in
      let*! () = Lwt_unix.sleep tick_interval in
      loop ()
    in
    loop ()

  let lock_transactions () =
    bind_queue_worker @@ fun w -> queue_push_request w Lock_transactions

  let unlock_transactions () =
    bind_queue_worker @@ fun w -> queue_push_request w Unlock_transactions

  let is_locked () =
    let open Lwt_result_syntax in
    let*? w = Lazy.force queue_worker in
    Queue_worker.Queue.push_request_and_wait w Is_locked
    |> handle_queue_request_error

  let pop_transactions ~maximum_cumulative_size:_ ~validate_tx
      ~initial_validation_state =
    let open Lwt_result_syntax in
    let*? w = Lazy.force queue_worker in
    Queue_worker.Queue.push_request_and_wait
      w
      (Pop_transactions
         {validate_tx; validation_state = initial_validation_state})
    |> handle_queue_request_error

  let start ~config ~keep_alive () =
    let open Lwt_result_syntax in
    let* injector_worker =
      Injector_worker.launch
        injector_table
        ()
        {config; keep_alive}
        (module Injector_handlers)
    in
    let* queue_worker =
      Queue_worker.launch queue_table () config (module Queue_handlers)
    in
    let shared_info =
      {
        tx_object = Transaction_objects.empty ~start_size:(config.max_size / 4);
        address_nonce = Address_nonce.empty ~start_size:(config.max_size / 10);
        (* start with /10 and let it grow if necessary to not allocate
             too much at start. It's expected to have less different
             addresses than transactions. *)
        tx_per_address = Transactions_per_addr.empty ~start_size:500;
        (* Provide an arbitrary size for the initial hash tables, to
             be revisited if needs be. *)
      }
    in
    Lwt.wakeup injector_worker_waker injector_worker ;
    Lwt.wakeup queue_worker_waker queue_worker ;
    Lwt.wakeup shared_info_waker shared_info ;
    let*! () = Tx_queue_events.is_ready () in
    return_unit
end

module Eth_tx_container =
  Tx_container
    (Tx_queue_types.Eth_transaction_object)
    (struct
      let chain_name = "etherlink"
    end)

module Tezlink_tx_container =
  Tx_container
    (Tx_queue_types.Tezlink_operation)
    (struct
      let chain_name = "tezlink"
    end)

let tx_container (type f) ~(chain_family : f L2_types.chain_family) :
    _ * f Services_backend_sig.tx_container =
  match chain_family with
  | EVM ->
      ( Eth_tx_container.start,
        Services_backend_sig.Evm_tx_container (module Eth_tx_container) )
  | Michelson ->
      ( Tezlink_tx_container.start,
        Services_backend_sig.Michelson_tx_container
          (module Tezlink_tx_container) )

module Internal_for_tests = struct
  module Nonce_bitset = Nonce_bitset
  module Address_nonce = Address_nonce
end
