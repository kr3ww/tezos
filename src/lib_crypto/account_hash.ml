(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Error_monad

type t = Pkh of Signature.public_key_hash | Tzx of Tzx_hash.t

let name = "Account_hash"

let title =
  "An implicit-account identifier: a public key hash (tz1..tz5) or a tzx \
   account hash"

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

include Compare.Make (struct
  type nonrec t = t

  let compare a b =
    match (a, b) with
    | Pkh p1, Pkh p2 -> Signature.Public_key_hash.compare p1 p2
    | Tzx h1, Tzx h2 -> Tzx_hash.compare h1 h2
    | Pkh _, Tzx _ -> -1
    | Tzx _, Pkh _ -> 1
end)

(* Maps an already-decoded {!Base58.data} to an account hash. There is no
   equivalent in {!Signature.Public_key_hash} to delegate to (it only exposes
   string-based decoders such as [of_b58check_opt]), and [Base58.data] is an
   extensible variant that cannot be enumerated, so we must list the registered
   [Public_key_hash.Data] constructors here. This mirrors the same enumeration
   inside {!Signature.Public_key_hash.of_b58check_opt}; a new key algorithm must
   be added to both. *)
let of_b58data : Base58.data -> t option = function
  | Ed25519.Public_key_hash.Data h -> Some (Pkh (Signature.Ed25519 h))
  | Secp256k1.Public_key_hash.Data h -> Some (Pkh (Signature.Secp256k1 h))
  | P256.Public_key_hash.Data h -> Some (Pkh (Signature.P256 h))
  | Bls.Public_key_hash.Data h -> Some (Pkh (Signature.Bls h))
  | Mldsa44.Public_key_hash.Data h -> Some (Pkh (Signature.Mldsa44 h))
  | Tzx_hash.Data h -> Some (Tzx h)
  | _ -> None

(* Reuse [of_b58check_opt] from {!Signature.Public_key_hash} for the pkh
   classes rather than re-decoding through [of_b58data], so the
   string-decoding path is not a second copy of the per-algorithm
   enumeration; only the tzx class is decoded here. *)
let of_b58check_opt s =
  match Signature.Public_key_hash.of_b58check_opt s with
  | Some pkh -> Some (Pkh pkh)
  | None -> (
      match Tzx_hash.of_b58check_opt s with
      | Some h -> Some (Tzx h)
      | None -> None)

let of_b58check s =
  let open Error_monad.Result_syntax in
  match of_b58check_opt s with
  | Some c -> return c
  | None -> tzfail (Invalid_notation s)

let of_b58check_exn s =
  match of_b58check_opt s with
  | Some x -> x
  | None -> Format.kasprintf Stdlib.failwith "Unexpected data (%s)" name

let to_b58check = function
  | Pkh pkh -> Signature.Public_key_hash.to_b58check pkh
  | Tzx h -> Tzx_hash.to_b58check h

let to_short_b58check = function
  | Pkh pkh -> Signature.Public_key_hash.to_short_b58check pkh
  | Tzx h -> Tzx_hash.to_short_b58check h

(* The pkh cases reuse the tags (0..4) of
   {!Signature.Public_key_hash.encoding}'s union, so the binary form of a
   pkh-backed account hash is byte-identical to the bare public key hash
   it wraps; the tzx class extends the union at tag 5. *)
let raw_encoding =
  let open Data_encoding in
  def "account_hash" ~description:title
  @@ union
       [
         case
           (Tag 0)
           Ed25519.Public_key_hash.encoding
           ~title:"Ed25519"
           (function Pkh (Signature.Ed25519 x) -> Some x | _ -> None)
           (function x -> Pkh (Signature.Ed25519 x));
         case
           (Tag 1)
           Secp256k1.Public_key_hash.encoding
           ~title:"Secp256k1"
           (function Pkh (Signature.Secp256k1 x) -> Some x | _ -> None)
           (function x -> Pkh (Signature.Secp256k1 x));
         case
           (Tag 2)
           ~title:"P256"
           P256.Public_key_hash.encoding
           (function Pkh (Signature.P256 x) -> Some x | _ -> None)
           (function x -> Pkh (Signature.P256 x));
         case
           (Tag 3)
           ~title:"Bls"
           Bls.Public_key_hash.encoding
           (function Pkh (Signature.Bls x) -> Some x | _ -> None)
           (function x -> Pkh (Signature.Bls x));
         case
           (Tag 4)
           ~title:"Mldsa44"
           Mldsa44.Public_key_hash.encoding
           (function Pkh (Signature.Mldsa44 x) -> Some x | _ -> None)
           (function x -> Pkh (Signature.Mldsa44 x));
         case
           (Tag 5)
           ~title:"Tzx"
           Tzx_hash.encoding
           (function Tzx x -> Some x | _ -> None)
           (function x -> Tzx x);
       ]

include Helpers.MakeEncoder (struct
  type nonrec t = t

  let name = name

  let title = title

  let raw_encoding = raw_encoding

  let of_b58check = of_b58check

  let of_b58check_opt = of_b58check_opt

  let of_b58check_exn = of_b58check_exn

  let to_b58check = to_b58check

  let to_short_b58check = to_short_b58check
end)

(* Override [MakeEncoder]'s generic rpc_arg name: account hashes appear in
   RPC paths where the argument has always been named "pkh"; keep that
   name to avoid churning RPC descriptions. *)
let rpc_arg =
  Tezos_rpc.Arg.like
    rpc_arg
    ~descr:"An implicit-account identifier (Base58Check-encoded)"
    "pkh"

let hash = Stdlib.Hashtbl.hash

let seeded_hash = Stdlib.Hashtbl.seeded_hash

include Helpers.MakeIterator (struct
  type nonrec t = t

  let hash = hash

  let seeded_hash = seeded_hash

  let compare = compare

  let equal = equal

  let encoding = encoding
end)

let zero = Pkh Signature.Public_key_hash.zero

let is_tz5 = function Pkh (Signature.Mldsa44 _) -> true | _ -> false

let is_tzx = function Tzx _ -> true | Pkh _ -> false

let to_pkh_opt = function Pkh pkh -> Some pkh | Tzx _ -> None

let of_tzx_hash h = Tzx h

let hash_tzx bytes_list = Tzx (Tzx_hash.hash_bytes bytes_list)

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
   lives in [lib_crypto] and cannot depend on the protocol's [Path_encoding].
   The "tzx" arm is exempt from the mirror constraint: tzx accounts post-date
   the move, so no pre-existing data lives under a tzx path. *)
