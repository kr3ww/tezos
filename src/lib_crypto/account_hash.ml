(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Error_monad
include Signature.Public_key_hash

type error += Invalid_notation of string (* `Permanent *)

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"account_hash_invalid_notation"
    ~title:"Account hash invalid notation"
    ~description:"Account hash invalid notation"
    ~pp:(fun ppf s -> Format.fprintf ppf "Account hash invalid notation: %s" s)
    (obj1 (req "hash" string))
    (function Invalid_notation s -> Some s | _ -> None)
    (fun s -> Invalid_notation s)

(* Maps an already-decoded {!Base58.data} to a public key hash. There is no
   equivalent in {!Signature.Public_key_hash} to delegate to (it only exposes
   string-based decoders such as [of_b58check_opt]), and [Base58.data] is an
   extensible variant that cannot be enumerated, so we must list the registered
   [Public_key_hash.Data] constructors here. This mirrors the same enumeration
   inside {!Signature.Public_key_hash.of_b58check_opt}; a new key algorithm must
   be added to both. *)
let of_b58data : Base58.data -> Signature.public_key_hash option = function
  | Ed25519.Public_key_hash.Data h -> Some (Signature.Ed25519 h)
  | Secp256k1.Public_key_hash.Data h -> Some (Signature.Secp256k1 h)
  | P256.Public_key_hash.Data h -> Some (Signature.P256 h)
  | Bls.Public_key_hash.Data h -> Some (Signature.Bls h)
  | Mldsa44.Public_key_hash.Data h -> Some (Signature.Mldsa44 h)
  | _ -> None

(* Reuse the inherited [of_b58check_opt] from {!Signature.Public_key_hash}
   rather than re-decoding through [of_b58data], so the string-decoding path is
   not a second copy of the per-algorithm enumeration. *)
let of_b58check s =
  let open Error_monad.Result_syntax in
  match of_b58check_opt s with
  | Some c -> return c
  | None -> tzfail (Invalid_notation s)

let is_tz5 = function
  | (Signature.Mldsa44 _ : Signature.Public_key_hash.t) -> true
  | _ -> false

module Make_hex (H : sig
  type t

  val to_bytes : t -> bytes

  val of_bytes_opt : bytes -> t option
end) =
struct
  let path_length = 1

  let to_path t l =
    let (`Hex key) = Hex.of_bytes (H.to_bytes t) in
    key :: l

  let of_path = function
    | [path] -> Option.bind (Hex.to_bytes (`Hex path)) H.of_bytes_opt
    | _ -> None
end

(* WARNING: the storage path built below (algorithm prefix + hex of the key)
   MUST stay byte-for-byte identical to the [Public_key_hash] module in
   [src/proto_alpha/lib_protocol/storage.ml], which indexes consensus keys.
   That module is the unchanged remnant of the single module that used to index
   both accounts and consensus keys before accounts moved here. The account-keyed
   storages (e.g. [Storage.Delegates], [Pending_denunciations], [Slashed_deposits],
   [Stake.Staking_balance]) keep their subtree names across the upgrade and only
   swap their index module, so migration reads the previous protocol's data in
   place: for the new protocol to find a delegate that the previous one wrote
   under [delegates/<path>], this module must reproduce exactly the [<path>]
   that [storage.ml]'s [Public_key_hash] produces.
   Any change here (new key algorithm, different segmentation, ...) must be
   mirrored there, and vice versa. The two cannot share code because this module
   lives in [lib_crypto] and cannot depend on the protocol's [Path_encoding]. *)
module Path = struct
  module Path_Ed25519 = Make_hex (Ed25519.Public_key_hash)
  module Path_Secp256k1 = Make_hex (Secp256k1.Public_key_hash)
  module Path_P256 = Make_hex (P256.Public_key_hash)
  module Path_Bls = Make_hex (Bls.Public_key_hash)
  module Path_Mldsa44 = Make_hex (Mldsa44.Public_key_hash)

  let to_path (key : t) l =
    match key with
    | Ed25519 h -> "ed25519" :: Path_Ed25519.to_path h l
    | Secp256k1 h -> "secp256k1" :: Path_Secp256k1.to_path h l
    | P256 h -> "p256" :: Path_P256.to_path h l
    | Bls h -> "bls" :: Path_Bls.to_path h l
    | Mldsa44 h -> "mldsa44" :: Path_Mldsa44.to_path h l

  (* The trailing wildcard is unavoidable here: this matches on arbitrary
     [string list] path segments, which cannot be enumerated. A new key
     algorithm therefore needs a new arm added explicitly; unlike [to_path]
     above (a match over the closed public-key-hash variant), the compiler will
     NOT flag its absence, so it must be remembered by hand. *)
  let of_path : string list -> t option = function
    | "ed25519" :: rest -> (
        match Path_Ed25519.of_path rest with
        | Some pkh -> Some (Ed25519 pkh)
        | None -> None)
    | "secp256k1" :: rest -> (
        match Path_Secp256k1.of_path rest with
        | Some pkh -> Some (Secp256k1 pkh)
        | None -> None)
    | "p256" :: rest -> (
        match Path_P256.of_path rest with
        | Some pkh -> Some (P256 pkh)
        | None -> None)
    | "bls" :: rest -> (
        match Path_Bls.of_path rest with
        | Some pkh -> Some (Bls pkh)
        | None -> None)
    | "mldsa44" :: rest -> (
        match Path_Mldsa44.of_path rest with
        | Some pkh -> Some (Mldsa44 pkh)
        | None -> None)
    | _ -> None

  let path_length =
    let l1 = Path_Ed25519.path_length
    and l2 = Path_Secp256k1.path_length
    and l3 = Path_P256.path_length
    and l4 = Path_Bls.path_length
    and l5 = Path_Mldsa44.path_length in
    assert (Compare.Int.(l1 = l2 && l2 = l3 && l3 = l4 && l4 = l5)) ;
    l1 + 1
end

module Forbidden = struct
  let of_pkh x = x

  let to_pkh x = x
end
