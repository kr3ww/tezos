(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Cell hash (b58check) -> (finalized level tracked at, opaque cell JSON). The
   level is kept only for {!gc}; the served value is the JSON. Mirrors the
   in-memory {!module:Published_commitments} store shape. *)
type t = (string, int32 * Data_encoding.json) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 256

let add t ~level ~hash ~cell = Stdlib.Hashtbl.replace t hash (level, cell)

let find t hash =
  Option.map (fun (_level, cell) -> cell) (Stdlib.Hashtbl.find_opt t hash)

let gc t ~below_level =
  Stdlib.Hashtbl.filter_map_inplace
    (fun _hash (level, cell) ->
      if Int32.compare level below_level < 0 then None else Some (level, cell))
    t
