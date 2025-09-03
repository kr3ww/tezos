(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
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

let in_block operation_hash operations =
  let exception Found of int * int in
  try
    List.iteri
      (fun i ops ->
        List.iteri
          (fun j op ->
            if Operation_hash.equal operation_hash op then raise (Found (i, j)))
          ops)
      operations ;
    None
  with Found (i, j) -> Some (i, j)

type operation_status =
  | Confirmed of (Block_hash.t * int * int)
  | Pending
  | Still_not_found

let wait_for_operation_inclusion (ctxt : #Client_context.full) ~chain
    ?(predecessors = 10) ?(confirmations = 1) ?branch operation_hash =
  let open Lwt_result_syntax in
  let debug msg =
    prerr_endline msg ;
    flush stderr
  in
  debug "Execution Step: Starting wait_for_operation_inclusion" ;
  let exception WrapError of error list in
  let exception Outdated of Operation_hash.t in
  let blocks : ((Block_hash.t * int * int) * int) option Block_hash.Table.t =
    Block_hash.Table.create ~random:true confirmations
  in
  debug "Execution Step: Created blocks table" ;
  let fetch_predecessors (hash, header) =
    debug "Execution Step: Fetching predecessors" ;
    let rec loop acc (_hash, header) =
      let predecessor = header.Block_header.predecessor in
      if Block_hash.Table.mem blocks predecessor then return acc
      else
        let* shell =
          Chain_services.Blocks.Header.shell_header
            ctxt
            ~chain
            ~block:(`Hash (predecessor, 0))
            ()
        in
        let block = (predecessor, shell) in
        loop (block :: acc) block
    in
    let*! r = loop [(hash, header.Block_header.shell)] (hash, header.shell) in
    match r with
    | Ok blocks ->
        debug "Execution Step: Successfully fetched predecessors" ;
        Lwt.return blocks
    | Error err ->
        let*! () =
          ctxt#warning
            "Error while fetching block (ignored): %a"
            pp_print_trace
            err
        in
        debug "Execution Step: Error while fetching predecessors" ;
        Lwt.return_nil
  in
  let process hash header =
    debug "Execution Step: Processing block" ;
    let block = `Hash (hash, 0) in
    debug ("Execution Step: Processing block " ^ Block_hash.to_b58check hash) ;
    let predecessor = header.Tezos_base.Block_header.predecessor in
    debug
      ("Execution Step: Predecessor is " ^ Block_hash.to_b58check predecessor) ;
    let pred_block =
      WithExceptions.Option.to_exn ~none:Not_found
      @@ Block_hash.Table.find blocks predecessor
    in
    debug "Execution Step: Found predecessor in table" ;
    match pred_block with
    | Some (block_with_op, n) ->
        debug "Execution Step: Predecessor had the operation" ;
        let*! () =
          ctxt#answer
            "Operation received %d confirmations as of block: %a"
            (n + 1)
            Block_hash.pp
            hash
        in
        Block_hash.Table.add blocks hash (Some (block_with_op, n + 1)) ;
        if n + 1 < confirmations then (
          debug "Execution Step: Operation still pending" ;
          return Pending)
        else (
          debug "Execution Step: Operation confirmed" ;
          return (Confirmed block_with_op))
    | None -> (
        debug
          "Execution Step: Predecessor did not have the operation, checking \
           current block" ;
        debug
          (Printf.sprintf
             "Execution Step: Fetching operations for block %s"
             (Block_hash.to_b58check hash)) ;
        let* operations =
          Shell_services.Blocks.Operation_hashes.operation_hashes
            ctxt
            ~chain
            ~block
            ()
        in
        debug "Execution Step: Fetched operations in block" ;
        match in_block operation_hash operations with
        | None ->
            Block_hash.Table.add blocks hash None ;
            debug "Execution Step: Operation still not found" ;
            return Still_not_found
        | Some (i, j) ->
            let*! () =
              ctxt#answer
                "Operation found in block: %a (pass: %d, offset: %d)"
                Block_hash.pp
                hash
                i
                j
            in
            Block_hash.Table.add blocks hash (Some ((hash, i, j), 0)) ;
            if confirmations <= 0 then (
              debug "Execution Step: Operation confirmed immediately" ;
              return (Confirmed (hash, i, j)))
            else (
              debug "Execution Step: Operation pending" ;
              return Pending))
  in
  let check_branch_alive () =
    debug "Execution Step: Checking if branch is alive" ;
    match branch with
    | Some branch_hash -> (
        let*! r =
          Shell_services.Blocks.live_blocks ctxt ~chain ~block:(`Head 0) ()
        in
        match r with
        | Ok live_blocks ->
            if Block_hash.Set.mem branch_hash live_blocks then (
              debug "Execution Step: Branch is alive" ;
              Lwt.return_unit)
            else
              let*! () =
                ctxt#error
                  "The operation %a is outdated and may never be included in \
                   the chain.@,\
                   We recommend to use an external block explorer."
                  Operation_hash.pp
                  operation_hash
              in
              debug "Execution Step: Branch is outdated" ;
              Lwt.fail (Outdated operation_hash)
        | Error err ->
            debug "Execution Step: Error while checking branch" ;
            Lwt.fail (WrapError err))
    | None ->
        debug "Execution Step: No branch specified" ;
        Lwt.return_unit
  in
  let* stream, stop = Shell_services.Monitor.heads ctxt chain in
  let*! o = Lwt_stream.get stream in
  match o with
  | None ->
      debug "Execution Step: No head found in stream" ;
      assert false
  | Some (head, _) ->
      debug "Execution Step: Head found, starting loop" ;
      let rec loop n =
        if n >= 0 then (
          debug
            ("Execution Step: Searching in head predecessors, n = "
           ^ string_of_int n) ;
          let block = `Hash (head, n) in
          let* hash = Shell_services.Blocks.hash ctxt ~chain ~block () in
          let* shell =
            Shell_services.Blocks.Header.shell_header ctxt ~chain ~block ()
          in
          let* r = process hash shell in
          match r with
          | Confirmed block ->
              debug "Execution Step: Operation confirmed in loop" ;
              stop () ;
              return block
          | Pending | Still_not_found ->
              debug "Execution Step: Operation not found, continuing loop" ;
              loop (n - 1))
        else (
          debug "Execution Step: Searching in new heads" ;
          let* o =
            Lwt.catch
              (fun () ->
                Lwt_result.ok
                @@
                let stream = Lwt_stream.map_list_s fetch_predecessors stream in
                Lwt_stream.find_s
                  (fun (hash, header) ->
                    let*! r = process hash header in
                    match r with
                    | Ok Pending -> Lwt.return_false
                    | Ok Still_not_found ->
                        let*! () = check_branch_alive () in
                        Lwt.return_false
                    | Ok (Confirmed _) -> Lwt.return_true
                    | Error err -> Lwt.fail (WrapError err))
                  stream)
              (function
                | WrapError e -> Lwt.return_error e | exn -> Lwt.reraise exn)
          in
          match o with
          | None ->
              debug "Execution Step: No new head found" ;
              failwith "..."
          | Some (hash, _) -> (
              stop () ;
              match Block_hash.Table.find blocks hash with
              | None | Some None -> assert false
              | Some (Some (hash, _)) ->
                  debug "Execution Step: Operation confirmed in new head" ;
                  return hash))
      in
      let* block_hook =
        match branch with
        | Some branch_hash ->
            let* branch_header =
              Shell_services.Blocks.Header.shell_header
                ctxt
                ~chain
                ~block:(`Hash (branch_hash, 0))
                ()
            in
            let branch_level = branch_header.Block_header.level in
            let* head_shell =
              Shell_services.Blocks.Header.shell_header
                ctxt
                ~chain
                ~block:(`Hash (head, 0))
                ()
            in
            let head_level = head_shell.Block_header.level in
            return Int32.(to_int (sub head_level branch_level))
        | None ->
            let* head_header =
              Shell_services.Blocks.Header.shell_header ctxt ~chain ()
            in
            let head_level = Int32.to_int head_header.level in
            let block_hook = min predecessors (head_level - 1) in
            assert (head_level - (block_hook + 1) >= 0) ;
            return block_hook
      in
      let* oldest =
        Block_services.Empty.hash
          ctxt
          ~chain
          ~block:(`Hash (head, block_hook + 1))
          ()
      in
      Block_hash.Table.add blocks oldest None ;
      loop block_hook

let lookup_operation_in_previous_block ctxt chain operation_hash i =
  let open Lwt_result_syntax in
  let* block = Block_services.Empty.hash ctxt ~block:(`Head i) () in
  let* operations =
    Shell_services.Blocks.Operation_hashes.operation_hashes
      ctxt
      ~chain
      ~block:(`Hash (block, 0))
      ()
  in
  match in_block operation_hash operations with
  | None -> return_none
  | Some (a, b) -> return_some (block, a, b)

let lookup_operation_in_previous_blocks (ctxt : #Client_context.full) ~chain
    ~predecessors operation_hash =
  let open Lwt_result_syntax in
  let rec loop i =
    if i = predecessors + 1 then return_none
    else
      let* o = lookup_operation_in_previous_block ctxt chain operation_hash i in
      match o with
      | None -> loop (i + 1)
      | Some (block, a, b) -> return_some (block, a, b)
  in
  loop 0

let wait_for_bootstrapped ?(retry = fun f x -> f x)
    (ctxt : #Client_context.full) =
  let open Lwt_result_syntax in
  let display = ref false in
  Lwt.dont_wait
    (fun () ->
      let*! () = ctxt#sleep 0.3 in
      if not !display then (
        let*! () = ctxt#answer "Waiting for the node to be bootstrapped..." in
        display := true ;
        Lwt.return_unit)
      else Lwt.return_unit)
    (fun exc ->
      let (_ : unit Lwt.t) =
        let*! () =
          ctxt#error "Uncaught exception: %s\n%!" (Printexc.to_string exc)
        in
        ctxt#error "Progress not monitored anymore\n%!"
      in
      ()) ;
  let* stream, _stop = retry Monitor_services.bootstrapped ctxt in
  let*! () =
    Lwt_stream.iter_s
      (fun (hash, time) ->
        if !display then
          ctxt#message
            "Current head: %a (timestamp: %a, validation: %a)"
            Block_hash.pp_short
            hash
            Time.System.pp_hum
            (Time.System.of_protocol_exn time)
            Time.System.pp_hum
            (ctxt#now ())
        else Lwt.return_unit)
      stream
  in
  display := true ;
  let*! () = ctxt#answer "Node is bootstrapped." in
  return_unit
