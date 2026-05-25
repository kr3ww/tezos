(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Replay every input file from an AFL corpus directory through the
    stateful conformance harness, accumulating the 9-dimensional
    equivalence-class probe.  Report total distinct classes reached.
    This lets us compare Monolith-AFL's coverage (as eq_classes) on
    the same metric as the Monolith-random run. *)

let () = Coverage_probe.force_enable ()

let step_budget = 50

let bytes_per_step = 5

let corpus_dir =
  if Array.length Sys.argv > 1 then Sys.argv.(1)
  else "/tmp/afl_findings/default/queue"

let read_bytes path =
  let ic = open_in_bin path in
  let len = in_channel_length ic in
  let buf = Bytes.create len in
  really_input ic buf 0 len ;
  close_in ic ;
  buf

let decode_bytes bytes =
  let n = min step_budget (Bytes.length bytes / bytes_per_step) in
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
  let files = Sys.readdir corpus_dir in
  Array.sort compare files ;
  let replayed = ref 0 in
  let failed = ref 0 in
  let start = Unix.gettimeofday () in
  Array.iter
    (fun name ->
      if String.length name >= 3 && String.sub name 0 3 = "id:" then
        let path = Filename.concat corpus_dir name in
        let bytes = read_bytes path in
        if Bytes.length bytes >= bytes_per_step then (
          let codes = decode_bytes bytes in
          if
            not
              (Bakeoff_stateful.run_scenario Bakeoff_stateful.fixed_specs codes)
          then incr failed ;
          incr replayed))
    files ;
  let elapsed = Unix.gettimeofday () -. start in
  Printf.printf
    "{\"tool\":\"Monolith-AFL (corpus \
     replay)\",\"iter\":%d,\"time_s\":%.3f,\"divergences\":%d,\"eq_classes\":%d}\n"
    !replayed
    elapsed
    !failed
    (Coverage_probe.distinct_classes ())
