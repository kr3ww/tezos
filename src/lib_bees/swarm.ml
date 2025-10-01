(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com       *)
(*                                                                           *)
(*****************************************************************************)

(** [with_chunks ?ordered chunk_size f list] applies the function [f] to each
    chunk of size [chunk_size] in the list [list] and returns a list of
    promises. The function processes chunks incrementally without precomputing
    the entire list of chunks. If [ordered] is true (default is false), the
    order of elements in each chunk is preserved. *)
type 'error aggregated_error = {first : 'error; others : 'error list}

let with_chunks ?(ordered = false) chunk_size (f : 'a list -> 'b Eio.Promise.t)
    list : 'b Eio.Promise.t list =
  let rec aux current current_size acc list : 'b Eio.Promise.t list =
    match list with
    | [] ->
        if current_size > 0 then
          let chunk = if ordered then List.rev current else current in
          List.rev (f chunk :: acc)
        else List.rev acc
    | x :: xs ->
        if current_size < chunk_size then
          aux (x :: current) (current_size + 1) acc xs
        else
          let chunk = if ordered then List.rev current else current in
          aux [x] 1 (f chunk :: acc) xs
  in
  aux [] 0 [] list

(** [to_chunks ?ordered chunk_size list] splits the list [list] into chunks of size [chunk_size].
    If [ordered] is true (default is false), the order of the sublists is preserved. *)
let to_chunks ?(ordered = false) chunk_size list =
  if chunk_size <= 0 then invalid_arg "chunk_size must be greater than 0" ;
  let promises =
    with_chunks ~ordered chunk_size Eio.Promise.create_resolved list
  in
  let chunks = Eio.Fiber.List.map Eio.Promise.await promises in
  if ordered then chunks else List.rev chunks

let map func list = Task_worker.launch_tasks_and_wait "swarm_map" func list

let mapi func list =
  Task_worker.launch_tasks_and_wait
    "swarm_map"
    (fun (i, x) -> func i x)
    (List.mapi (fun i x -> (i, x)) list)

(* Walk a list of result values, preserving successes in order whilst
   accumulating every failure so that callers can surface richer diagnostics. *)
let collect_results results =
  let rec aux acc first extras = function
    | [] -> (
        match first with
        | None -> Ok (List.rev acc)
        | Some e -> Error {first = e; others = List.rev extras})
    | Ok v :: tl -> aux (v :: acc) first extras tl
    | Error e :: tl -> (
        match first with
        | None -> aux acc (Some e) extras tl
        | Some _ -> aux acc first (e :: extras) tl)
  in
  aux [] None [] results

type task_worker_failure =
  | Task_worker_failure : 'a Task_worker.message_error aggregated_error -> task_worker_failure

exception Task_worker_failed of task_worker_failure

let raise_task_worker_error agg =
  raise (Task_worker_failed (Task_worker_failure agg))

let summarise_worker_error agg =
  Task_worker.Any (Task_worker_failed (Task_worker_failure agg))

