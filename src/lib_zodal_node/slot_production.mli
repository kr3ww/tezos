(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Slot production for the post-quantum (ZODA) DAL node.

    This is the {b publish/inject} slice of the ZODA node (milestone M2): it
    turns a slot into the on-chain {!Tezos_crypto_zodal.Cryptobox.publication_commitment}
    bundle that a [Publish_commitment] operation carries. The full data plane
    (dissemination of the rows/columns and proof vectors, store, gossip, RPC) is
    a sibling of the KZG node and is built out in M3; it is deliberately not
    pulled in here, which keeps this module decoupled from [Node_context]. *)

(** [produce_publication_commitment ~parameters ~padding slot] ZODA-encodes the
    [slot] string, right-padded with [padding] up to [parameters.slot_size], and
    returns its on-chain publication-commitment bundle (row-root, column-root,
    proof-vector digest).

    The off-chain proof vectors and the encoding handle (needed for
    dissemination in M3) are discarded here — only the publication commitment,
    which is what is submitted on L1, is returned.

    Fails with [`Fail msg] if [slot] is larger than [parameters.slot_size] or if
    the ZODA encoder rejects the parameters/slot. *)
val produce_publication_commitment :
  parameters:Tezos_crypto_zodal.Cryptobox.parameters ->
  padding:char ->
  string ->
  ( Tezos_crypto_zodal.Cryptobox.publication_commitment,
    [> `Fail of string] )
  result
