(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module L1 = Octez_crawler.Layer_1

type t = {
  crawler_lib : L1.t;
  stream : (Block_hash.t * int32) Lwt_stream.t;
  stream_push : (Block_hash.t * int32) option -> unit;
  monitor_promise : unit tzresult Lwt.t;
  mutable stopped : bool;
}

(* Track finalized heads on top of [L1.iter_heads]'s raw-head stream. [process]
   runs per raw head: it emits the new-head trace event, then — unless the head
   is too early or already covered — walks two predecessors to the finalized
   head ([raw - 2], Tenderbake 2-block finality) and pushes every finalized
   level strictly above [last_notified_level], in increasing order, advancing
   the watermark. A level (re)proposed across rounds fires [process] again but
   its finalized level is [<= last_notified_level], so nothing is pushed; a gap
   (a skipped raw head) is filled because [catch_up] walks all the way down to
   the watermark. Mirrors [finalized_heads_monitor] in
   [src/lib_dal_node/crawler.ml], adapted: the ZODA head loop needs only the
   finalized {e level}, so the stream carries [(hash, level)] rather than the
   full shell header and no shell-header cache is kept — [L1.get_predecessor]
   returns the level and caches predecessors itself. *)
let finalized_heads_monitor ~name ~last_notified_level crawler_lib stream_push =
  let open Lwt_result_syntax in
  let last_notified_level = ref last_notified_level in
  (* Walk predecessors from the finalized head down to the watermark,
     accumulating (oldest-first) the blocks with level strictly above it.
     Returns [(complete, acc)]: [complete] is [false] iff a [get_predecessor]
     failed mid-walk, in which case [acc] holds only the (top) prefix reached
     before the failure. *)
  let rec catch_up hash level acc =
    if Compare.Int32.(level <= !last_notified_level) then return (true, acc)
    else
      let*! res = L1.get_predecessor crawler_lib (hash, level) in
      match res with
      | Error error ->
          let*! () =
            Event.emit
              Event.crawler_failed_to_fetch_block
              (Int32.pred level, error)
          in
          return (false, acc)
      | Ok (pred_hash, pred_level) ->
          catch_up pred_hash pred_level ((hash, level) :: acc)
  in
  let process (hash, (header : Block_header.t)) =
    let level = header.shell.level in
    let*! () = Event.emit Event.layer1_new_head level in
    if Compare.Int32.(level <= !last_notified_level) then return_unit
    else if Compare.Int32.(level <= 2l) then return_unit
    else
      (* Walk two predecessors to the finalized head (raw - 2, Tenderbake
         2-block finality) via the shared [nth_predecessor] helper. A transient
         fetch failure is tolerated exactly as in [catch_up]: skip this head
         (leaving the watermark untouched) and retry from the next one, rather
         than returning an error that aborts the whole monitor. *)
      let*! fin =
        L1.nth_predecessor
          ~get_predecessor:(L1.get_predecessor crawler_lib)
          2
          (hash, level)
      in
      match fin with
      | Error error ->
          let*! () =
            Event.emit Event.crawler_failed_to_fetch_block (level, error)
          in
          return_unit
      | Ok ((finalized_hash, finalized_level), _history) ->
          let* complete, delta = catch_up finalized_hash finalized_level [] in
          (* Publish and advance the watermark only on a gap-free walk: on a
             partial walk (a transient [get_predecessor] failure mid-way) push
             nothing and leave the watermark, so the next head retries the whole
             range — otherwise the un-walked levels below the failure point would
             be skipped forever. [Int32.max] keeps the watermark monotone, so a
             re-proposed level or a lower-level reorg (empty [delta]) never moves
             it backward and never re-pushes an already-delivered level. *)
          if complete then (
            List.iter (fun finalized -> stream_push (Some finalized)) delta ;
            last_notified_level :=
              Int32.max !last_notified_level finalized_level) ;
          return_unit
  in
  (* [iter_heads] replays the latest already-seen head — it prepends
     [last_seen] to its stream — so the boot head is delivered without an
     explicit initial [process], and adding one (as the KZG sibling does) would
     emit [layer1_new_head] twice for it. *)
  L1.iter_heads ~name crawler_lib process

let start ~name ~chain ~reconnection_delay ?last_notified_level cctxt =
  let open Lwt_syntax in
  let* crawler_lib = L1.start ~name ~chain ~reconnection_delay cctxt in
  let* last_notified_level =
    match last_notified_level with
    | Some l -> return l
    | None ->
        let* _hash, (header : Block_header.t) =
          match L1.get_latest_head crawler_lib with
          | Some head -> return head
          | None -> L1.wait_first crawler_lib
        in
        return (Int32.sub header.shell.level 2l)
  in
  let last_notified_level = Int32.max 0l last_notified_level in
  let stream, stream_push = Lwt_stream.create () in
  let monitor_promise =
    finalized_heads_monitor ~name ~last_notified_level crawler_lib stream_push
  in
  return {crawler_lib; stream; stream_push; monitor_promise; stopped = false}

(* Single consumer in the ZODA node, so the base stream is returned directly
   rather than cloned (the KZG sibling clones for multiple consumers). Cloning
   while never consuming the base would pin every pushed finalized head for the
   node's lifetime. *)
let finalized_heads_stream {stream; _} = stream

let monitor_promise {monitor_promise; _} = monitor_promise

let is_stopped {stopped; _} = stopped

let shutdown t =
  (* Set [stopped] before closing the stream so the consumer, on seeing the
     terminating [None], can tell this deliberate shutdown from an unexpected
     closure. *)
  t.stopped <- true ;
  t.stream_push None ;
  Lwt.cancel t.monitor_promise ;
  L1.shutdown t.crawler_lib
