(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** In-process line amplification (ZODA step 13).

    An observer or operator node that has received enough lines of {e one}
    dimension of a published slot reconstructs the whole square and rebroadcasts
    every line on its gossip topic, so under-propagated rows and columns reach
    the rest of the network over gossip. This is the ZODA sibling of the KZG
    DAL's [Amplificator] (whole-slot reconstruct → recompute → republish).

    Divergence from the KZG amplificator, named per [dal-pq-notes/zoda-agents.md]
    §1: the KZG node offloads the (heavy, SRS-based) reconstruction to a
    dedicated process; a ZODA reconstruction is a single erasure-decode, so it is
    run {b in-process}. On large squares this briefly blocks the daemon while the
    FFI decode+encode runs; if that ever bites it can be moved to a separate
    process later. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** Outcome of {!reconstruct_entry}. *)
type reconstruction =
  | Reconstructed of {entry : Slot_cache.entry; slot : Cryptobox.slot}
      (** The re-encoded prover handle [entry] and the decoded [slot] payload it
          was built from (the caller persists the latter in {!Slot_payload_store}). *)
  | Reconstruction_failed of string
      (** Not enough lines held to decode a dimension, or the re-encode failed. *)
  | Commitment_mismatch
      (** Reconstructed, but the re-encoded row-root differs from the on-chain
          commitment — a bug, since every stored line Merkle-verified against the
          on-chain roots (step 8). *)

(** [reconstruct_entry ~cryptobox ~store ~on_chain_commitment ~level ~slot_index]
    rebuilds the full prover [encoding] of the slot published at
    ([level], [slot_index]) from the lines held for it in [store]
    ({!Cryptobox.reconstruct_from_lines}, which decodes from any [n] rows {b or}
    [n'] columns), re-encodes it into a {!Slot_cache.entry}, and checks the
    re-encoded row-root against [on_chain_commitment].

    Runs the (in-process) FFI decode + encode. Used both by the amplifier
    ({!reconstruct_and_broadcast}, below) and by the page/page-proof serving path
    ({!Rpc_server.get_slot_pages_handler}) so a node that only {e received} a
    slot's lines — never produced it — can still serve them (step 15, Gap 2). *)
val reconstruct_entry :
  cryptobox:Cryptobox.t ->
  store:Store.t ->
  on_chain_commitment:Cryptobox.commitment ->
  level:int32 ->
  slot_index:int ->
  reconstruction tzresult Lwt.t

(** The amplifier state: the set of slots whose amplification is currently in
    flight (the per-slot dedup lock). *)
type t

(** A fresh amplifier holding no in-flight amplification. *)
val create : unit -> t

(** [try_amplification t ~cryptobox ~store ~on_chain_commitment ~level
    ~slot_index ~delay_range ~broadcast ()] launches, {e in the background}
    (without blocking the caller), a reconstruct-and-rebroadcast for the slot
    published at ([level], [slot_index]) when all of:
    - no amplification for that slot is already in flight;
    - a dimension has reached its reconstruction threshold in [store]
      ([count Row >= n] or [count Col >= n']);
    - the node does not already hold {e every} line of the slot.

    It first waits a random delay drawn from [delay_range] (seconds) — giving
    gossip a chance to deliver the missing lines first and avoiding a
    reconstruct stampede across nodes — then re-checks. If the slot is still
    incomplete it reconstructs the square with
    {!Cryptobox.reconstruct_from_lines}, re-encodes it, checks the result
    against [on_chain_commitment], and calls [broadcast] to republish every line
    (gossipsub suppresses the lines peers have already seen).

    Errors are reported through {!Event}, never raised into the caller. *)
val try_amplification :
  t ->
  cryptobox:Cryptobox.t ->
  store:Store.t ->
  on_chain_commitment:Cryptobox.commitment ->
  level:int32 ->
  slot_index:int ->
  delay_range:float * float ->
  broadcast:(Slot_cache.entry -> level:int32 -> unit) ->
  unit ->
  unit tzresult Lwt.t
