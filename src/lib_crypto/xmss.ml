(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Error_monad
module Leanvm = Octez_leanvm.Leanvm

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
  type t = Leanvm.public_key

  let name = "XMSS.Public_key"

  let title = "XMSS public key"

  let key_size = Leanvm.public_key_size

  (* XMSS public keys are fixed-size, but the signature interface
     ([S.SIGNATURE_PUBLIC_KEY]) requires [size] to take the key as argument. *)
  let size (_ : t) = key_size

  let to_bytes = Leanvm.public_key_to_bytes

  let to_string s = Bytes.to_string (to_bytes s)

  let of_bytes_opt = Leanvm.public_key_from_bytes_opt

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

  let () = Base58.check_encoded_prefix b58check_encoding "xmpk" 54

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
  type t = Leanvm.secret_key * Leanvm.public_key

  let name = "XMSS.Secret_key"

  let title = "An XMSS secret key"

  let secret_key_size = Leanvm.secret_key_size

  let public_key_size = Leanvm.public_key_size

  let size = secret_key_size + public_key_size

  let to_bytes (sk, pk) =
    Bytes.cat (Leanvm.secret_key_to_bytes sk) (Leanvm.public_key_to_bytes pk)

  let to_string s = Bytes.to_string (to_bytes s)

  let of_bytes_opt bytes =
    if Bytes.length bytes <> size then None
    else
      let open Option_syntax in
      let* sk =
        Leanvm.secret_key_from_bytes_opt (Bytes.sub bytes 0 secret_key_size)
      in
      let* pk =
        Leanvm.public_key_from_bytes_opt
          (Bytes.sub bytes secret_key_size public_key_size)
      in
      Some (sk, pk)

  let of_string_opt s = of_bytes_opt (Bytes.of_string s)

  let to_public_key (_sk, pk) = pk

  (* leanVM serialises the secret key as:
       seed || 4-byte slot_start (LE) || 4-byte slot_end (LE)
     with the seed [Leanvm.seed_size] long. Expose the slots so callers
     can perform slot-exhaustion checks. *)
  let slot_start (sk, _pk) =
    Bytes.get_int32_le (Leanvm.secret_key_to_bytes sk) Leanvm.seed_size

  let slot_end (sk, _pk) =
    Bytes.get_int32_le (Leanvm.secret_key_to_bytes sk) (Leanvm.seed_size + 4)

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

  let () = Base58.check_encoded_prefix b58check_encoding "xmsk" 108

  (* Reading a secret key normally reruns key generation, which over a wide
     slot range is the multi-second cost the caches exist to avoid. These read
     the two halves of the serialised form without rebuilding: it is
     [Leanvm.secret_key_size] compact bytes (seed and slot range) then
     the public key. *)
  let parts_of_bytes_opt bytes =
    let open Option_syntax in
    if Bytes.length bytes <> size then None
    else
      let compact = Bytes.sub bytes 0 Leanvm.secret_key_size in
      let* pk =
        Leanvm.public_key_from_bytes_opt
          (Bytes.sub bytes Leanvm.secret_key_size Leanvm.public_key_size)
      in
      return (compact, pk)

  (* The same, off a Base58 key: strip the prefix that [b58check_encoding]
     registered and read the payload behind it. *)
  let parts_of_b58check_opt b58 =
    let open Option_syntax in
    let* raw = Base58.safe_decode b58 in
    let prefix = Base58.prefix b58check_encoding in
    let plen = String.length prefix in
    if
      String.length raw = plen + size
      && String.equal (String.sub raw 0 plen) prefix
    then parts_of_bytes_opt (Bytes.of_string (String.sub raw plen size))
    else None

  (* The reconstruction, cached on disk by the signer backends. It is not a
     transport format: a reader must check it and fall back to rebuilding,
     which [of_expanded_bytes] enforces itself.

     Comparing the public key only covers the tree's root and the public
     parameter: a blob altered anywhere below the root (or in its seed) would
     still pass, and every signature made with it would fail. The blob is
     therefore prefixed with a digest of the compact key and the serialised
     tree, which also ties the tree to the seed it was built from. It needs no
     key: anyone able to write the blob can already read the seed in it. *)
  let expanded_digest ~compact payload =
    Blake2B.to_bytes (Blake2B.hash_bytes [compact; payload])

  let to_expanded_bytes (sk, _pk) =
    let payload = Leanvm.secret_key_to_expanded_bytes sk in
    Bytes.cat
      (expanded_digest ~compact:(Leanvm.secret_key_to_bytes sk) payload)
      payload

  let of_expanded_bytes ~compact ~expected_public_key blob =
    let open Option_syntax in
    let len = Bytes.length blob in
    let* expanded =
      if len < Blake2B.size then None
      else
        let digest = Bytes.sub blob 0 Blake2B.size in
        let payload = Bytes.sub blob Blake2B.size (len - Blake2B.size) in
        if Bytes.equal digest (expanded_digest ~compact payload) then
          Some payload
        else None
    in
    match Leanvm.secret_key_of_expanded_bytes ~compact ~expanded with
    | Error _ -> None
    | Ok sk ->
        let pk = Leanvm.secret_key_to_public_key sk in
        if
          Bytes.equal
            (Leanvm.public_key_to_bytes pk)
            (Leanvm.public_key_to_bytes expected_public_key)
        then Some (sk, pk)
        else None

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

(* Signature: a serialised leanvm XMSS signature. The signing slot
   is embedded in the signature by the library, so it is not stored
   separately here. *)
type t = Bytes.t

type watermark = Bytes.t

let name = "XMSS"

let title = "An XMSS signature"

let size = Leanvm.signature_size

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

let () = Base58.check_encoded_prefix b58check_encoding "xmsig" 1667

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

(* XMSS signs a fixed 32-byte input, so the message is Blake2B-hashed (with an
   optional watermark prefix) before being handed to leanVM. The very
   same hashing must be applied by aggregation and aggregate verification, or
   proofs produced by [sign] would not verify. *)
let hash_message ?watermark msg =
  Blake2B.to_bytes @@ Blake2B.hash_bytes
  @@ match watermark with None -> [msg] | Some prefix -> [prefix; msg]

let sign_result ~slot ?watermark (sk, _pk) msg =
  let msg = hash_message ?watermark msg in
  match Leanvm.sign ~slot sk msg with
  | Ok raw_sig -> Ok (Leanvm.signature_to_bytes raw_sig)
  | Error _ as err -> err

let sign ~slot ?watermark sk msg =
  match sign_result ~slot ?watermark sk msg with
  | Ok signature -> signature
  | Error err -> Stdlib.failwith err

let check ?watermark pk sig_bytes msg =
  let msg = hash_message ?watermark msg in
  if Bytes.length sig_bytes <> size then false
  else
    match Leanvm.signature_from_bytes_opt sig_bytes with
    | Some s -> Leanvm.verify_b pk msg s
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
        if seedlen < Leanvm.seed_size then
          invalid_arg
            (Printf.sprintf
               "Xmss.generate_key: seed must be at least %d bytes long (got %d)"
               Leanvm.seed_size
               seedlen)
        else Bytes.sub seed 0 Leanvm.seed_size
    | None -> Rand.generate Leanvm.seed_size
  in
  match Leanvm.generate_key_pair ~seed ~slot_start ~slot_end with
  | Ok (sk, pk) -> (Public_key.hash pk, pk, (sk, pk))
  | Error err -> Stdlib.failwith err

let deterministic_nonce (sk, _pk) msg =
  let key = Leanvm.secret_key_to_bytes sk in
  Hacl.Hash.SHA256.HMAC.digest ~key ~msg

let deterministic_nonce_hash sk msg =
  Blake2B.to_bytes (Blake2B.hash_bytes [deterministic_nonce sk msg])

include (Compare.Bytes : Compare.S with type t := t)

(* === XMSS Aggregate Signature Scheme === *)

(* WHIR rate of the recursive aggregation, fixed here: smaller means a larger
   proof and faster proving. *)
let aggregate_log_inv_rate = 2

let setup_prover = Leanvm.setup_prover

let setup_verifier = Leanvm.setup_verifier

module Aggregated_proof = struct
  (* A recursive zkVM proof attesting that every signer produced a valid XMSS
     signature on its own message at its own slot. Variable length, so —
     unlike public keys and signatures — it carries no fixed-size base58
     encoding, only a data-encoding for protocol use. *)
  type t = Leanvm.aggregated_proof

  let name = "XMSS.Aggregated_proof"

  let title = "An XMSS aggregated proof"

  let to_bytes = Leanvm.aggregated_proof_to_bytes

  let of_bytes_opt = Leanvm.aggregated_proof_from_bytes_opt

  let of_bytes_exn b =
    match of_bytes_opt b with
    | Some p -> p
    | None -> Format.kasprintf Stdlib.invalid_arg "%s.of_bytes_exn" name

  let encoding =
    let open Data_encoding in
    def name ~title @@ conv to_bytes of_bytes_exn Variable.bytes

  include Compare.Make (struct
    type nonrec t = t

    let compare a b = Bytes.compare (to_bytes a) (to_bytes b)
  end)

  let pp ppf t = Format.fprintf ppf "%a" Hex.pp (Hex.of_bytes (to_bytes t))
end

(* Build the [(public_key, message, signature)] list leanVM expects.
   Each per-signer message is Blake2B-hashed exactly as [sign] does — the
   signer's slot is already embedded in its signature. Returns [None] if any
   signature is malformed. *)
let raw_of_pk_sig_msg_list ?watermark pk_sig_msg_list =
  List.map_e
    (fun (pk, sig_bytes, msg) ->
      match Leanvm.signature_from_bytes_opt sig_bytes with
      | None -> Error ()
      | Some s -> Ok (pk, hash_message ?watermark msg, s))
    pk_sig_msg_list
  |> Result.to_option

(* The canonical order an aggregate publishes its claims in: strictly sorted
   and deduplicated on the whole (key, message) pair. The proof sorts on the
   key's bytes and then the message's, so the order is reproducible from the
   bytes alone. *)
let canonical_claims pairs =
  List.sort_uniq
    (fun (pk_a, msg_a) (pk_b, msg_b) ->
      let c = Public_key.compare pk_a pk_b in
      if Compare.Int.(c <> 0) then c else Bytes.compare msg_a msg_b)
    pairs

let aggregate ?watermark ?(children = []) pk_sig_msg_list =
  (* An empty aggregate attests to no signer and is never a useful proof, so
     reject it up front rather than handing leanVM a degenerate zero-signer
     batch. With [children], the fresh-signer list may be empty as long as some
     child proof is folded in. *)
  match (pk_sig_msg_list, children) with
  | [], [] -> None
  | _ -> (
      match raw_of_pk_sig_msg_list ?watermark pk_sig_msg_list with
      | None -> None
      | Some raw ->
          (* A child proof carries the claims it covers, so it is folded in as
             itself: nothing has to be supplied alongside it, and nothing has to
             be reordered to match it. *)
          Leanvm.setup_prover () ;
          Leanvm.aggregate_opt
            ~children
            ~raw
            ~log_inv_rate:aggregate_log_inv_rate)

let verify_aggregate ?watermark pubkeys_msgs proof =
  (* An empty signer set is never a meaningful attestation: reject it at the
     boundary rather than relying on the proof having been built over zero
     signers. *)
  match pubkeys_msgs with
  | [] -> false
  | _ :: _ ->
      (* Hash each message as [sign] does, then compare against the claims the
         proof itself publishes. The proof does not take a signer set as
         input: it carries one, so verification is "this proof is valid" plus
         "its claims are the ones I expected". Comparing the whole list, rather
         than checking inclusion, is what stops a caller being shown a proof
         over a different set and counting phantom signers. *)
      let expected =
        List.map
          (fun (pk, msg) -> (pk, hash_message ?watermark msg))
          pubkeys_msgs
        |> canonical_claims
      in
      (* [canonical_claims] only ever shrinks, by collapsing exact duplicates.
         A length change therefore means [pubkeys_msgs] was not the
         duplicate-free signer set the proof commits to. *)
      if Compare.List_lengths.(expected <> pubkeys_msgs) then false
      else
        (* Compare the claims first: they are read from the parsed proof at no
           cost, while verifying the proof is expensive. A proof over other
           signers or messages, such as a real aggregate replayed under a
           different branch, is then rejected without being verified. *)
        let claimed = Leanvm.claims proof in
        Compare.List_lengths.(claimed = expected)
        && List.for_all2
             ~when_different_lengths:()
             (fun (pk_a, msg_a) (pk_b, msg_b) ->
               Public_key.equal pk_a pk_b && Bytes.equal msg_a msg_b)
             claimed
             expected
           |> Result.value ~default:false
        &&
        (Leanvm.setup_verifier () ;
         Leanvm.verify_aggregate_b proof)
