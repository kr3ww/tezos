(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** On-disk cache of reconstructed XMSS secret keys.

    Reading an XMSS secret key rebuilds its whole Merkle tree, at a cost
    proportional to the slot range: about 0.3 s over 2^15 slots and 9 s over
    2^20. An in-memory cache only helps within one process, so a baker restart
    pays it again for every key before it can sign. The expansion is therefore
    also kept on disk, where it grows as the square root of the range (about
    32 KiB at 2^20) and loads back in under a millisecond.

    The cached blob is never authoritative: the wallet's own key remains the
    only key material that matters, and a blob is used only when it matches
    its digest over the tree and the key's compact form, covers the same slot
    range, and expands to a key carrying the public key the wallet says it
    should. A stale, corrupted or foreign file costs one rebuild and never a
    wrong signature.

    Blobs carry the seed in plaintext, so they are secret key material. They
    are written 0600 in a 0700 directory, like the wallet's own key files. For
    an encrypted wallet key this is weaker than the wallet: the decrypted seed
    ends up on disk, protected only by file permissions. *)

(** [set_directory base_dir] enables the cache under [base_dir], which should be
    the client's base directory, so that cached keys sit next to the wallet
    they derive from. Note that for encrypted keys the cache holds the
    decrypted seed, which the wallet itself never stores unencrypted. Until
    this is called the cache is off. *)
val set_directory : string -> unit

(** [disable ()] turns the cache off again, so every load reconstructs. *)
val disable : unit -> unit

(** [load_xmss ~compact ~expected_public_key ~reconstruct] returns the key whose
    material is [compact], from the cache when a blob is present and expands to
    a key carrying [expected_public_key], and otherwise by calling
    [reconstruct], whose result is then cached. Both arguments come from the
    wallet's own secret key, via
    {!Tezos_crypto.Signature.Xmss.Secret_key.parts_of_bytes_opt}.

    Caching is best effort: an unwritable or unreadable directory only costs a
    rebuild. Errors from [reconstruct] are returned unchanged and not cached. *)
val load_xmss :
  compact:bytes ->
  expected_public_key:Tezos_crypto.Signature.Xmss.Public_key.t ->
  reconstruct:(unit -> Tezos_crypto.Signature.Xmss.Secret_key.t tzresult Lwt.t) ->
  Tezos_crypto.Signature.Xmss.Secret_key.t tzresult Lwt.t
