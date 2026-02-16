(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t =
  | Public_key_hash of Signature.Public_key_hash.t
  | Saucisse of Saucisse_hash.t

(* Base58 data is only a has, the prefix only exists in the encoding. It's all a ruse.
   Since both hashes have the same length, saucisse hash is compatible with the
   pkh. This allows aliasing of tz1-5 into tzx *)
let pkh_may_equal_saucisse pkh s =
  match pkh with
  | (Signature.Ed25519 pkh : Signature.Public_key_hash.t) ->
      Bytes.equal
        (Ed25519.Public_key_hash.to_bytes pkh)
        (Saucisse_hash.to_bytes s)
  | Signature.Secp256k1 pkh ->
      Bytes.equal
        (Secp256k1.Public_key_hash.to_bytes pkh)
        (Saucisse_hash.to_bytes s)
  | Signature.P256 pkh ->
      Bytes.equal (P256.Public_key_hash.to_bytes pkh) (Saucisse_hash.to_bytes s)
  | Signature.Bls pkh ->
      Bytes.equal (Bls.Public_key_hash.to_bytes pkh) (Saucisse_hash.to_bytes s)
  | Signature.Mldsa44 pkh ->
      Bytes.equal
        (Mldsa44.Public_key_hash.to_bytes pkh)
        (Saucisse_hash.to_bytes s)

include Compare.Make (struct
  type nonrec t = t

  let compare l1 l2 =
    match (l1, l2) with
    | Public_key_hash p1, Public_key_hash p2 ->
        Signature.Public_key_hash.compare p1 p2
    | Saucisse s1, Saucisse s2 -> Saucisse_hash.compare s1 s2
    | Public_key_hash pkh, Saucisse s ->
        if pkh_may_equal_saucisse pkh s then 0 else -1
    | Saucisse s, Public_key_hash pkh ->
        if pkh_may_equal_saucisse pkh s then 0 else 1
end)

let in_memory_size =
  let open Cache_memory_helpers in
  function
  | Public_key_hash _ -> h1w +! public_key_hash_in_memory_size
  | Saucisse _ -> h1w +! blake2b_hash_size

type error += Invalid_implicit_hash_notation of string (* `Permanent *)

let to_b58check = function
  | Public_key_hash pkh -> Signature.Public_key_hash.to_b58check pkh
  | Saucisse s -> Saucisse_hash.to_b58check s

let pkh_of_b58data : Base58.data -> Signature.public_key_hash option = function
  | Ed25519.Public_key_hash.Data h -> Some (Signature.Ed25519 h)
  | Secp256k1.Public_key_hash.Data h -> Some (Signature.Secp256k1 h)
  | P256.Public_key_hash.Data h -> Some (Signature.P256 h)
  | Bls.Public_key_hash.Data h -> Some (Signature.Bls h)
  | Mldsa44.Public_key_hash.Data h -> Some (Signature.Mldsa44 h)
  | _ -> None

let saucisse_of_b58data = function Saucisse_hash.Data h -> Some h | _ -> None

let implicit_hash_of_b58data data =
  match pkh_of_b58data data with
  | Some pkh -> Some (Public_key_hash pkh)
  | None -> (
      match saucisse_of_b58data data with
      | Some pkh -> Some (Saucisse pkh)
      | None -> None)

let of_b58check_gen ~of_b58data s =
  let open Result_syntax in
  match Base58.decode s with
  | Some data -> (
      match of_b58data data with
      | Some c -> return c
      | None -> tzfail (Invalid_implicit_hash_notation s))
  | None -> tzfail (Invalid_implicit_hash_notation s)

let of_b58check = of_b58check_gen ~of_b58data:implicit_hash_of_b58data

let of_b58check_opt x =
  match of_b58check x with Ok r -> Some r | Error _ -> None

let pp ppf = function
  | Public_key_hash pbk -> Signature.Public_key_hash.pp ppf pbk
  | Saucisse s -> Saucisse_hash.pp ppf s

let pp_short ppf = function
  | Public_key_hash pbk -> Signature.Public_key_hash.pp_short ppf pbk
  | Saucisse s -> Saucisse_hash.pp_short ppf s

let pkh_case ~proj ~inj =
  let open Data_encoding in
  case (Tag 0) ~title:"Implicit" Signature.Public_key_hash.encoding proj inj

let saucisse_case ~proj ~inj =
  let open Data_encoding in
  case
    (Tag 2)
    (Fixed.add_padding Saucisse_hash.encoding 1)
    ~title:"Saucisse"
    proj
    inj

let cases is_contract to_contract =
  [
    pkh_case
      ~proj:(fun k ->
        match is_contract k with
        | Some (Public_key_hash k) -> Some k
        | _ -> None)
      ~inj:(fun k -> to_contract (Public_key_hash k));
    saucisse_case
      ~proj:(fun k ->
        match is_contract k with Some (Saucisse k) -> Some k | _ -> None)
      ~inj:(fun k -> to_contract (Saucisse k));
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

(* let implicit_encoding =
  encoding_gen
    ~id_extra:".implicit"
    ~title_extra:" -- implicit account"
    ~can_be:"implicit contract hash."
    ~cases:(fun proj inj -> [pkh_case ~proj ~inj])
    ~to_b58check:Signature.Public_key_hash.to_b58check
    ~of_b58data:pkh_of_b58data

let saucisse_encoding =
  encoding_gen
    ~id_extra:".saucisse"
    ~title_extra:" -- saucisse account"
    ~can_be:"saucisse contract hash."
    ~cases:(fun proj inj -> [saucisse_case ~proj ~inj])
    ~to_b58check:Saucisse_hash.to_b58check
    ~of_b58data:saucisse_of_b58data
 *)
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

let get_bls_pkh_opt = function
  | Public_key_hash (Bls pkh) -> Some pkh
  | _ -> None

let is_tz5 = function Public_key_hash (Mldsa44 _) -> true | _ -> false

module Set = struct
  include Set.Make (struct
    type nonrec t = t

    let compare = compare
  end)

  let encoding =
    Data_encoding.conv
      elements
      (fun l -> List.fold_left (fun m x -> add x m) empty l)
      Data_encoding.(list encoding)
end

module Internal_for_tests = struct
  let to_pkh = function
    | Public_key_hash pkh -> pkh
    | Saucisse sh -> (
        let b = Saucisse_hash.to_bytes sh in
        let p1 =
          Option.map
            (fun x -> (Signature.Ed25519 x : Signature.public_key_hash))
            (Ed25519.Public_key_hash.of_bytes_opt b)
        in
        let p2 =
          Option.map
            (fun x -> (Signature.Secp256k1 x : Signature.public_key_hash))
            (Secp256k1.Public_key_hash.of_bytes_opt b)
        in
        let p3 =
          Option.map
            (fun x -> (Signature.P256 x : Signature.public_key_hash))
            (P256.Public_key_hash.of_bytes_opt b)
        in
        let p4 =
          Option.map
            (fun x -> (Signature.Bls x : Signature.public_key_hash))
            (Bls.Public_key_hash.of_bytes_opt b)
        in
        let p5 =
          Option.map
            (fun x -> (Signature.Mldsa44 x : Signature.public_key_hash))
            (Mldsa44.Public_key_hash.of_bytes_opt b)
        in
        match (p1, p2, p3, p4, p5) with
        | Some p, _, _, _, _
        | _, Some p, _, _, _
        | _, _, Some p, _, _
        | _, _, _, Some p, _
        | _, _, _, _, Some p ->
            p
        | _, _, _, _, _ -> assert false)
end
