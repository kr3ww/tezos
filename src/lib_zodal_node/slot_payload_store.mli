(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** On-disk store of decoded slot payloads, keyed by [(published_level,
    slot_index)].

    A slot's {!Tezos_crypto_zodal.Cryptobox.slot} (its raw byte payload) is the
    {e most compact} durable form of the data — 1× the slot size, versus the
    encoded square (the prover handle {!Slot_cache.entry}) at ~4× or its lines at
    up to ~8×. This store is what a node keeps to serve a slot's pages and page
    proofs across the (long) refutation window (HLP steps 14-15): on a serving-path
    {!Slot_cache} miss, {!Rpc_server.resolve_entry} re-encodes the handle from the
    stored payload ({!Tezos_crypto_zodal.Cryptobox.encode}) rather than holding the
    encoded square in memory or reconstructing it from lines each time.

    Populated where the payload is in hand and the published level is known: the
    producer stores its produced slot at dissemination; a node that only received
    the slot stores the payload it reconstructed from the lines. Retention is
    profile-dependent (an operator keeps it for the refutation window, others
    briefly): see {!Window.slot_payload_retention}. This is the ZODA counterpart of
    the KZG node keeping operator slot payloads as the canonical source of pages
    ([src/lib_dal_node/node_context.ml]).

    File-based like {!Store}: one file per slot, atomically written, with a
    non-raising level-based {!gc}. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** A handle on a slot-payload store rooted at some directory. *)
type t

(** [init ~root_dir] opens the store rooted at [root_dir], creating the directory
    (and its parents) if needed. *)
val init : root_dir:string -> t tzresult Lwt.t

(** [root_dir store] is the directory backing [store]. *)
val root_dir : t -> string

(** [save store ~published_level ~slot_index slot] persists [slot] under
    [(published_level, slot_index)], overwriting any payload already stored there.
    The write is atomic: a reader never observes a partially-written payload. *)
val save :
  t ->
  published_level:int32 ->
  slot_index:int ->
  Cryptobox.slot ->
  unit tzresult Lwt.t

(** [find store ~published_level ~slot_index] reads back the payload stored for
    that slot, or [None] if none is stored. *)
val find :
  t ->
  published_level:int32 ->
  slot_index:int ->
  Cryptobox.slot option tzresult Lwt.t

(** [gc store ~below_level] removes every payload whose [published_level] is
    strictly below [below_level], returning [(pruned, failures)]: the number of
    payload files removed and a [tztrace] per file whose removal failed. Never
    raises — a removal failure (e.g. a concurrent write) is caught and returned in
    [failures], retried on the next call, rather than aborting head processing
    (same discipline as {!Store.gc}). *)
val gc : t -> below_level:int32 -> (int * tztrace list) tzresult Lwt.t