let iter (func : 'a -> unit) list =
  ignore (Task_worker.launch_tasks_and_wait "swarm_iter" func list)

let iteri func list =
  Task_worker.launch_tasks_and_wait
    "swarm_iteri"
    (fun (i, x) -> func i x)
    (List.mapi (fun i x -> (i, x)) list)

let reduce (func : 'a -> 'a -> 'a) ?(chunk_size = 200) list =
  (* Splits the list into chunks of size [chunk_size] and reduces each chunk
     using the provided function [func]. Each reduction is handled in a
     detached task and associated with a unique Eio.Promise.t. At the end of the
     first reduction, the function returns a list of promises. All promises are
     resolved in parallel. Once resolved, a last reduction is performed on the
     results of each batched reduction. *)
  let open Result_syntax in
  if chunk_size <= 0 then invalid_arg "chunk_size must be greater than 0" ;
  let reduce_chunk :
      'a list -> ('a, 'b Task_worker.message_error) result Eio.Promise.t =
   fun chunk ->
    match (chunk : 'a list) with
    | hd :: tl ->
        let f () = List.fold_left func hd tl in
        (* Launch the task and return a promise *)
        Task_worker.launch_task_and_wait "swarm_reduce_chunk" f ()
    | _ -> assert false
  in
  (* Detach all tasks in the first step *)
  let promises = with_chunks ~ordered:true chunk_size reduce_chunk list in
  (* Await resolution of all promises in the second step *)
  let results = Eio.Fiber.List.map (fun p -> Eio.Promise.await p) promises in
  (* Perform the final reduction on the results *)
  match results with
  | [] -> return (Error `Empty_list)
  | hd :: tl ->
      let* hd in
      let rec aux acc = function
        | [] -> return (Ok acc)
        | x :: xs ->
            let* x in
            aux (func acc x) xs
      in
      aux hd tl

(** [map_reduce ~map_f ~reduce_f ~chunk_size list] applies the mapping function [map_f] to
    each element of [list], then reduces the resulting list using the reduction
    function [reduce_f]. If an exception occurs during execution, it is
    propagated. *)
let map_reduce ~map_f ~reduce_f ~chunk_size list =
  let mapped_results =
    try Ok (map map_f list) with exn -> Error (Task_worker.Any exn)
  in
  match mapped_results with
  | Error e -> Error e
  | Ok results -> (
      match collect_results results with
      | Error agg -> Error (summarise_worker_error agg)
      | Ok mapped -> reduce ~chunk_size reduce_f mapped)

(** [filter ?ordered f list] filters the elements of [list] using the predicate
    [f]. If [ordered] is true (default is false), the order of elements in the
    output list is preserved, reducing parallelism. If [ordered] is false, the
    filtering is performed in parallel, and the order of elements in the output
    list is not guaranteed. If the filter triggers an exception, the whole
    filtering is discarded and the exception is reraised.
*)
let filter ?(ordered = false) (f : 'a -> bool) (list : 'a list) : 'a list =
  if ordered then
    let results = map (fun x -> if f x then Ok x else Error `Filtered) list in
    (match collect_results results with
    | Error agg -> raise_task_worker_error agg
    | Ok results ->
        let rec gather acc = function
          | [] -> List.rev acc
          | Ok x :: tl -> gather (x :: acc) tl
          | Error `Filtered :: tl -> gather acc tl
          | Error _ :: _ -> raise (Failure "unexpected filter error")
        in
        gather [] results)
  else
    (* Keep a finite backlog so producers experience back-pressure instead of
       filling an unbounded stream. The factor 4 strikes a balance between
       throughput and memory footprint. *)
    let stream_capacity = max 1 (Task_worker.number_of_domains * 4) in
    let stream = Eio.Stream.create stream_capacity in
    (* Fiber that waits on the stream and collects results in a list *)
    Eio.Switch.run ~name:"filter" (fun sw ->
        let promise =
          Eio.Fiber.fork_promise ~sw (fun () ->
              let rec loop acc =
                match Eio.Stream.take stream with
                | Some (Ok x) -> loop (x :: acc)
                | Some (Error e) ->
                    (* in case of error, return it and discard the stream *)
                    Error e
                | None -> Ok acc
              in

              loop [])
        in
        (* Launch tasks to filter the list and populate the stream
           with elements that satisfy the predicate [f]. If [f] returns true,
           the element is added to the stream, otherwise it is skipped.
        *)
        let results =
          Task_worker.launch_tasks_and_wait
            "swarm_filter"
            (fun x ->
              try
                if f x then Eio.Stream.add stream (Some (Ok x)) ;
                Ok ()
              with e ->
                (* in case of error, propagate it into the stream *)
                Eio.Stream.add stream (Some (Error (Exn e))) ;
                Ok ())
            list
        in
        let signal_end () =
          try Eio.Stream.add stream None with _ -> ()
        in
        (match collect_results results with
        | Ok _ -> signal_end ()
        | Error agg ->
            signal_end () ;
            raise_task_worker_error agg) ;
        let res = Eio.Promise.await_exn promise in
        match res with
        | Error (Exn e) -> raise e
        | Ok res -> res
        | _ -> assert false)
