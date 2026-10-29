(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Trap predicate for the ZODA DAL — the post-quantum counterpart of
    {!Tezos_crypto_dal.Trap}.

    A baker abstains from attesting a dimension (rows or columns) of a slot if
    any line it holds in that dimension is a "trap" for it. The hashing domain
    — [Blake2B(pkh . data)] compared against [traps_fraction * 2 ^ |hash|] — is
    {b identical} to the KZG [share_is_trap] and {b must} stay byte-for-byte
    identical to the protocol-side denunciation check, otherwise a baker would
    abstain on a trap the protocol does not recognise (or, worse, be slashed for
    a trap it could not see). The shared vectors in [test/test_trap.ml] pin this
    contract. *)

(** [bytes_is_trap pkh data ~traps_fraction] computes [Blake2B(pkh . data)]
    (the dot is concatenation) and returns whether that hash, read as a
    big-endian natural, is [<= traps_fraction * 2 ^ |hash|].

    This is the low-level, encoding-agnostic core shared between the node-side
    abstention decision and the on-chain denunciation check.

    Returns [Error] only when encoding [pkh] fails. Assumes [traps_fraction] is
    a rational in [0, 1]. *)
val bytes_is_trap :
  Tezos_crypto.Signature.Public_key_hash.t ->
  bytes ->
  traps_fraction:Q.t ->
  (bool, Data_encoding.Binary.write_error) result

(** [line_preimage ~commitment line] is the canonical byte string the trap
    predicate hashes for [line] of the slot committed by [commitment]: the
    commitment's [row_root] then [col_root] (32 bytes each), the position tag
    [kind] (1 byte, [Row = 0] / [Col = 1]), then [index] (4 bytes, little-endian
    int32), then the data [cells].

    Binding the position is required: distinct line indices can carry identical
    [cells] (every row of an all-zero slot, or the zero-padding rows of any
    non-full slot, since RS encoding fixes zero), and hashing [cells] alone
    would make their trap draws perfectly correlated — breaking the per-line
    independence the trap-rate analysis assumes. Binding the commitment is
    required for the same reason across slots: the same position carries the
    same [cells] in every slot with the same padding, so without it a delegate
    drawing a trap on such a line would draw it in every slot, and could
    compute it without downloading the line. Keeping [cells] in the preimage
    keeps trap-ness unpredictable before the line is downloaded. The
    protocol-side denunciation check must reproduce this exact layout. *)
val line_preimage : commitment:Cryptobox.commitment -> Cryptobox.line -> bytes

(** [line_is_trap pkh ~commitment line ~traps_fraction] is
    [bytes_is_trap pkh (line_preimage ~commitment line) ~traps_fraction]. With
    the symmetric committee assignment a delegate holds row [i] and column [i]
    for the same [i]; these are independent draws (different positions,
    generally different cells). *)
val line_is_trap :
  Tezos_crypto.Signature.Public_key_hash.t ->
  commitment:Cryptobox.commitment ->
  Cryptobox.line ->
  traps_fraction:Q.t ->
  (bool, Data_encoding.Binary.write_error) result
