(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2023 Marigold, <contact@marigold.dev>                       *)
(* Copyright (c) 2024 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** File format for output. *)
type file_format = Plain_text | Json | Txt_and_json

(** Memory driver allowing building intermediate reports with purpose
    of being included in external reports or manipulated directly. *)
val headless : Profiler.lod Profiler.driver

(** Merges two lists of node_data.
    If the lists overlap in time, it combines the data appropriately.
    Otherwise, it concatenates the lists. *)
val merge_data_lists :
  Profiler.node_data list ->
  Profiler.node_data list ->
  float ->
  Profiler.node_data list

val pp_line :
  int ->
  Format.formatter ->
  string ->
  Profiler.time ->
  Profiler.time ->
  Profiler.node_data trace ->
  Profiler.span ->
  int ->
  float ->
  int

(** Driver printing its report to a file whenever a toplevel section
    ends. *)
val auto_write_to_txt_file : (string * Profiler.lod * int) Profiler.driver

val auto_write_to_json_file : (string * Profiler.lod * int) Profiler.driver

val auto_write_to_txt_and_json_file :
  (string * Profiler.lod * int) Profiler.driver

val auto_write_to_file :
  file_format -> (string * Profiler.lod * int) Profiler.driver

(* Config is a colon-separated string containing:
   - lod
   - milliseconds - timeslot size and desired max aggragation range
   - file format - txt, json, txt_and_json
   - output folder *)
val parse_profiling_config :
  string -> string -> Profiler.lod option * file_format * int * string
