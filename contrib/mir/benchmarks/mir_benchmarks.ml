(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Snoop benchmarks for the MIR (Michelson in Rust) interpreter.

    Script parsing and typechecking are done once during setup; only the
    interpreter is timed. *)

let ns = Namespace.make Namespace.root "mir"

let fv s = Free_variable.of_namespace (ns s)

let milligas = 10_000_000

(** Generate an integer literal string whose Michelson encoding is
    approximately [n_digits] decimal digits long. The exact byte size in
    Micheline binary encoding depends on the encoding scheme, but the
    important thing is that the integer grows with [n_digits], giving us a
    parameter to regress on. *)
let make_int_with_digits n_digits =
  if n_digits <= 0 then "0"
  else
    (* A string of n_digits '1's, e.g. "111...1". This is a valid Michelson
       integer literal and its size scales linearly with n_digits. *)
    String.make n_digits '1'

(* ------------------------------------------------------------------------- *)
(* ADD benchmark                                                             *)
(* ------------------------------------------------------------------------- *)

let add_name = ns "Add"

let model_add =
  Model.linear_max
    ~name:add_name
    ~intercept:(fv "add_const")
    ~coeff:(fv "add_coeff")

module Add_bench : Benchmark.S = struct
  let name = add_name

  let info = "Benchmarking MIR ADD instruction as a function of operand size"

  let module_filename = __FILE__

  let purpose = Benchmark.Other_purpose info

  let tags = ["mir"; "interpreter"; "add"]

  type config = {max_digits : int}

  let default_config = {max_digits = 500}

  let config_encoding =
    let open Data_encoding in
    conv
      (fun {max_digits} -> max_digits)
      (fun max_digits -> {max_digits})
      (obj1 (req "max_digits" int31))

  type workload = {ndigits1 : int; ndigits2 : int}

  let workload_encoding =
    let open Data_encoding in
    conv
      (fun {ndigits1; ndigits2} -> (ndigits1, ndigits2))
      (fun (ndigits1, ndigits2) -> {ndigits1; ndigits2})
      (obj2 (req "ndigits1" int31) (req "ndigits2" int31))

  let workload_to_vector {ndigits1; ndigits2} =
    Sparse_vec.String.of_list
      [("ndigits1", float_of_int ndigits1); ("ndigits2", float_of_int ndigits2)]

  let models =
    [
      ( "add",
        Model.make
          ~conv:(fun {ndigits1; ndigits2} -> (ndigits1, (ndigits2, ())))
          model_add );
    ]

  let add_benchmark rng_state config () =
    let ndigits1 =
      Base_samplers.sample_in_interval
        rng_state
        ~range:{min = 1; max = config.max_digits}
    in
    let ndigits2 =
      Base_samplers.sample_in_interval
        rng_state
        ~range:{min = 1; max = config.max_digits}
    in
    let int_str1 = make_int_with_digits ndigits1 in
    let int_str2 = make_int_with_digits ndigits2 in
    (* Script: push two independently-sized integers, then ADD them. The
       surrounding instructions (DROP, UNIT, NIL, PAIR) have constant cost
       and will be absorbed by the intercept. *)
    let script =
      Printf.sprintf
        "parameter unit ; storage unit ; code { DROP ; PUSH int %s ; PUSH int \
         %s ; ADD ; DROP ; UNIT ; NIL operation ; PAIR }"
        int_str1
        int_str2
    in
    let parameter = "Unit" in
    let storage = "Unit" in
    let workload = {ndigits1; ndigits2} in
    let prepared =
      Mir_ocaml.mir_prepare_script script parameter storage milligas
    in
    let closure () = ignore (Mir_ocaml.mir_run_interpret prepared milligas) in
    Generator.Plain {workload; closure}

  let create_benchmarks ~rng_state ~bench_num config =
    List.init bench_num (fun _ -> add_benchmark rng_state config)
end

let () = Registration.register (module Add_bench)
