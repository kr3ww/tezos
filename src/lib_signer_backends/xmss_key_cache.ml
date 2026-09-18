(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Reconstructing an XMSS secret key from its Base58 form rebuilds the whole
   Merkle tree, at a cost proportional to the slot range: about 0.3 s over 2^15
   slots and 9 s over 2^20. That happens on every load, and an in-memory cache
   only helps within one process, so a baker restart pays it again for every
   key before it can sign.

   The expansion is therefore also cached on disk. It grows as the square root
   of the range (about 32 KiB at 2^20) and loads back in under a millisecond,
   which is the trade this module exists to make.

   The cached blob is NOT authoritative. The wallet's own key stays the only
   key material that matters: the cache supplies the tree, the compact form
   supplies the seed and slot range, and a blob is used only if it matches its
   digest over the tree and that compact form, and the key it expands to has
   the public key the wallet says it should. A stale, corrupted,
   truncated or foreign file therefore costs one rebuild and never a wrong
   signature.

   The blob carries the seed in plaintext, so it is secret key material and is
   written with the same permissions as the wallet's own key files (0600). For
   an encrypted wallet key that is weaker than the wallet: the decrypted seed
   is on disk, protected only by those permissions. *)

let directory : string option ref = ref None

(* Cache files live beside the wallet they derive from. For unencrypted keys
   they hold nothing the wallet does not already hold in clear; for encrypted
   keys they hold the decrypted seed, which the wallet does not.
   Until a directory is set the cache is simply off, which is what a process
   that never configured one should get. *)
let set_directory dir = directory := Some Filename.(concat dir "xmss_keys")

let disable () = directory := None

(* Keyed by a hash of the key material rather than by the material itself: the
   identity has to be exact, and a filename is visible to anyone who can list
   the directory. Both halves go into the hash, so a blob can only ever be found
   for the key it was written for. *)
let file_for ~compact ~public_key =
  Option.map
    (fun dir ->
      let digest =
        Tezos_crypto.Blake2B.hash_bytes
          [
            compact;
            Bytes.of_string
              (Tezos_crypto.Signature.Xmss.Public_key.to_b58check public_key);
          ]
      in
      Filename.concat dir (Tezos_crypto.Blake2B.to_hex digest |> Hex.show))
    !directory

let read_file path =
  try
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () ->
        let len = in_channel_length ic in
        Some (really_input_string ic len |> Bytes.of_string))
  with _ -> None

(* Written through a temporary file and renamed, so a reader normally never
   sees a half-written blob. This is not a guarantee: nothing is fsynced, so a
   power loss can still leave a truncated file, and every writer uses the same
   [path ^ ".tmp"] name, so two processes caching the same key at once can
   truncate each other's temporary file before it is renamed. Either way the
   result is rejected by its digest and costs a rebuild, never a wrong key. *)
let write_file path contents =
  try
    let dir = Filename.dirname path in
    if not (Sys.file_exists dir) then Unix.mkdir dir 0o700 ;
    let tmp = path ^ ".tmp" in
    let oc = open_out_gen [Open_wronly; Open_creat; Open_trunc] 0o600 tmp in
    Fun.protect
      ~finally:(fun () -> close_out_noerr oc)
      (fun () -> output_bytes oc contents) ;
    Sys.rename tmp path
  with _ ->
    (* Caching is best effort: a failure here costs a rebuild, but it can
       leave the temporary file behind, and that file holds the seed. *)
    ()

(* [compact] and [expected_public_key] are the two halves of the wallet's own
   secret key, which stay authoritative: the cache only ever supplies the tree.
   [reconstruct] rebuilds it the slow way and is called only on a miss. *)
let load_xmss ~compact ~expected_public_key ~reconstruct =
  let open Lwt_syntax in
  let path = file_for ~compact ~public_key:expected_public_key in
  let cached =
    let open Option_syntax in
    let* path in
    let* expanded = read_file path in
    Tezos_crypto.Signature.Xmss.Secret_key.of_expanded_bytes
      ~compact
      ~expected_public_key
      expanded
  in
  match cached with
  | Some sk -> return_ok sk
  | None ->
      let* sk = reconstruct () in
      (match (sk, path) with
      | Ok sk, Some path ->
          write_file
            path
            (Tezos_crypto.Signature.Xmss.Secret_key.to_expanded_bytes sk)
      | _ -> ()) ;
      return sk
