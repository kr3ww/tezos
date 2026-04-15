(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Snoop benchmark for the MIR (Michelson in Rust) interpreter.

    This is a proof-of-concept benchmark that exercises the MIR interpreter
    via OCaml FFI bindings. Script parsing and typechecking are done once
    during setup; only the interpreter is timed. *)

let ns = Namespace.make Namespace.root "mir"

let fv s = Free_variable.of_namespace (ns s)

let name = ns "Mir_interpret"

let model_mir_interpret =
  Model.affine
    ~name
    ~intercept:(fv "mir_interpret_const")
    ~coeff:(fv "mir_interpret_ns_p_byte")

(** A simple contract that adds [n] to the storage via a sequence of [ADD]
    instructions. The size of the code scales with [n]. *)
let make_script n =
  let adds = String.concat " ; " (List.init n (fun _ -> "PUSH int 1 ; ADD")) in
  Printf.sprintf
    "parameter unit ; storage int ; code { CDR ; %s ; NIL operation ; PAIR }"
    adds

let milligas = 10_000_000

module Mir_interpret_bench : Benchmark.S = struct
  let name = name

  let info = "Benchmarking MIR interpreter on simple Michelson scripts"

  let module_filename = __FILE__

  let purpose = Benchmark.Other_purpose info

  let tags = ["mir"; "interpreter"]

  type config = {max_adds : int}

  let default_config = {max_adds = 500}

  let config_encoding =
    let open Data_encoding in
    conv
      (fun {max_adds} -> max_adds)
      (fun max_adds -> {max_adds})
      (obj1 (req "max_adds" int31))

  type workload = {n_adds : int}

  let workload_encoding =
    let open Data_encoding in
    conv
      (fun {n_adds} -> n_adds)
      (fun n_adds -> {n_adds})
      (obj1 (req "n_adds" int31))

  let workload_to_vector {n_adds} =
    Sparse_vec.String.of_list [("n_adds", float_of_int n_adds)]

  let models =
    [
      ( "mir_interpret",
        Model.make ~conv:(fun {n_adds} -> (n_adds, ())) model_mir_interpret );
    ]

  let mir_interpret_benchmark rng_state config () =
    let n_adds =
      Base_samplers.sample_in_interval
        rng_state
        ~range:{min = 1; max = config.max_adds}
    in
    let script = make_script n_adds in
    let parameter = "Unit" in
    let storage = "0" in
    let workload = {n_adds} in
    (* Parse and typecheck the script once, outside the timed closure. *)
    let prepared =
      Mir_ocaml.mir_prepare_script script parameter storage milligas
    in
    (* Only the interpreter is timed. *)
    let closure () = ignore (Mir_ocaml.mir_run_interpret prepared milligas) in
    Generator.Plain {workload; closure}

  let create_benchmarks ~rng_state ~bench_num config =
    List.init bench_num (fun _ -> mir_interpret_benchmark rng_state config)
end

let () = Registration.register (module Mir_interpret_bench)
