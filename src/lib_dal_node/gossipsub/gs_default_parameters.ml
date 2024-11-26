(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2023 Functori,     <contact@functori.com>                   *)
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

(** This module defines the default values for simple Gossip parameters and
    limits. These values are used or re-defined in the DAL node before
    instantiating the Gossipsub worker. *)

(* FIXME: https://gitlab.com/tezos/tezos/-/issues/5559

   Document why we choose these default values for GS parameters.

   Note: The current default value was copied from The Go implementation *)

module Topic_score = struct
  let time_in_mesh_weight = 1.0

  let time_in_mesh_cap = 3600.0

  let time_in_mesh_quantum = Types.Span.of_float_s 1.0

  let first_message_deliveries_weight = 1.0

  let first_message_deliveries_cap = 2000

  let first_message_deliveries_decay = 0.5

  (* This part of the score is deactivated because we cannot predict a
     delivery weight. *)
  let mesh_message_deliveries_weight = 0.

  let mesh_message_deliveries_window = Types.Span.of_float_s 0.01

  let mesh_message_deliveries_activation = Types.Span.of_int_s 5

  let mesh_message_deliveries_cap = 100

  let mesh_message_deliveries_threshold = 20

  let mesh_message_deliveries_decay = 0.5

  (* This part of the score is deactivated because we cannot predict a
     delivery weight. *)
  let mesh_failure_penalty_weight = 0.

  let mesh_failure_penalty_decay = 0.5

  let invalid_message_deliveries_weight = ~-.1.

  let invalid_message_deliveries_decay = 0.3
end

module Score = struct
  let topic_score_cap = Some 3600.

  let behaviour_penalty_weight = ~-.10.0

  let behaviour_penalty_threshold = 0.0

  let behaviour_penalty_decay = 0.2

  let app_specific_weight = 10.

  let decay_zero = 0.1
end

module Limits = struct
  let max_recv_ihave_per_heartbeat = 10

  let max_sent_iwant_per_heartbeat = 5000

  let max_gossip_retransmission = 3

  let degree_optimal = 6

  let publish_threshold = 0.

  let gossip_threshold = 0.

  let do_px = true

  let peers_to_px = 16

  let accept_px_threshold = 0.

  let unsubscribe_backoff = Types.Span.of_int_s 10

  let graft_flood_threshold = Types.Span.of_int_s 10

  let prune_backoff = Types.Span.of_int_s 60

  let retain_duration = Types.Span.of_int_s 10

  let fanout_ttl = Types.Span.of_int_s 60

  let heartbeat_interval = Types.Span.of_int_s 1

  let backoff_cleanup_ticks = 15

  let score_cleanup_ticks = 1

  let degree_low = 5

  let degree_high = 12

  let degree_score = 4

  let degree_out = 2

  let degree_lazy = 6

  let gossip_factor = 0.25

  let history_length = 5

  let history_gossip_length = 3

  let opportunistic_graft_ticks = 60L

  let opportunistic_graft_peers = 2

  let opportunistic_graft_threshold = 1.

  let seen_history_length = 120
end

module Peer_filter = struct
  let peer_filter _peer _action = true
end

module Stats = struct
  type datum = {published_level : int32; slot_index : int; shard_index : int}

  let pp_datum fmt {published_level; slot_index; shard_index} =
    Format.fprintf
      fmt
      "(pub:%ld , slot:%d, shard:%d)"
      published_level
      slot_index
      shard_index

  type datum_info = {
    mutable releasable_time : float option;
    mutable released_time : float option;
    mutable sent_time : float option;
    mutable baker : Signature.Public_key_hash.t option;
  }

  module H =
    Aches.Vache.Map (Aches.Vache.FIFO_Precise) (Aches.Vache.Strong)
      (struct
        type t = datum

        let equal {published_level; slot_index; shard_index} e =
          Int32.equal published_level e.published_level
          && slot_index = e.slot_index
          && shard_index = e.shard_index

        let hash = Hashtbl.hash
      end)

  let stats : datum_info H.t = H.create (512 * 16 * 16)

  let update_old x update = match x with Some _ -> () | None -> update ()

  let merge old neu =
    update_old old.releasable_time (fun () ->
        old.releasable_time <- neu.releasable_time) ;
    update_old old.released_time (fun () ->
        old.released_time <- neu.released_time) ;
    update_old old.sent_time (fun () -> old.sent_time <- neu.sent_time) ;
    update_old old.baker (fun () -> old.baker <- neu.baker)

  let update datum datum_info =
    match H.find_opt stats datum with
    | None -> H.replace stats datum datum_info
    | Some old -> merge old datum_info

  let pp_baker fmt x =
    match x with
    | None -> Format.fprintf fmt "????????????????????????????????????"
    | Some baker -> Signature.Public_key_hash.pp fmt baker

  module HI = Hashtbl.Make (struct
    type t = int32 * int

    let equal (a1, b1) (a2, b2) = Int32.equal a1 a2 && b1 = b2

    let hash = Hashtbl.hash
  end)

  let pp =
    let old_perc = ref @@ HI.create 101 in
    fun block_level ->
      let diff_string before after =
        match (before, after) with
        | Some a, Some b -> Float.to_string (b -. a)
        | Some _a, None -> "Not sent"
        | None, Some _b -> Format.sprintf "Should not happen"
        | None, None -> "-"
      in
      let summary = HI.create 101 in
      Format.eprintf "---- [stats on outgoing shards propagation] ----@." ;
      H.fold
        (fun datum datum_info () ->
          let k = (datum.published_level, datum.slot_index) in
          let old_v =
            match HI.find summary k with
            | Some v -> v
            | None ->
                let init = ref 0 in
                HI.add summary k init ;
                init
          in
          if Option.is_some datum_info.baker then incr old_v ;
          Format.eprintf
            "%a %a release-latency:%s  send-latency: %s@."
            pp_datum
            datum
            pp_baker
            datum_info.baker
            (diff_string datum_info.releasable_time datum_info.released_time)
            (diff_string datum_info.released_time datum_info.sent_time))
        stats
        () ;
      Format.eprintf "--- summary ---@." ;
      let new_perc = HI.create 101 in
      let summary_l = HI.fold (fun k v acc -> (k, v) :: acc) summary [] in
      let summary_l =
        List.fast_sort
          (fun ((lvl1, slot1), _) ((lvl2, slot2), _) ->
            let c = Int32.compare lvl1 lvl2 in
            if c <> 0 then c else slot1 - slot2)
          summary_l
      in
      List.iter
        (fun (((pub_level, slot) as k), total_sent) ->
          let perc = float !total_sent /. 512. *. 100. in
          let old_perc =
            match HI.find_opt !old_perc k with Some p -> p | None -> 0.
          in
          HI.add new_perc k perc ;
          Format.eprintf
            "%ld, %d: total_sent %d, percentage sent %0.2f%% (1-lvl diff: \
             %0.2f %%)(snapshot of block_level %ld)@."
            pub_level
            slot
            !total_sent
            perc
            (perc -. old_perc)
            block_level)
        summary_l ;
      old_perc := new_perc
end
