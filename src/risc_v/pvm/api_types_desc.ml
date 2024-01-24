module Types (F : Ctypes.TYPE) = struct
  open Ctypes
  open F

  module MakeType (P : sig
    val name : string
  end) =
  struct
    type s

    type t = s structure

    let t : t typ = typedef (structure P.name) P.name
  end

  module State = MakeType (struct
    let name = "State"
  end)

  module Status = struct
    type t = Eval

    let t : t typ = enum "Status" [(Eval, constant "Eval" int64_t)]
  end
end
