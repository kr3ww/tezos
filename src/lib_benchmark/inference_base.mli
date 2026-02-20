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

(** Method used to solve the Lasso optimization problem.
    All three methods minimize (1/2n)||y - Xw||^2 + alpha*||w||_1
    with an optional non-negativity constraint on w. *)
type lasso_method =
  | Projected_gradient_descent
      (** Gradient descent on the standard Lasso objective using the
          subgradient sign(w_j)*alpha for the L1 term, followed by
          clamping negative weights to zero when [positive=true].
          Uses input standardization for numerical stability. *)
  | Coordinate_descent
      (** Coordinate descent with soft-thresholding. Cycles through
          each weight and solves the one-dimensional subproblem in
          closed form using the soft-thresholding operator
          S(z, t) = sign(z) * max(|z| - t, 0). When [positive=true],
          an additional max(0, .) clamp is applied per coordinate.
          No learning rate or standardization needed. *)
  | Simplified_positive_l1
      (** Gradient descent exploiting the simplification that when
          w >= 0, |w_j| = w_j, so the L1 penalty sum|w_j| becomes
          the linear term sum(w_j). The gradient of the L1 term is
          then the constant +alpha for every weight, avoiding the
          sign function discontinuity at zero. Weights are projected
          onto the non-negative orthant after each step.
          When [positive=false], falls back to standard subgradient. *)

module LinearModel : sig
  val ridge : alpha:float -> input:matrix -> output:matrix -> unit -> matrix

  val lasso :
    alpha:float ->
    ?positive:bool ->
    ?method_:lasso_method ->
    input:matrix ->
    output:matrix ->
    unit ->
    matrix

  val nnls : input:matrix -> output:matrix -> matrix
end

val predict_output : input:matrix -> weights:matrix -> matrix

val r2_score : output:matrix -> prediction:matrix -> float option

val rmse_score : output:matrix -> prediction:matrix -> float

val benchmark_score : input:matrix -> output:matrix -> matrix * matrix
