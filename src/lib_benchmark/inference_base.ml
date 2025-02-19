(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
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

open Maths

module P = struct
  include Pyinference

  (* Create a [matrix] overlay over a Python matrix.
     Note how we switch from row major to column major in
     order to comply to [Linalg]'s defaults. *)
  let of_scipy m =
    let r = Scikit_matrix.dim1 m in
    let c = Scikit_matrix.dim2 m in
    Matrix.make (Linalg.Tensor.Int.rank_two c r) @@ fun (c, r) ->
    Scikit_matrix.get m r c

  (* Convert a matrix overlay to a Python matrix. *)
  let to_scipy m =
    let cols = Maths.col_dim m in
    let rows = Maths.row_dim m in
    Scikit_matrix.init ~lines:rows ~cols ~f:(fun l c -> Matrix.get m (c, l))

  (* Convert a vector overlay to a Python vector. *)
  let to_scipy_vector v =
    let open Bigarray in
    Array1.init Float64 C_layout (vec_dim v) (fun i -> Vector.get v i)

  module LinearModel = struct
    let wrap_python_solver ~input ~output solver =
      let input = to_scipy input in
      let output = to_scipy output in
      solver input output |> of_scipy

    let ridge ~alpha ~input ~output () =
      wrap_python_solver ~input ~output (fun input output ->
          Pyinference.LinearModel.ridge ~alpha ~input ~output ())

    let _lasso ~alpha ?positive ~input ~output () =
      wrap_python_solver ~input ~output (fun input output ->
          Pyinference.LinearModel.lasso ~alpha ?positive ~input ~output ())

    let _nnls ~input ~output =
      wrap_python_solver ~input ~output (fun input output ->
          Pyinference.LinearModel.nnls ~input ~output)
  end

  let predict_output ~input ~weights =
    let input = to_scipy input in
    let weights = to_scipy weights in
    Pyinference.predict_output ~input ~weights
    |> Scikit_matrix.of_numpy |> of_scipy

  let r2_score ~output ~prediction =
    let output = to_scipy output in
    let prediction = to_scipy prediction |> Scikit_matrix.to_numpy in
    Pyinference.r2_score ~output ~prediction

  let rmse_score ~output ~prediction =
    let output = to_scipy output in
    let prediction = to_scipy prediction |> Scikit_matrix.to_numpy in
    Pyinference.rmse_score ~output ~prediction

  let benchmark_score ~input ~output =
    let output =
      let arrs =
        Array.init (row_dim output) (fun r ->
            let arr = Matrix.row output r |> vector_to_array in
            Array.sort Float.compare arr ;
            (* Eliminate the upper 10% to reduce influence of GC *)
            (* Don't eliminate when len <= 1 (e.g. allocation benchmark) *)
            let len = Array.length arr in
            let q = if len <= 1 then len else len * 9 / 10 in
            Array.init q (fun i -> arr.(i)))
      in
      Maths.matrix_of_array_array arrs
    in

    (* Duplicate input vector & Flatten output vector *)
    (* Input: (dim_of_workload,nsamples) matrix =>
              (dim_of_workload,bench_num * nsamples) matrix *)
    let input =
      let co = col_dim output in
      let r = row_dim input in
      let ci = col_dim input in
      Matrix.make (Linalg.Tensor.Int.rank_two ci (co * r)) @@ fun (c, r) ->
      Matrix.get input (c, r / co)
    in
    (* Output: (bench_num, nsamples) matrix =>
               (bench_num * nsamples) vector *)
    let output =
      let c = col_dim output in
      let shape = Linalg.Tensor.Int.rank_one (c * row_dim output) in
      Vector.make shape (fun i -> Matrix.get output (i mod c, i / c))
    in

    let input = to_scipy input in
    let output = to_scipy_vector output in
    let params, tvalues = Pyinference.benchmark_score ~input ~output in
    (params |> of_scipy, tvalues |> of_scipy)
end

module S = struct
  module LinearModel = struct
    type weight = float array array * out_matrix

    (* Shape : [num_f x 1] *)
    let init_weight num_f : weight =
      let a = Array.init num_f (fun _ -> [|0.|]) in
      (a, out_matrix_of_array_array a)

    let predict input weights =
      let a, _ = weights in
      let weights = matrix_of_array_array a in
      let r = row_dim input in
      let out_array = Array.make_matrix r 1 0. in
      let out_matrix = out_matrix_of_array_array out_array in
      mm_ out_matrix input weights ;
      matrix_of_array_array out_array

    let iter_weights ~positive input output weights l1_penalty learning_rate =
      let pred_output = predict input weights in
      let num_vals = row_dim input |> float_of_int in
      let a_weights, weights_out = weights in
      let dw =
        mapi_cols
          (fun index x ->
            let w = a_weights.(index).(0) in
            if w > 0. then
              ((-2. *. Matrix.(dot (of_col x) (sub output pred_output)))
              +. l1_penalty)
              /. num_vals
            else
              ((-2. *. Matrix.(dot (of_col x) (sub output pred_output)))
              -. l1_penalty)
              /. num_vals)
          input
        |> Matrix.of_col
      in
      let mat_weights = matrix_of_array_array a_weights in
      Matrix.sub_ weights_out mat_weights (Matrix.smul learning_rate dw) ;
      if positive then
        Array.map_inplace (Array.map (fun v -> Float.max 0. v)) a_weights
      else ()

    let standardize mat =
      let intercept = ref (-1) in
      let avg =
        Maths.(
          mapi_cols
            (fun i x ->
              let avg = average x in
              let std = std x in
              if std = 0. && !intercept = -1 && avg != 0. then (
                intercept := i ;
                avg -. 1.)
              else avg)
            mat)
        |> vector_to_array
      in
      let inv_std =
        Maths.(
          map_cols
            (fun x ->
              let std = std x in
              if std = 0. then 1. else 1. /. std)
            mat)
        |> vector_to_array
      in
      let r = row_dim mat in
      let avg_mat =
        matrix_of_array_array (Array.init r (fun _ -> Array.copy avg))
      in
      let inv_std_mat =
        matrix_of_array_array (Array.init r (fun _ -> Array.copy inv_std))
      in
      (avg, inv_std, !intercept, Matrix.(mul (sub mat avg_mat) inv_std_mat))

    let un_standardize ~positive raw_weights avg inv_std intercept_col =
      let overflow_intercept =
        if intercept_col < 0 then 0.
        else
          let x, _ =
            Array.fold_left
              (fun (acc, index) w ->
                if index = intercept_col then (acc +. w, index + 1)
                else (acc -. (avg.(index) *. w *. inv_std.(index)), index + 1))
              (0., 0)
              raw_weights
          in
          x /. (avg.(intercept_col) +. 1.)
      in
      let overflow_intercept =
        if positive then Float.max 0. overflow_intercept else overflow_intercept
      in
      Array.mapi
        (fun i w ->
          if intercept_col = i then overflow_intercept else w *. inv_std.(i))
        raw_weights

    let fit ~positive num_iter input output l1_penalty learning_rate =
      let w = init_weight (col_dim input) in
      let avg_mat, inv_std_mat, intercept_col, input = standardize input in
      (* We don't standardize the output (should we ?) *)
      let rec aux count =
        if count <= 0 then ()
        else (
          iter_weights ~positive input output w l1_penalty learning_rate ;
          aux (count - 1))
      in
      aux num_iter ;
      let a, _ = w in
      let v = Array.map (fun x -> x.(0)) a in
      let final_weights =
        un_standardize ~positive v avg_mat inv_std_mat intercept_col
      in
      Array.map (fun x -> [|x|]) final_weights |> matrix_of_array_array

    let lasso ~alpha ?(positive = false) ~input ~output () =
      if positive then fit ~positive:true 1000 input output alpha 0.01
      else fit ~positive:false 1000 input output alpha 0.01

    let nnls ~input ~output = fit ~positive:true 1000 input output 0. 0.01
  end
end

include P
include S

module LinearModel = struct
  include P.LinearModel
  include S.LinearModel
end
