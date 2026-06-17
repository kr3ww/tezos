(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Benchmarking
    -------
    Component:    Lib_bees task workers
    Invocation:   dune exec benchmark/bench_fractal.exe
    Subject:      Benchmark for [Lib_bees] (task worker)

    -------
    PC infos :
    -------
    CPU: Intel Core i7-9700K
    RAM: 32 GB
    OS: Ubuntu 20.04

*)

module Task_worker =
  Tezos_bees.Task_worker.Make
    (Bees_encoding)
    (Stderr_event.Make (Bees_encoding))

(* compares the execution time of a fractal computation on a single domain vs multiple domains *)

let mandelbrot c n =
  let rec aux z n =
    (* Printf.eprintf "n=%d\n%!" n ; *)
    if n = 0 then true
    else if Complex.norm z > 2.0 then false
    else aux (Complex.add (Complex.mul z z) c) (n - 1)
  in
  aux Complex.zero n

let is_mandelbrot c max_iter =
  let rec aux c n =
    if n = max_iter then true
    else if mandelbrot c n then aux c (n + 1)
    else false
  in
  aux c 0

let color_screen max_iter =
  let width = 800 in
  let height = 800 in
  let x_min = -2.0 in
  let x_max = 1.0 in
  let y_min = -1.5 in
  let y_max = 1.5 in
  for x = 0 to width - 1 do
    for y = 0 to height - 1 do
      let c_re =
        x_min +. (float_of_int x /. float_of_int width *. (x_max -. x_min))
      in
      let c_im =
        y_min +. (float_of_int y /. float_of_int height *. (y_max -. y_min))
      in
      let c = Complex.{re = c_re; im = c_im} in
      if is_mandelbrot c max_iter then Graphics.set_color Graphics.black
      else Graphics.set_color Graphics.white ;
      Graphics.plot x y
    done
  done

let () = Printf.eprintf "is_mandelbrot: %b\n" (is_mandelbrot Complex.one 1000)

let () =
  Graphics.open_graph " 800x800" ;
  Graphics.set_color Graphics.black ;
  (* Graphics.auto_synchronize false ; *)
  (* désactive le flush immédiat *)
  color_screen 100 ;
  (* Graphics.synchronize () ; *)
  (* flush tout d'un coup *)
  while true do
    ()
  done
