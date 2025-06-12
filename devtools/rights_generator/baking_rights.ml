(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2021 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

let data_dir = "/home/julien/tezos-datadir/mainnet"

let blocks = 18_000_000

let iterations = [1; 10; 100; 1_000; 1_000_000]

let xp_params = List.map (fun i -> (blocks / i, i)) iterations

open Lwt_result_syntax
open Rights_generator

let compute_data () =
  let* bakers, _ =
    Yes_wallet_lib.load_bakers_public_keys
      ~active_bakers_only:true
      data_dir
      []
      []
  in

  let bakers_stake =
    List.map
      (fun (_alias, pkh, _pk, stake, _frozen_deposits, _unstake_frozen_deposits) ->
        (pkh, stake))
      bakers
  in
  List.iter_es
    (fun (chunk_size, iterations) ->
      let () =
        Format.printf
          "Computing rights. chunk size: %d, iterations %d.@."
          chunk_size
          iterations
      in
      let+ result = compute_rights ~chunk_size ~iterations ~bakers_stake in
      (* let*? seed = *)
      (*   Seed_repr.make_nonce (random ~size:Constants_repr.nonce_length) *)
      (* in *)
      dump_data ~chunk_size ~iterations result)
    xp_params

let () =
  Format.printf "début @." ;
  let argv = Array.to_list Sys.argv in
  List.iter print_endline argv ;
  (match argv with
  | [] -> (
      match Lwt_main.run (compute_data ()) with
      | Ok () -> Format.printf "The End.@."
      | Error err ->
          Format.eprintf "Failure %a@." Error_monad.pp_print_trace err)
  | _ :: "crunch" :: _ ->
      Format.printf "crunching" ;
      let open Analyse in
      List.iter
        (fun (chunks_size, iterations) ->
          Format.printf
            "crunch of chunks %d, %d iterations@."
            chunks_size
            iterations ;
          try
            load_data ~chunks_size ~iterations
            |> crunch_data ~chunks_size ~iterations
            |> print_crunched ~chunks_size ~iterations
          with _ -> Format.printf "crunch failed@.")
        xp_params
  | h :: t ->
      Format.printf "head:%s," h ;
      List.iter print_endline t) ;
  Gnuplot.close Plot.the_plot
