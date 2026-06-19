(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Error_monad
module Lean_multisig = Octez_lean_multisig.Lean_multisig

module Public_key_hash = struct
  include
    Blake2B.Make
      (Base58)
      (struct
        let name = "XMSS.Public_key_hash"

        let title = "An XMSS public key hash"

        let b58check_prefix = Base58.Prefix.xmss_public_key_hash

        let size = Some 20
      end)

  module Logging = struct
    let tag = Tag.def ~doc:title name pp
  end
end

let () = Base58.check_encoded_prefix Public_key_hash.b58check_encoding "tz6" 36

module Public_key = struct
  type t = Lean_multisig.public_key

  let name = "XMSS.Public_key"

  let title = "XMSS public key"

  let key_size = Lean_multisig.public_key_size

  (* XMSS public keys are fixed-size, but the signature interface
     ([S.SIGNATURE_PUBLIC_KEY]) requires [size] to take the key as argument. *)
  let size (_ : t) = key_size

  let to_bytes = Lean_multisig.public_key_to_bytes

  let to_string s = Bytes.to_string (to_bytes s)

  let of_bytes_opt = Lean_multisig.public_key_from_bytes_opt

  let of_string_opt s = of_bytes_opt (Bytes.of_string s)

  let of_bytes_without_validation = of_bytes_opt

  type Base58.data += Data of t

  let b58check_encoding =
    Base58.register_encoding
      ~prefix:Base58.Prefix.xmss_public_key
      ~length:key_size
      ~to_raw:to_string
      ~of_raw:of_string_opt
      ~wrap:(fun x -> Data x)

  let () = Base58.check_encoded_prefix b58check_encoding "xmpk" 52

  let hash v = Public_key_hash.hash_bytes [to_bytes v]

  include Compare.Make (struct
    type nonrec t = t

    let compare a b = Bytes.compare (to_bytes a) (to_bytes b)
  end)

  include Helpers.MakeRaw (struct
    type nonrec t = t

    let name = name

    let of_bytes_opt = of_bytes_opt

    let of_string_opt = of_string_opt

    let to_string = to_string
  end)

  include Helpers.MakeB58 (struct
    type nonrec t = t

    let name = name

    let b58check_encoding = b58check_encoding
  end)

  include Helpers.MakeEncoder (struct
    type nonrec t = t

    let name = name

    let title = title

    let raw_encoding =
      let open Data_encoding in
      conv to_bytes of_bytes_exn (Fixed.bytes key_size)

    let of_b58check = of_b58check

    let of_b58check_opt = of_b58check_opt

    let of_b58check_exn = of_b58check_exn

    let to_b58check = to_b58check

    let to_short_b58check = to_short_b58check
  end)

  let pp ppf t = Format.fprintf ppf "%s" (to_b58check t)
end

module Secret_key = struct
  (* Store both sk and pk so to_public_key is O(1), same approach as ML-DSA-44. *)
  type t = Lean_multisig.secret_key * Lean_multisig.public_key

  let name = "XMSS.Secret_key"

  let title = "An XMSS secret key"

  let secret_key_size = Lean_multisig.secret_key_size

  let public_key_size = Lean_multisig.public_key_size

  let size = secret_key_size + public_key_size

  let to_bytes (sk, pk) =
    Bytes.cat
      (Lean_multisig.secret_key_to_bytes sk)
      (Lean_multisig.public_key_to_bytes pk)

  let to_string s = Bytes.to_string (to_bytes s)

  let of_bytes_opt bytes =
    if Bytes.length bytes <> size then None
    else
      let open Option_syntax in
      let* sk =
        Lean_multisig.secret_key_from_bytes_opt
          (Bytes.sub bytes 0 secret_key_size)
      in
      let* pk =
        Lean_multisig.public_key_from_bytes_opt
          (Bytes.sub bytes secret_key_size public_key_size)
      in
      Some (sk, pk)

  let of_string_opt s = of_bytes_opt (Bytes.of_string s)

  let to_public_key (_sk, pk) = pk

  (* lean_multisig serialises the secret key as:
       20-byte seed || 4-byte slot_start (LE) || 4-byte slot_end (LE)
     Expose these so callers can perform slot-exhaustion checks. *)
  let slot_start (sk, _pk) =
    Bytes.get_int32_le (Lean_multisig.secret_key_to_bytes sk) 20

  let slot_end (sk, _pk) =
    Bytes.get_int32_le (Lean_multisig.secret_key_to_bytes sk) 24

  type Base58.data += Data of t

  let b58check_encoding =
    Base58.register_encoding
      ~prefix:Base58.Prefix.xmss_secret_key
      ~length:size
      ~to_raw:to_string
      ~of_raw:of_string_opt
      ~wrap:(fun sk -> Data sk)

  let of_b58check_opt s = Base58.simple_decode b58check_encoding s

  let of_b58check_exn s =
    match of_b58check_opt s with
    | Some x -> x
    | None -> Format.kasprintf Stdlib.failwith "Unexpected data (%s)" name

  let of_b58check s =
    match of_b58check_opt s with
    | Some x -> Ok x
    | None ->
        error_with "Failed to read a b58check_encoding data (%s): %S" name s

  let to_b58check s = Base58.simple_encode b58check_encoding s

  let to_short_b58check s =
    String.sub
      (to_b58check s)
      0
      (10 + String.length (Base58.prefix b58check_encoding))

  let () = Base58.check_encoded_prefix b58check_encoding "xmsk" 91

  include Compare.Make (struct
    type nonrec t = t

    let compare a b = Bytes.compare (to_bytes a) (to_bytes b)
  end)

  include Helpers.MakeRaw (struct
    type nonrec t = t

    let name = name

    let of_bytes_opt = of_bytes_opt

    let of_string_opt = of_string_opt

    let to_string = to_string
  end)

  include Helpers.MakeEncoder (struct
    type nonrec t = t

    let name = name

    let title = title

    let raw_encoding =
      let open Data_encoding in
      conv to_bytes of_bytes_exn (Fixed.bytes size)

    let of_b58check = of_b58check

    let of_b58check_opt = of_b58check_opt

    let of_b58check_exn = of_b58check_exn

    let to_b58check = to_b58check

    let to_short_b58check = to_short_b58check
  end)

  let pp ppf t = Format.fprintf ppf "%s" (to_b58check t)
end

(* Signature: a serialised lean_multisig XMSS signature. The signing slot
   is embedded in the signature by the library, so it is not stored
   separately here. *)
type t = Bytes.t

type watermark = Bytes.t

let name = "XMSS"

let title = "An XMSS signature"

let size = Lean_multisig.signature_size

let to_bytes s = Bytes.copy s

let to_string s = Bytes.to_string (to_bytes s)

let of_bytes_opt s = if Bytes.length s = size then Some s else None

let of_string_opt s = of_bytes_opt (Bytes.of_string s)

type Base58.data += Data of t

let b58check_encoding =
  Base58.register_encoding
    ~prefix:Base58.Prefix.xmss_signature
    ~length:size
    ~to_raw:to_string
    ~of_raw:of_string_opt
    ~wrap:(fun x -> Data x)

let () = Base58.check_encoded_prefix b58check_encoding "xmsig" 3192

include Helpers.MakeRaw (struct
  type nonrec t = t

  let name = name

  let of_bytes_opt = of_bytes_opt

  let of_string_opt = of_string_opt

  let to_string = to_string
end)

include Helpers.MakeB58 (struct
  type nonrec t = t

  let name = name

  let b58check_encoding = b58check_encoding
end)

include Helpers.MakeEncoder (struct
  type nonrec t = t

  let name = name

  let title = title

  let raw_encoding =
    let open Data_encoding in
    conv to_bytes of_bytes_exn (Fixed.bytes size)

  let of_b58check = of_b58check

  let of_b58check_opt = of_b58check_opt

  let of_b58check_exn = of_b58check_exn

  let to_b58check = to_b58check

  let to_short_b58check = to_short_b58check
end)

let pp ppf t = Format.fprintf ppf "%s" (to_b58check t)

let zero = Bytes.make size '\000'

let sign ~slot ?watermark (sk, _pk) msg =
  let msg =
    Blake2B.to_bytes @@ Blake2B.hash_bytes
    @@ match watermark with None -> [msg] | Some prefix -> [prefix; msg]
  in
  match Lean_multisig.sign ~slot sk msg with
  | Ok raw_sig -> Lean_multisig.signature_to_bytes raw_sig
  | Error err -> Stdlib.failwith err

let check ?watermark pk sig_bytes msg =
  let msg =
    Blake2B.to_bytes @@ Blake2B.hash_bytes
    @@ match watermark with None -> [msg] | Some prefix -> [prefix; msg]
  in
  if Bytes.length sig_bytes <> size then false
  else
    match Lean_multisig.signature_from_bytes_opt sig_bytes with
    | Some s -> Lean_multisig.verify_b pk msg s
    | None -> false

let generate_key ?seed ~slot_start ~slot_end () =
  let seed =
    match seed with
    | Some seed ->
        (* The unified [Signature.generate_key] feeds every algorithm the same
           32-byte seed, but XMSS keys are derived from a [seed_size]-byte seed.
           Mirror the other algorithms (e.g. Ed25519) by requiring at least
           [seed_size] bytes and using the leading [seed_size] of them. *)
        let seedlen = Bytes.length seed in
        if seedlen < Lean_multisig.seed_size then
          invalid_arg
            (Printf.sprintf
               "Xmss.generate_key: seed must be at least %d bytes long (got %d)"
               Lean_multisig.seed_size
               seedlen)
        else Bytes.sub seed 0 Lean_multisig.seed_size
    | None -> Rand.generate Lean_multisig.seed_size
  in
  match Lean_multisig.generate_key_pair ~seed ~slot_start ~slot_end with
  | Ok (sk, pk) -> (Public_key.hash pk, pk, (sk, pk))
  | Error err -> Stdlib.failwith err

let deterministic_nonce (sk, _pk) msg =
  let key = Lean_multisig.secret_key_to_bytes sk in
  Hacl.Hash.SHA256.HMAC.digest ~key ~msg

let deterministic_nonce_hash sk msg =
  Blake2B.to_bytes (Blake2B.hash_bytes [deterministic_nonce sk msg])

include (Compare.Bytes : Compare.S with type t := t)
