(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = Public_key_hash of Signature.Public_key_hash.t

include Compare.Make (struct
  type nonrec t = t

  let compare (Public_key_hash p1) (Public_key_hash p2) =
    Signature.Public_key_hash.compare p1 p2
end)

let in_memory_size =
  let open Cache_memory_helpers in
  function Public_key_hash _ -> h1w +! public_key_hash_in_memory_size

type error += Invalid_implicit_hash_notation of string (* `Permanent *)

let to_b58check = function
  | Public_key_hash pkh -> Signature.Public_key_hash.to_b58check pkh

let pkh_of_b58data : Base58.data -> Signature.public_key_hash option = function
  | Ed25519.Public_key_hash.Data h -> Some (Signature.Ed25519 h)
  | Secp256k1.Public_key_hash.Data h -> Some (Signature.Secp256k1 h)
  | P256.Public_key_hash.Data h -> Some (Signature.P256 h)
  | Bls.Public_key_hash.Data h -> Some (Signature.Bls h)
  | Mldsa44.Public_key_hash.Data h -> Some (Signature.Mldsa44 h)
  | _ -> None

let implicit_hash_of_b58data data =
  match pkh_of_b58data data with
  | Some pkh -> Some (Public_key_hash pkh)
  | None -> None

let of_b58check_gen ~of_b58data s =
  let open Result_syntax in
  match Base58.decode s with
  | Some data -> (
      match of_b58data data with
      | Some c -> return c
      | None -> tzfail (Invalid_implicit_hash_notation s))
  | None -> tzfail (Invalid_implicit_hash_notation s)

let of_b58check = of_b58check_gen ~of_b58data:implicit_hash_of_b58data

let pp ppf = function
  | Public_key_hash pbk -> Signature.Public_key_hash.pp ppf pbk

let pp_short ppf = function
  | Public_key_hash pbk -> Signature.Public_key_hash.pp_short ppf pbk

let pkh_case ~proj ~inj =
  let open Data_encoding in
  case (Tag 0) ~title:"Implicit" Signature.Public_key_hash.encoding proj inj

let cases is_contract to_contract =
  [
    pkh_case
      ~proj:(fun k ->
        match is_contract k with
        | Some (Public_key_hash k) -> Some k
        | _ -> None)
      ~inj:(fun k -> to_contract (Public_key_hash k));
  ]

let encoding_gen ~id_extra ~title_extra ~can_be ~cases ~to_b58check ~of_b58data
    =
  let open Data_encoding in
  def
    ("contract_id" ^ id_extra)
    ~title:("A contract handle" ^ title_extra)
    ~description:
      ("An implicit contract notation as given to an RPC or inside scripts. \
        Can be a base58 " ^ can_be)
  @@ splitted
       ~binary:(union ~tag_size:`Uint8 @@ cases (fun x -> Some x) (fun x -> x))
       ~json:
         (conv
            to_b58check
            (fun s ->
              match of_b58check_gen ~of_b58data s with
              | Ok s -> s
              | Error _ ->
                  Json.cannot_destruct "Invalid contract notation %S." s)
            (string Plain))

let encoding =
  encoding_gen
    ~id_extra:""
    ~title_extra:""
    ~can_be:"implicit contract hash or a base58 originated contract hash."
    ~cases
    ~to_b58check
    ~of_b58data:implicit_hash_of_b58data

let () =
  let open Data_encoding in
  register_error_kind
    `Permanent
    ~id:"contract.invalid_implicit_hash_notation"
    ~title:"Invalid implicit hash notation"
    ~pp:(fun ppf x -> Format.fprintf ppf "Invalid implicit hash notation %S" x)
    ~description:
      "A malformed contract notation was given to an RPC or in a script."
    (obj1 (req "notation" (string Plain)))
    (function Invalid_implicit_hash_notation loc -> Some loc | _ -> None)
    (fun loc -> Invalid_implicit_hash_notation loc)

let rpc_arg =
  let construct = to_b58check in
  let destruct hash =
    Result.map_error (fun _ -> "Cannot parse contract id") (of_b58check hash)
  in
  RPC_arg.make
    ~descr:"A contract identifier encoded in b58check."
    ~name:"contract_id"
    ~construct
    ~destruct
    ()

(** Storage index over implicit addresses. Used by [Storage.Authenticator]
    (see SA-V1's "authenticator at the implicit address" — items 9 + 5 + 4
    in [session-notes/poc-vs-sa-v1-differences.md]) so per-account
    authenticator code and storage can live keyed by the implicit account's
    address rather than via a [pkh -> KT1] indirection. The path is one hex
    segment of the canonical binary encoding of [Implicit_hash.t]. *)
module Index = struct
  type nonrec t = t

  let path_length = 1

  let to_path c l =
    let raw_key = Data_encoding.Binary.to_bytes_exn encoding c in
    let (`Hex key) = Hex.of_bytes raw_key in
    key :: l

  let of_path = function
    | [key] ->
        Option.bind
          (Hex.to_bytes (`Hex key))
          (Data_encoding.Binary.of_bytes_opt encoding)
    | _ -> None

  let rpc_arg = rpc_arg

  let encoding = encoding

  let compare = compare
end

(* Renamed exports. *)

let of_b58data = implicit_hash_of_b58data

let zero = Public_key_hash Signature.Public_key_hash.zero

module Map = struct
  include Map.Make (struct
    type nonrec t = t

    let compare = compare
  end)

  let encoding arg_encoding =
    Data_encoding.conv
      bindings
      (fun l -> List.fold_left (fun m (k, v) -> add k v m) empty l)
      Data_encoding.(list (tup2 encoding arg_encoding))
end

let of_pkh pkh = Public_key_hash pkh

(* FIXME-PA: bridge to [Implicit_account_repr] until [Implicit_hash] is
   unified with it (both are abstract pkh-backed account ids; see the
   account_hash work in !21555). *)
let of_implicit_account air =
  Public_key_hash (Implicit_account_repr.Forbidden.to_pkh air)

let to_implicit_account (Public_key_hash pkh) =
  Implicit_account_repr.Forbidden.of_pkh pkh

let pkh_of_implicit_hash_when_pkh_backed = function Public_key_hash pkh -> pkh
