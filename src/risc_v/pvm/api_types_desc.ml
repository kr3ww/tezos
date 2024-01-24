module Types (S : Ctypes.TYPE) = struct
  open S

  module MakeType (P : sig
    val name : string
  end) =
  struct
    type s

    type t = s Ctypes.structure

    let t : t typ = typedef (structure P.name) P.name
  end

  module State = MakeType (struct
    let name = "State"
  end)

  module Proof = MakeType (struct
    let name = "Proof"
  end)

  module Hash = MakeType (struct
    let name = "Hash"
  end)

  module Input = MakeType (struct
    let name = "Input"
  end)

  module InputRequest = MakeType (struct
    let name = "InputRequest"
  end)

  module OutputProof = MakeType (struct
    let name = "OutputProof"
  end)

  module Output = MakeType (struct
    let name = "Output"
  end)
end
