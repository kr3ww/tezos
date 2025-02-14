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

    let lasso ~alpha ?positive ~input ~output () =
      wrap_python_solver ~input ~output (fun input output ->
          Pyinference.LinearModel.lasso ~alpha ?positive ~input ~output ())

    let nnls ~input ~output =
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
  module LinearModel = struct end
end

include P
include S

module LinearModel = struct
  include P.LinearModel
  include S.LinearModel
end
