module type S = sig
  (** Signature for digest hashes, inspired by Digestif. *)

  type t
  (** The type for digest hashes. *)

  val hash : ((string -> unit) -> unit) -> t
  (** Compute a deterministic store key from a sequence of strings. *)

  val short_hash : t -> int
  (** [short_hash h] is a small hash of [h], to be used for instance as the
      `hash` function of an OCaml [Hashtbl]. *)

  val hash_size : int
  (** [hash_size] is the size of hash results, in bytes. *)

  val to_raw_string : t -> string
  (** [to_raw_string t] is the raw sequence of bytes in [t] (of length
      {!hash_size}). *)

  val unsafe_of_raw_string : string -> t
  (** [unsafe_of_raw_string b] is the hash consisting of the raw sequence of
      bytes [b].

      {b Warning}: this function cannot guarantee that the supplied byte string
      is a valid output of the hash process, so should only be used on strings
      that are known to have been built with {!to_raw_string}. *)

  val short_hash_substring : Bigstringaf.t -> off:int -> int
  (** [short_hash_substring t off] computes the short-hash of the raw hash data
      contained in [t] at offset [off]. It has behaviour equivalent to:

      {[
        Bigstringaf.substring t ~off ~len:hash_size
        |> unsafe_of_raw_string
        |> short_hash
      ]}

      but may be more efficient due to not needing to allocate an intermediate
      [string]. *)

  (** {1 Value Types} *)

  val t : t Type.t
  (** [t] is the value type for {!type-t}. *)
end

module Hash : S = struct
  module H = Digestif.BLAKE2B

  type t = H.t

  let t =
    let of_hex s =
      match H.consistent_of_hex s with
      | x -> Ok x
      | exception Invalid_argument e -> Error (`Msg e)
    in
    let pp_hex ppf x = Fmt.string ppf (H.to_hex x) in
    Type.map ~pp:pp_hex ~of_string:of_hex
      Type.(string_of (`Fixed H.digest_size))
      H.of_raw_string H.to_raw_string

  external get_64 : string -> int -> int64 = "%caml_string_get64u"
  external swap64 : int64 -> int64 = "%bswap_int64"

  let get_64_little_endian str idx =
    if Sys.big_endian then swap64 (get_64 str idx) else get_64 str idx

  let hash_size = H.digest_size
  let hash s = H.digesti_string s
  let short_hash c = Int64.to_int (get_64_little_endian (H.to_raw_string c) 0)

  let short_hash_substring bigstring ~off =
    Int64.to_int (Bigstringaf.get_int64_le bigstring off)

  let to_raw_string s = H.to_raw_string s
  let unsafe_of_raw_string s = H.of_raw_string s
end

module type Typed = sig
  include S

  type value

  val hash : value -> t
  (** Compute a deterministic store key from a string. *)

  val short_hash : t -> int
  (** [short_hash h] is a small hash of [h], to be used for instance as the
      `hash` function of an OCaml [Hashtbl]. *)

  val hash_size : int
  (** [hash_size] is the size of hash results, in bytes. *)

  (** {1 Value Types} *)

  val t : t Type.t
  (** [t] is the value type for {!type-t}. *)
end

module Typed (V : Type.S) : Typed = struct
  include Hash

  type value = V.t [@@deriving brassaia ~pre_hash]

  let hash v = Hash.hash (pre_hash_value v)
end

include Hash
