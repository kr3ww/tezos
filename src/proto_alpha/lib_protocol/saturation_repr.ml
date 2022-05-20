(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2020 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

type _ t = Int63.t

type mul_safe

type may_saturate

let may_saturate : _ t -> may_saturate t = fun x -> x

let to_int63 x = x

let zero = Int63.zero

let one = Int63.one

let to_int x = Int63.to_int x

let ( < ) : _ t -> _ t -> bool = Compare.Int63.( < )

let ( <= ) : _ t -> _ t -> bool = Compare.Int63.( <= )

let ( > ) : _ t -> _ t -> bool = Compare.Int63.( > )

let ( >= ) : _ t -> _ t -> bool = Compare.Int63.( >= )

let ( = ) : _ t -> _ t -> bool = Compare.Int63.( = )

let equal = ( = )

let ( <> ) : _ t -> _ t -> bool = Compare.Int63.( <> )

let max : _ t -> _ t -> _ t = fun x y -> if x >= y then x else y

let min : _ t -> _ t -> _ t = fun x y -> if x >= y then y else x

let compare : _ t -> _ t -> int = Compare.Int63.compare

let saturated = Int63.max_int

let of_int_opt t =
  let t = Int63.of_int t in
  if t >= zero && t < saturated then Some t else None

let of_int63_opt t = if t >= zero && t < saturated then Some t else None

let of_z_opt z =
  match Z.to_int z with int -> of_int_opt int | exception Z.Overflow -> None

let to_z x = Z.of_int64 (Int63.to_int64 x)

let saturate_if_undef = function None -> saturated | Some x -> x

let safe_int x = of_int_opt x |> saturate_if_undef

let safe_int63 x = of_int63_opt x |> saturate_if_undef

let numbits x =
  let x = ref x and n = ref 0 in
  (let y = Int63.shift_right_logical !x 32 in
   if y <> zero then (
     n := !n + 32 ;
     x := y)) ;
  (let y = Int63.shift_right_logical !x 16 in
   if y <> zero then (
     n := !n + 16 ;
     x := y)) ;
  (let y = Int63.shift_right_logical !x 8 in
   if y <> zero then (
     n := !n + 8 ;
     x := y)) ;
  (let y = Int63.shift_right_logical !x 4 in
   if y <> zero then (
     n := !n + 4 ;
     x := y)) ;
  (let y = Int63.shift_right_logical !x 2 in
   if y <> zero then (
     n := !n + 2 ;
     x := y)) ;
  if Int63.shift_right_logical !x 1 <> zero then !n + 2
  else !n + Int63.to_int !x

let safe_limit = Int63.shift_left one 31

let small_enough z = z < safe_limit

let mul_safe x = if small_enough x then Some x else None

let mul_safe_exn x =
  if small_enough x then x
  else
    failwith
      (Format.sprintf
         "mul_safe_exn: %s must be below %s"
         (Int63.to_string x)
         (Int63.to_string safe_limit))

let mul_safe_of_int_exn x =
  Option.bind (of_int_opt x) mul_safe |> function
  | None ->
      failwith
        (Format.sprintf
           "mul_safe_of_int_exn: %d must be below %s"
           x
           (Int63.to_string safe_limit))
  | Some x -> x

(* If [x] is positive, shifting to the right will produce a number
   which is positive and is less than [x]. *)
let shift_right x y = Int63.shift_right_logical x y

let shift_left x y =
  if Int63.shift_right saturated y < x then saturated else Int63.shift_left x y

let mul x y =
  (* assert (x >= 0 && y >= 0); *)
  if x = zero then zero
  else if small_enough x && small_enough y then Int63.mul x y
  else if Compare.Int63.(y > Int63.div saturated x) then saturated
  else Int63.mul x y

let mul_fast x y = Int63.mul x y

let scale_fast x y =
  if x = zero then zero
  else if small_enough y then Int63.mul x y
  else if Compare.Int63.(y > Int63.div saturated x) then saturated
  else Int63.mul x y

let add x y =
  let z = Int63.add x y in
  if Compare.Int63.(z >= zero) then z else saturated

let succ x = add one x

let sub x y = Compare.Int63.max (Int63.sub x y) zero

let sub_opt x y =
  let s = Int63.sub x y in
  if Compare.Int63.(s >= zero) then Some s else None

(* Notice that Z.erem does not behave as mod on negative numbers.
   Fortunately, the inhabitant of [t] are non-negative. *)
let erem x y = Int63.rem x y

let ediv x y = Int63.div x y

let sqrt x =
  match of_int63_opt x with
  | None -> saturated
  | Some x -> x |> to_z |> Z.sqrt |> Z.to_int |> Int63.of_int

let t_to_z_exn z =
  match of_z_opt z with
  | None ->
      (* since the encoding is applied to values of type [t]. *) assert false
  | Some x -> x

let z_encoding = Data_encoding.(check_size 9 (conv to_z t_to_z_exn z))

let n_encoding = Data_encoding.(check_size 9 (conv to_z t_to_z_exn n))

let pp fmt x = Format.pp_print_string fmt (Int63.to_string x)
