(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Shared helpers for NDS property-based tests: generators, backend
    abstraction, and assertion utilities. *)

open Intf

(** {1 Backend abstraction} *)

(** Module type that both memory and disk backends satisfy for Normal mode,
    extended with creation and cleanup. *)
module type BACKEND = sig
  val name : string

  module Registry : REGISTRY

  module Database : DATABASE with type registry := Registry.t

  val create_registry_with_dbs : int -> Registry.t
end

let grow_registry resize r n =
  let rec loop i =
    if i >= n then ()
    else (
      (match resize r (Int64.of_int (i + 1)) with
      | Ok () -> ()
      | Error _ -> assert false) ;
      loop (i + 1))
  in
  loop 0

module Memory_backend = struct
  let name = "memory"

  include Octez_riscv_nds_memory.Normal

  let create_registry_with_dbs n =
    let r = Registry.create () in
    grow_registry Registry.resize r n ;
    r
end

(** Create a fresh disk repo in a Tezt-managed temporary directory. *)
let get_disk_repo () =
  let path = Tezt.Temp.dir "nds_disk_test" in
  Octez_riscv_nds_disk.Repo.create path

(** Force finalization of Rust-side RocksDB handles before Tezt removes
    temporary directories, avoiding "Failed to remove" warnings. *)
let () = Test.declare_clean_up_function (fun _test_result -> Gc.full_major ())

module Disk_backend = struct
  let name = "disk"

  include Octez_riscv_nds_disk.Normal

  let create_registry_with_dbs n =
    Gc.full_major () ;
    let repo = get_disk_repo () in
    let r = Registry.create repo in
    grow_registry Registry.resize r n ;
    r
end

(** {1 Error matching helpers} *)

(** Check that a tzresult is an error with the given argument. *)
let check_error ~msg expected = function
  | Ok _ ->
      Test.fail
        "%s: succeeded but expected error %a"
        msg
        Error_monad.pp
        expected
  | Error trace when List.mem ~equal:( = ) expected trace -> ()
  | Error trace ->
      Test.fail
        "%s: expected error %a but got %a"
        msg
        Error_monad.pp
        expected
        pp_print_trace
        trace

(** Assert a tzresult is Ok and return the value, failing the Tezt test
    with the error trace on Error. *)
let get_ok = function
  | Ok x -> x
  | Error trace -> Test.fail "Expected Ok, got Error: %a" pp_print_trace trace

(** Binding operator that unwraps a tzresult or fails the Tezt test. *)
let ( let^? ) r f = f (get_ok r)
