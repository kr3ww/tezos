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

type lasso_method =
  | Projected_gradient_descent
  | Coordinate_descent
  | Simplified_positive_l1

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

    let iter_weights ~positive intercept avg inv_std input output weights
        l1_penalty learning_rate =
      let pred_output = predict input weights in
      let num_vals = row_dim input |> float_of_int in
      let a_weights, weights_out = weights in
      let residuals = Matrix.sub output pred_output in
      (* Realigned = true => intercept >= 0 && positive = true
         && un-normalized intercept would have been negative, but has been readjusted up to 0. *)
      let realigned =
        if intercept >= 0 then (
          (* Update b *)
          let db = -2. *. Matrix.reduce ( +. ) 0. residuals /. num_vals in
          Format.printf "db %f@." db ;
          a_weights.(intercept).(0) <-
            a_weights.(intercept).(0) -. (learning_rate *. db) ;
          (* If positive: force final intercept to be positive.
             If forced, it adds a factor to other weights *)
          if positive then (
            (* un-normalize *)
            let diff, _ =
              Array.fold_left
                (fun (acc, index) w ->
                  if index = intercept then (acc +. w.(0), index + 1)
                  else
                    (acc -. (avg.(index) *. w.(0) *. inv_std.(index)), index + 1))
                (0., 0)
                a_weights
            in
            let realigned =
              if diff < 0. then (
                a_weights.(intercept).(0) <- a_weights.(intercept).(0) -. diff ;
                true)
              else false
            in
            Format.printf "diff intercept %f@." diff ;
            realigned)
          else false)
        else false
      in
      let dw =
        mapi_cols
          (fun index x ->
            let w = a_weights.(index).(0) in
            if index = intercept then 0. (* We already did the intercept *)
            else
              let l1_penalty = if w > 0. then l1_penalty else -.l1_penalty in
              let readjusting =
                if realigned then avg.(index) *. inv_std.(index) else 0.
              in
              Format.printf "readjusting %f@." readjusting ;
              let r =
                ((-2. *. Matrix.(dot (of_col x) residuals)) +. l1_penalty)
                /. num_vals
                +. readjusting
              in
              Format.printf "dw x %f@." r ;
              r)
          input
        |> Matrix.of_col
      in
      let mat_weights = matrix_of_array_array a_weights in
      (* Descent the gradient *)
      Matrix.sub_ weights_out mat_weights (Matrix.smul learning_rate dw) ;
      (* Positive the weights *)
      if positive then
        Array.mapi_inplace
          (fun i x ->
            let x = x.(0) in
            let r =
              if intercept = i then x (* We already did the intercept *)
              else Float.max 0. x
            in
            [|r|])
          a_weights
      else () ;
      let v = Array.map (fun x -> x.(0)) a_weights |> vector_of_array in
      Format.printf "weights %a@." pp_vec v

    let standardize ~positive mat =
      let mat = if positive then Matrix.map (Float.max 0.) mat else mat in
      let intercept = ref (-1) in
      let avg =
        Maths.(
          mapi_cols
            (fun i x ->
              let avg = average x in
              let std = std x in
              if std = 0. && !intercept = -1 && avg > 0. then (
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

    let fit_pgd ~positive num_iter input output l1_penalty learning_rate =
      let w = init_weight (col_dim input) in
      let avg_mat, inv_std_mat, intercept_col, input =
        standardize ~positive input
      in
      (* We don't standardize the output (should we ?) *)
      let rec aux count =
        if count <= 0 then ()
        else (
          iter_weights
            ~positive
            intercept_col
            avg_mat
            inv_std_mat
            input
            output
            w
            l1_penalty
            learning_rate ;
          aux (count - 1))
      in
      aux num_iter ;
      let a, _ = w in
      let v = Array.map (fun x -> x.(0)) a in
      let final_weights =
        un_standardize ~positive v avg_mat inv_std_mat intercept_col
      in
      Format.printf "finale weights %a@." pp_vec (vector_of_array final_weights) ;
      Array.map (fun x -> [|x|]) final_weights |> matrix_of_array_array

    (** Soft-thresholding operator: [S(z, t) = sign(z) * max(|z| - t, 0)].
        This is the proximal operator for the L1 penalty, giving the
        closed-form solution for each one-dimensional Lasso subproblem
        in coordinate descent. *)
    let soft_threshold z t =
      if z > t then z -. t else if z < -.t then z +. t else 0.

    (** Coordinate descent with soft-thresholding for the Lasso problem:
        minimize [(1/2n)||y - Xw||^2 + alpha*||w||_1].

        Each iteration cycles through features [j=0..p-1], solving the
        one-dimensional subproblem for [w_j] in closed form using the
        soft-thresholding operator. The residual vector is maintained
        incrementally: before updating [w_j], we add back [X_j*w_j] to the
        residuals, compute the optimal [w_j], then subtract [X_j*w_j].

        No learning rate or input standardization is needed because each
        coordinate update uses the exact closed-form solution, with the
        [X_j^T*X_j] denominator naturally handling feature scaling.

        When [positive=true], an additional [max(0, .)] clamp is applied
        after soft-thresholding to enforce non-negative weights. *)
    let fit_cd ~positive num_iter input output alpha =
      let n = row_dim input in
      let p = col_dim input in
      let n_float = float_of_int n in
      (* Extract y as a flat array for fast access *)
      let y = Array.init n (fun i -> Matrix.get output (0, i)) in
      (* Precompute X_j^T * X_j for each feature *)
      let xtx =
        Array.init p (fun j ->
            let acc = ref 0. in
            for i = 0 to n - 1 do
              let xji = Matrix.get input (j, i) in
              acc := !acc +. (xji *. xji)
            done ;
            !acc)
      in
      (* Initialize weights to zero *)
      let w = Array.make p 0. in
      (* Initialize residuals = y (since w=0, prediction=0) *)
      let residuals = Array.copy y in
      for _ = 1 to num_iter do
        for j = 0 to p - 1 do
          if xtx.(j) > 0. then (
            (* Add back X_j * w_j to residuals *)
            let old_wj = w.(j) in
            if old_wj <> 0. then
              for i = 0 to n - 1 do
                residuals.(i) <-
                  residuals.(i) +. (Matrix.get input (j, i) *. old_wj)
              done ;
            (* Compute z_j = X_j^T * residuals / xtx_j *)
            let z = ref 0. in
            for i = 0 to n - 1 do
              z := !z +. (Matrix.get input (j, i) *. residuals.(i))
            done ;
            let z = !z /. xtx.(j) in
            (* Apply soft-thresholding: S(z, alpha * n / xtx_j) *)
            let new_wj = soft_threshold z (alpha *. n_float /. xtx.(j)) in
            let new_wj = if positive then Float.max 0. new_wj else new_wj in
            w.(j) <- new_wj ;
            (* Subtract X_j * new_wj from residuals *)
            if new_wj <> 0. then
              for i = 0 to n - 1 do
                residuals.(i) <-
                  residuals.(i) -. (Matrix.get input (j, i) *. new_wj)
              done)
        done
      done ;
      Array.map (fun x -> [|x|]) w |> matrix_of_array_array

    (** Simplified positive L1 gradient descent for the Lasso problem:
        minimize [(1/2n)||y - Xw||^2 + alpha*||w||_1].

        When [positive=true], exploits the simplification that [w >= 0]
        implies [|w_j| = w_j], so the L1 penalty [sum|w_j|] reduces to
        [sum(w_j)] whose gradient is the constant [+alpha] for every weight.
        This avoids the [sign(w_j)] subgradient and its discontinuity at
        zero that the standard PGD uses.

        When [positive=false], falls back to the standard subgradient
        [sign(w_j)*alpha] for the L1 term.

        Operates on raw matrices without input standardization. The learning
        rate is computed from the Lipschitz constant of the MSE gradient
        [L = max_j(X_j^T X_j) / n] as [1/L], ensuring convergence. *)
    let fit_spl1 ~positive num_iter input output alpha =
      let n = row_dim input in
      let p = col_dim input in
      let n_float = float_of_int n in
      (* Compute learning rate from the Lipschitz constant of the gradient:
         L = max_j(||X_j||^2) / n, lr = 1/L *)
      let max_xtx = ref 0. in
      for j = 0 to p - 1 do
        let acc = ref 0. in
        for i = 0 to n - 1 do
          let xji = Matrix.get input (j, i) in
          acc := !acc +. (xji *. xji)
        done ;
        max_xtx := Float.max !max_xtx !acc
      done ;
      let learning_rate =
        if !max_xtx > 0. then n_float /. !max_xtx else 0.01
      in
      let w = Array.make p 0. in
      for _ = 1 to num_iter do
        (* Compute prediction = X * w *)
        let prediction =
          Array.init n (fun i ->
              let acc = ref 0. in
              for j = 0 to p - 1 do
                acc := !acc +. (Matrix.get input (j, i) *. w.(j))
              done ;
              !acc)
        in
        (* Compute gradient for each feature *)
        for j = 0 to p - 1 do
          let grad_mse = ref 0. in
          for i = 0 to n - 1 do
            let residual = Matrix.get output (0, i) -. prediction.(i) in
            grad_mse := !grad_mse -. (Matrix.get input (j, i) *. residual)
          done ;
          let grad_mse = !grad_mse /. n_float in
          (* L1 gradient: constant +alpha when positive (since w>=0 means
             |w_j|=w_j), or sign(w_j)*alpha otherwise *)
          let l1_grad =
            if positive then alpha
            else if w.(j) > 0. then alpha
            else if w.(j) < 0. then -.alpha
            else 0.
          in
          w.(j) <- w.(j) -. (learning_rate *. (grad_mse +. l1_grad))
        done ;
        (* Project onto non-negative orthant when positive *)
        if positive then
          for j = 0 to p - 1 do
            w.(j) <- Float.max 0. w.(j)
          done
      done ;
      Array.map (fun x -> [|x|]) w |> matrix_of_array_array

    let _lasso ~alpha ?(positive = false)
        ?(method_ = Projected_gradient_descent) ~input ~output () =
      match method_ with
      | Projected_gradient_descent ->
          fit_pgd ~positive 1000 input output alpha 0.01
      | Coordinate_descent -> fit_cd ~positive 1000 input output alpha
      | Simplified_positive_l1 ->
          fit_spl1 ~positive 1000 input output alpha

    let _nnls ~input ~output = fit_pgd ~positive:true 1000 input output 0. 0.01
  end
end

include P
include S

module LinearModel = struct
  include P.LinearModel
  include S.LinearModel

  let lasso = S.LinearModel._lasso

  let nnls = S.LinearModel._nnls
end
