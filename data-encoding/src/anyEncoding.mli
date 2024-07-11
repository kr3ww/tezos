type t = AnyEncoding : _ Encoding.t -> t [@@ocaml.unboxed]

val pack : _ Encoding.t -> t

module Tbl : Hashtbl.S with type key = t