module Path = struct
  module Path_Ed25519 = Make_hex (Ed25519.Public_key_hash)
  module Path_Secp256k1 = Make_hex (Secp256k1.Public_key_hash)
  module Path_P256 = Make_hex (P256.Public_key_hash)
  module Path_Bls = Make_hex (Bls.Public_key_hash)
  module Path_Mldsa44 = Make_hex (Mldsa44.Public_key_hash)
  module Path_Tzx = Make_hex (Tzx_hash)

  let to_path (key : t) l =
    match key with
    | Pkh (Signature.Ed25519 h) -> "ed25519" :: Path_Ed25519.to_path h l
    | Pkh (Signature.Secp256k1 h) -> "secp256k1" :: Path_Secp256k1.to_path h l
    | Pkh (Signature.P256 h) -> "p256" :: Path_P256.to_path h l
    | Pkh (Signature.Bls h) -> "bls" :: Path_Bls.to_path h l
    | Pkh (Signature.Mldsa44 h) -> "mldsa44" :: Path_Mldsa44.to_path h l
    | Tzx h -> "tzx" :: Path_Tzx.to_path h l

  (* The trailing wildcard is unavoidable here: this matches on arbitrary
     [string list] path segments, which cannot be enumerated. A new key
     algorithm therefore needs a new arm added explicitly; unlike [to_path]
     above (a match over the closed account-hash variant), the compiler will
     NOT flag its absence, so it must be remembered by hand. *)
  let of_path : string list -> t option = function
    | "ed25519" :: rest -> (
        match Path_Ed25519.of_path rest with
        | Some pkh -> Some (Pkh (Signature.Ed25519 pkh))
        | None -> None)
    | "secp256k1" :: rest -> (
        match Path_Secp256k1.of_path rest with
        | Some pkh -> Some (Pkh (Signature.Secp256k1 pkh))
        | None -> None)
    | "p256" :: rest -> (
        match Path_P256.of_path rest with
        | Some pkh -> Some (Pkh (Signature.P256 pkh))
        | None -> None)
    | "bls" :: rest -> (
        match Path_Bls.of_path rest with
        | Some pkh -> Some (Pkh (Signature.Bls pkh))
        | None -> None)
    | "mldsa44" :: rest -> (
        match Path_Mldsa44.of_path rest with
        | Some pkh -> Some (Pkh (Signature.Mldsa44 pkh))
        | None -> None)
    | "tzx" :: rest -> (
        match Path_Tzx.of_path rest with Some h -> Some (Tzx h) | None -> None)
    | _ -> None

  let path_length =
    let l1 = Path_Ed25519.path_length
    and l2 = Path_Secp256k1.path_length
    and l3 = Path_P256.path_length
    and l4 = Path_Bls.path_length
    and l5 = Path_Mldsa44.path_length
    and l6 = Path_Tzx.path_length in
    assert (Compare.Int.(l1 = l2 && l2 = l3 && l3 = l4 && l4 = l5 && l5 = l6)) ;
    l1 + 1
end

module Forbidden = struct
  let of_pkh pkh = Pkh pkh

  let to_pkh = function
    | Pkh pkh -> pkh
    | Tzx _ ->
        invalid_arg
          "Account_hash.Forbidden.to_pkh: tzx account hashes have no \
           underlying public key hash"
end
