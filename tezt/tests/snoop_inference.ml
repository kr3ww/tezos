(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Components: Snoop
   Invocation: dune exec tezt/tests/main.exe -- --file snoop_inference.ml
   Subject: Regression testing of inference methods in Snoop
*)

open Tezos_benchmark

type workload = Input of float

type workload_2d = Input2 of float * float

let quadratic_affine =
  let fv_const = Free_variable.of_string "const" in
  let fv_quad = Free_variable.of_string "quadratic_term" in
  let open Model in
  let module M = struct
    let name = Namespace.(make root "test") "quadratic_affine"

    let takes_saturation_reprs = false

    type arg_type = int * unit

    module Def (X : Costlang.S) = struct
      open X

      type model_type = size -> size

      let arity = arity_1

      let model =
        lam ~name:"size" @@ fun size ->
        free ~name:fv_const + (free ~name:fv_quad * (size * size))
    end
  end in
  (module M : Model_impl with type arg_type = int * unit)

let double_constant =
  let fv_const1 = Free_variable.of_string "const1" in
  let fv_const2 = Free_variable.of_string "const2" in
  let open Model in
  let module M = struct
    let name = Namespace.(make root "test") "double_constant"

    let takes_saturation_reprs = false

    type arg_type = int * unit

    module Def (X : Costlang.S) = struct
      open X

      type model_type = size -> size

      let arity = arity_1

      let model =
        lam ~name:"size" @@ fun _size ->
        free ~name:fv_const1 + free ~name:fv_const2
    end
  end in
  (module M : Model_impl with type arg_type = int * unit)

let conv (Input x) = (int_of_float x, ())

let conv2 (Input2 (x, y)) = (int_of_float y, (int_of_float x, ()))

let quadratic_affine_model = Model.(make ~conv quadratic_affine)

let affine_model =
  let name = Namespace.(make root "test") "affine" in
  let intercept = Free_variable.of_string "intercept" in
  let coeff = Free_variable.of_string "coeff" in
  Model.(make ~conv (affine ~name ~intercept ~coeff))

let linear_model =
  let name = Namespace.(make root "test") "affine" in
  let coeff = Free_variable.of_string "coeff" in
  Model.(make ~conv (linear ~name ~coeff))

let constant_model =
  let name = Namespace.(make root "test") "constant" in
  let const = Free_variable.of_string "const" in
  Model.(make ~conv (unknown_const1_skip1 ~name ~const))

let double_constant_model = Model.(make ~conv double_constant)

let bilinear_affine_model =
  let name = Namespace.(make root "test") "constant" in
  let intercept = Free_variable.of_string "intercept" in
  let coeff1 = Free_variable.of_string "coeff1" in
  let coeff2 = Free_variable.of_string "coeff2" in
  Model.(make ~conv:conv2 (bilinear_affine ~name ~intercept ~coeff1 ~coeff2))

let nlogm_model =
  let name = Namespace.(make root "test") "constant" in
  let intercept = Free_variable.of_string "intercept" in
  let coeff = Free_variable.of_string "coeff" in
  Model.(make ~conv:conv2 (nlogm ~name ~intercept ~coeff))

let nlogn_model =
  let name = Namespace.(make root "test") "nlogn" in
  let intercept = Free_variable.of_string "intercept" in
  let coeff = Free_variable.of_string "coeff" in
  Model.(make ~conv (nlogn ~name ~intercept ~coeff))

let nsqrtn_model =
  let name = Namespace.(make root "test") "nsqrtn" in
  let intercept = Free_variable.of_string "intercept" in
  let coeff = Free_variable.of_string "coeff" in
  Model.(make ~conv (nsqrtn_const ~name ~intercept ~coeff))

let bilinear_model =
  let name = Namespace.(make root "test") "bilinear" in
  let coeff1 = Free_variable.of_string "coeff1" in
  let coeff2 = Free_variable.of_string "coeff2" in
  Model.(make ~conv:conv2 (bilinear ~name ~coeff1 ~coeff2))

let linear_sum_model =
  let name = Namespace.(make root "test") "linear_sum" in
  let intercept = Free_variable.of_string "intercept" in
  let coeff = Free_variable.of_string "coeff" in
  Model.(make ~conv:conv2 (linear_sum ~name ~intercept ~coeff))

let n_plus_logm_model =
  let name = Namespace.(make root "test") "n_plus_logm" in
  let intercept = Free_variable.of_string "intercept" in
  let linear_coeff = Free_variable.of_string "linear_coeff" in
  let log_coeff = Free_variable.of_string "log_coeff" in
  Model.(make ~conv:conv2 (n_plus_logm ~name ~intercept ~linear_coeff ~log_coeff))

let methods =
  Inference.
    [
      ( "Lasso (positive)",
        Lasso
          {alpha = 1.0; positive = true; method_ = Projected_gradient_descent}
      );
      ( "Lasso",
        Lasso
          {alpha = 1.0; positive = false; method_ = Projected_gradient_descent}
      );
      ( "Lasso CD (positive)",
        Lasso {alpha = 1.0; positive = true; method_ = Coordinate_descent} );
      ( "Lasso CD",
        Lasso {alpha = 1.0; positive = false; method_ = Coordinate_descent} );
      ( "Lasso SPL1 (positive)",
        Lasso
          {alpha = 1.0; positive = true; method_ = Simplified_positive_l1} );
      ( "Lasso SPL1",
        Lasso
          {alpha = 1.0; positive = false; method_ = Simplified_positive_l1} );
      ("Ridge", Ridge {alpha = 1.0});
      ("NNLS", NNLS);
    ]

