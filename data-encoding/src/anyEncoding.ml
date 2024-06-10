module T = struct
  type t = AnyEncoding : _ Encoding.t -> t [@@unboxed]

  let hash = Hashtbl.hash

  (* We rely on [AnyEncoding] to be unboxed so that we can preserve
     physical equality. We can't use structural equality because
     encoding contain closures. *)
  let equal a b = a == b

  let pack x = AnyEncoding x
end

include T
module Tbl = Hashtbl.Make (T)
