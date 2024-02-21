open Protocol.Alpha_context
open Indexed_store

(**
   For the storage of skip lists cells, we will use two maps:

   - A first map from Cells' pointer hashes to cells (the main map)
   - A Second map from levels to pointer hashes (for the GC to work)
*)

module Pointers_map =
  Make_indexed_file
    (struct
      let name = "cells_table"
    end)
    (Make_index_key (struct
      include Make_fixed_encodable (Dal.Slots_history.Pointer_hash)

      let equal = Dal.Slots_history.Pointer_hash.equal
    end))
    (struct
      type t = Dal.Slots_history.t

      let name = "cells_values"

      let encoding = Dal.Slots_history.encoding

      module Header = struct
        type t = unit

        let name = "cells_headers"

        let encoding = Data_encoding.unit

        let fixed_size = 0
      end
    end)

module Levels_map =
  Make_indexed_file
    (struct
      let name = "cells_pointers__table"
    end)
    (Make_index_key (struct
      include Make_fixed_encodable (struct
        include Raw_level

        let name = "raw_level"
      end)

      let equal = Raw_level.equal
    end))
    (struct
      type t = Dal.Slots_history.t

      let name = "cells_pointers_values"

      let encoding = Dal.Slots_history.encoding

      module Header = struct
        type t = unit

        let name = "cells_pointers_headers"

        let encoding = Data_encoding.unit

        let fixed_size = 0
      end
    end)
