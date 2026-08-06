(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Follows the Layer 1 chain and exposes a stream of {e finalized} heads, each
    delivered exactly once and in increasing level order.

    This wraps {!Octez_crawler.Layer_1}, whose [iter_heads] fires on every new
    head — several times for one level when it is (re)proposed across consensus
    rounds, and with gaps when the node briefly lags. Consuming raw heads
    directly would re-run per-finalized-level work (dissemination, the
    attestation verdict, publication) on the duplicates and skip the gaps. This
    module deduplicates and gap-fills by tracking the last notified finalized
    level, mirroring the KZG DAL node's [Crawler]
    ([src/lib_dal_node/crawler.ml]).

    A head at level [l] is finalized (Tenderbake 2-block finality) once level
    [l + 2] exists, so the finalized head reported for raw head [l] is
    [l - 2]. *)

type t

(** [start ~name ~chain ~reconnection_delay ?last_notified_level cctxt] connects
    to the Layer 1 node at [cctxt] and starts tracking finalized heads.
    Finalized levels at or below [last_notified_level] are not emitted; it
    defaults to [current_head_level - 2] (tracking then begins at the next
    finalized level). *)
val start :
  name:string ->
  chain:Tezos_shell_services.Chain_services.chain ->
  reconnection_delay:float ->
  ?last_notified_level:int32 ->
  Tezos_rpc.Context.generic ->
  t Lwt.t

(** [finalized_heads_stream t] is the finalized-heads stream: each element is a
    finalized block [(hash, level)], delivered once and in increasing [level]
    order. It is the single-consumer base stream (not a clone), so it must be
    consumed by exactly one reader. *)
val finalized_heads_stream : t -> (Block_hash.t * int32) Lwt_stream.t

(** [monitor_promise t] is the background head-tracking loop. It resolves only
    on a fatal (non-reconnectable) Layer 1 error; await it alongside the stream
    consumer so such an error propagates rather than silently stalling the
    stream. *)
val monitor_promise : t -> unit tzresult Lwt.t

(** [is_stopped t] is [true] once {!shutdown} has been called. The stream
    consumer uses it to distinguish a deliberate shutdown (the stream closed
    with [None]) from an unexpected closure. *)
val is_stopped : t -> bool

(** [shutdown t] closes the stream, cancels the tracking loop and shuts the
    underlying crawler down. To be used on exit. *)
val shutdown : t -> unit Lwt.t
