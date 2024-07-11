type t

val create : unit -> t

val to_list : t -> (string * Kaitai.Types.ClassSpec.t) list

val add : t -> string * Kaitai.Types.ClassSpec.t -> unit

val add_uniq : t -> string -> Kaitai.Types.AttrSpec.t list -> string
