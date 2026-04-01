(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module type S = sig
  type t

  val size : t -> int64

  val resize : t -> int64 -> unit tzresult

  val copy_database : t -> src:int64 -> dst:int64 -> unit tzresult

  val move_database : t -> src:int64 -> dst:int64 -> unit tzresult

  val clear_database : t -> int64 -> unit tzresult

  val registry_hash : t -> bytes tzresult

  val exists : t -> db:int64 -> key:bytes -> bool tzresult

  val read :
    t -> db:int64 -> key:bytes -> offset:int64 -> len:int64 -> bytes tzresult

  val write :
    t -> db:int64 -> key:bytes -> offset:int64 -> value:bytes -> int64 tzresult

  val set : t -> db:int64 -> key:bytes -> value:bytes -> unit tzresult

  val delete : t -> db:int64 -> key:bytes -> unit tzresult

  val value_length : t -> db:int64 -> key:bytes -> int64 tzresult

  val hash : t -> db:int64 -> bytes tzresult
end
