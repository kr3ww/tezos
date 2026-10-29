(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** The per-slot ZODA topic permutation π (HLP step 9-b), as consumed by the
    node (step 9-c message routing/validation). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** [permutation commitment ~number_of_topics] is the permutation π of
    [0, number_of_topics) derived from the slot's [commitment] by ranking each
    index by [blake2b (row_root ‖ col_root ‖ index)] (ties broken by index):
    π(i) is the rank of [i], so π is a bijection, redrawn per slot, and
    unpredictable until the slot is committed. Both roots seed it, so π redraws
    whenever either root changes.

    This is a {b byte-identical replica} of the protocol's
    {!Dal_committee_repr.topic_permutation} — same commitment serialisation (the
    two roots concatenated, [row_root ‖ col_root], each via [Line_root.to_bytes],
    the very bytes the protocol hashes), same [blake2b], same [int31] index
    serialisation, same tie-break — so the node and the protocol agree on which
    physical line π(t) rides each virtual topic t.
    The committee-driven subscription test cross-checks this against the
    protocol's [line_assignment] RPC.

    The permutation is memoised per commitment. At [lines_per_topic = 1] (the
    only supported value), [number_of_topics] is the number of rows. *)
val permutation : Cryptobox.commitment -> number_of_topics:int -> int -> int
