(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Level B bake-off — Monolith driver, AFL-coverage-guided variant,
    non-persistent (fork-exec) mode.

    Same input protocol and bitmap as [stateful_monolith_afl.ml]
    (1 byte code + 4 bytes param per step, [step_budget] steps),
    but no [AflPersistent.run] wrapper.  AFL's fork-server forks a
    fresh child per input; each child runs [main] once and exits.

    Trade-off vs persistent: throughput drops (per-input OCaml init
    cost), but per-input bitmap stability is much higher because
    proto_alpha module state cannot accumulate across inputs. *)

let () = Coverage_probe.force_enable ()

let step_budget = 50

let bytes_per_step = 5

let bytes_per_scenario = step_budget * bytes_per_step

let read_scenario () =
  let buf = Bytes.create bytes_per_scenario in
  try
    really_input stdin buf 0 bytes_per_scenario ;
    Some buf
  with End_of_file -> None

let decode_bytes bytes =
  let n = Bytes.length bytes / bytes_per_step in
  let rec loop acc i =
    if i >= n then List.rev acc
    else
      let code = Char.code (Bytes.get bytes (i * bytes_per_step)) in
      let b0 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 1)) in
      let b1 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 2)) in
      let b2 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 3)) in
      let b3 = Char.code (Bytes.get bytes ((i * bytes_per_step) + 4)) in
      let param = (b0 lsl 24) lor (b1 lsl 16) lor (b2 lsl 8) lor b3 in
      loop ((code, param) :: acc) (i + 1)
  in
  loop [] 0

let () =
  match read_scenario () with
  | None -> ()
  | Some bytes ->
      let codes = decode_bytes bytes in
      ignore (Bakeoff_stateful.run_scenario Bakeoff_stateful.fixed_specs codes)