let functions =
  [
    ("const", (fun _x -> 5.), constant_model);
    ("double const", (fun _x -> 16.4), double_constant_model);
    ("affine", (fun x -> 17. +. (0.42 *. x)), affine_model);
    ("linear", (fun x -> 2.222 *. x), linear_model);
    ("quadratic", (fun x -> 33. +. (0.042 *. x *. x)), quadratic_affine_model);
    ("negative const", (fun x -> -20. +. (0.012 *. x)), affine_model);
    ("negative const (2)", (fun x -> -40. +. (0.012 *. x)), affine_model);
    ("negative const(3)", (fun x -> -200. +. (0.012 *. x)), affine_model);
    ("negative coeff", (fun x -> 2000. -. (0.012 *. x)), affine_model);
    ("all negative", (fun x -> -20. -. (0.012 *. x)), affine_model);
    ("nlogn", (fun x -> 50. +. (3.5 *. x *. log (1. +. x))), nlogn_model);
    ( "nsqrtn",
      (fun x -> 12. +. (0.8 *. x *. sqrt x)),
      nsqrtn_model );
    ("large affine", (fun x -> 500. +. (100. *. x)), affine_model);
  ]

let functions_2d =
  [
    ( "bilinear affine",
      (fun x y -> 33.33 +. (0.2 *. x) +. (2.11 *. y)),
      bilinear_affine_model );
    ( "nlogm",
      (fun x y -> 108.76 +. (9.101 *. x *. log (1. +. y))),
      nlogm_model );
    ("bilinear", (fun x y -> 1.5 *. x +. 3.0 *. y), bilinear_model);
    ( "linear sum",
      (fun x y -> 25. +. (0.5 *. (x +. y))),
      linear_sum_model );
    ( "n plus logm",
      (fun x y -> 10. +. (2.5 *. x) +. (15. *. log (1. +. y))),
      n_plus_logm_model );
  ]

let python_use =
  Pyinit.pyinit () ;
  Uses.make ~tag:"python" ~path:(Py.get_library_filename () |> Option.get) ()

let make_1d_data max_x truth rng_state () =
  let input = Array.init max_x (fun i -> Input (float_of_int i)) in
  Array.map
    (fun (Input x as workload) ->
      (* This 'noise' is crappy but you get the idea *)
      let noise = Random.State.float rng_state 2.0 -. 1. in
      Measure.{workload; measures = Maths.vector_of_array [|noise +. truth x|]})
    input
  |> Array.to_list

let make_2d_data max_x max_y truth rng_state () =
  let input =
    List.init max_x (fun i ->
        List.init max_y (fun j -> Input2 (float_of_int i, float_of_int j)))
    |> List.flatten |> Array.of_list
  in
  Array.map
    (fun (Input2 (x, y) as workload) ->
      let noise = Random.State.float rng_state 2.0 -. 1. in
      Measure.
        {workload; measures = Maths.vector_of_array [|noise +. truth x y|]})
    input
  |> Array.to_list

let test_wrapper data_maker reg_method truth model () =
  Pyinit.pyinit () ;
  (* Required to make Tezt not complain.
     The use is required because otherwise Tezt does not know Python *)
  ignore @@ Uses.path python_use ;
  (* Fix an rng_state to make tests deterministic *)
  let rng_state = Random.State.make [|219731; 86876; 87612|] in
  (* 10_000 points are a bit overkill to fit a quadratic function. *)
  let data = data_maker truth rng_state () in
  let problem =
    Inference.make_problem
      ~verbose:false
      ~data
      ~model
      ~overrides:(fun _ -> None)
      ()
  in
  let solution
      (* {Inference.mapping; weights = _; scores = _; intercept_lift = _} *) =
    Inference.solve_problem problem reg_method
  in
  let () =
    Regression.capture
      (Csv.to_string (Inference.solution_to_csv solution |> Option.get))
  in
  Lwt.return_unit

let register_protocol_independent () =
  Pyinit.pyinit () ;
  (Fun.flip List.iter) methods @@ fun (method_name, reg_method) ->
  ( (Fun.flip List.iter) functions @@ fun (function_name, truth, model) ->
    Regression.register
      ~__FILE__
      ~title:
        (Format.sprintf "Snoop inference: %s with %s" function_name method_name)
      ~tags:["snoop"; "inference"]
      ~uses:[python_use]
      ~uses_node:false
      ~uses_client:false
      ~uses_admin_client:false
      (test_wrapper (make_1d_data 10_000) reg_method truth model) ) ;
  (Fun.flip List.iter) functions_2d @@ fun (function_name, truth, model) ->
  Regression.register
    ~__FILE__
    ~title:
      (Format.sprintf
         "Snoop inference 2 inputs: %s with %s"
         function_name
         method_name)
    ~tags:["snoop"; "inference"]
    ~uses:[python_use]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
    (test_wrapper (make_2d_data 100 100) reg_method truth model)
