(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** NDS backend using the in-memory Rust implementation from
    {!Nds_memory.Registry} and {!Nds_memory.Database}. Registry-level and
    per-database operations delegate to the Rust FFI. *)

module Registry = Octez_riscv_nds_memory.Nds_memory.Registry
module Database = Octez_riscv_nds_memory.Nds_memory.Database

type context = unit

type t = Registry.t

type Tezos_webassembly_interpreter.Nds.t += Nds_in_memory of t

let to_nds t = Nds_in_memory t

let of_nds = function
  | Nds_in_memory t -> t
  | _ -> Stdlib.failwith "Nds_in_memory_backend: unexpected NDS variant"

let empty () = Registry.create ()

let registry_len = Registry.size

let registry_resize = Registry.resize

let registry_copy = Registry.copy_database

let registry_move = Registry.move_database

let registry_clear = Database.delete

let exists = Database.exists

let value_length = Database.value_length

let read = Database.read

let write = Database.write

let set = Database.set

let delete = Database.delete

let hash = Database.hash

let registry_hash registry =
  Registry.hash registry
  |> Tezos_crypto.Hashed.Smart_rollup_state_hash.of_bytes_exn
  |> Lwt.return

type proof = unit

let produce_proof _context _t _step = assert false

let verify_proof _proof _step = assert false

let proof_start_state _ = assert false

let proof_stop_state _ = assert false

let cast_read_only _ = assert false
