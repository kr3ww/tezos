(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

include Internal_event.Simple

let section = Events.section @ ["sqlite_compression"]

let pp_size fmt bytes =
  let abs = Float.abs bytes in
  if abs < 1024. then Format.fprintf fmt "%+.0f B" bytes
  else if abs < 1024. *. 1024. then
    Format.fprintf fmt "%+.1f kB" (bytes /. 1024.)
  else if abs < 1024. *. 1024. *. 1024. then
    Format.fprintf fmt "%+.1f MB" (bytes /. (1024. *. 1024.))
  else Format.fprintf fmt "%+.2f GB" (bytes /. (1024. *. 1024. *. 1024.))

let setup_column =
  declare_2
    ~section
    ~name:"compression_setup_column"
    ~msg:"enabling transparent compression on {table}.{column}"
    ~level:Notice
    ("table", Data_encoding.string)
    ("column", Data_encoding.string)

let config_updated =
  declare_2
    ~section
    ~name:"compression_config_updated"
    ~msg:"updated compression config for {table}.{column}"
    ~level:Notice
    ("table", Data_encoding.string)
    ("column", Data_encoding.string)

let progress_entry_encoding =
  let open Data_encoding in
  conv
    (fun ((table, column), pct) -> (table, column, pct))
    (fun (table, column, pct) -> ((table, column), pct))
    (obj3 (req "table" string) (req "column" string) (req "progress" float))

let pp_progress_entry fmt ((table, column), pct) =
  Format.fprintf fmt "%s.%s: %.0f%%" table column (pct *. 100.)

let pp_progress_list fmt entries =
  Format.pp_print_list
    ~pp_sep:(fun fmt () -> Format.fprintf fmt ", ")
    pp_progress_entry
    fmt
    entries

let progress =
  declare_2
    ~section
    ~name:"compression_progress"
    ~msg:"compression in progress ({elapsed}): {progress}"
    ~level:Notice
    ("elapsed", Time.System.Span.encoding)
    ~pp1:Time.System.Span.pp_hum
    ("progress", Data_encoding.list progress_entry_encoding)
    ~pp2:pp_progress_list

let compression_start =
  declare_0
    ~section
    ~name:"compression_start"
    ~msg:"starting compression of existing data"
    ~level:Notice
    ()

let loop_done =
  declare_1
    ~section
    ~name:"compression_loop_done"
    ~msg:"compression loop completed in {elapsed}"
    ~level:Notice
    ("elapsed", Time.System.Span.encoding)
    ~pp1:Time.System.Span.pp_hum

let vacuum_start =
  declare_0
    ~section
    ~name:"compression_vacuum_start"
    ~msg:"starting vacuum to reclaim space"
    ~level:Notice
    ()

let vacuum_done =
  declare_1
    ~section
    ~name:"compression_vacuum_done"
    ~msg:"vacuum completed in {elapsed}"
    ~level:Notice
    ("elapsed", Time.System.Span.encoding)
    ~pp1:Time.System.Span.pp_hum

let migration_done =
  declare_2
    ~section
    ~name:"compression_migration_done"
    ~msg:
      "compression migration completed in {elapsed}, size change: {size_diff}"
    ~level:Notice
    ("elapsed", Time.System.Span.encoding)
    ~pp1:Time.System.Span.pp_hum
    ("size_diff", Data_encoding.float)
    ~pp2:pp_size

let skipped =
  declare_0
    ~section
    ~name:"compression_skipped"
    ~msg:"all columns are fully compressed, nothing to do"
    ~level:Notice
    ()

let not_enabled_error =
  declare_0
    ~section
    ~name:"compression_not_enabled_error"
    ~msg:
      "database has compressed columns but sqlite_compression feature flag is \
       not enabled. Enable the flag or restore from an uncompressed backup."
    ~level:Fatal
    ()

let maintenance_error =
  declare_1
    ~section
    ~name:"compression_maintenance_error"
    ~msg:"incremental compression maintenance failed: {errors}"
    ~level:Error
    ("errors", Events.trace_encoding)
    ~pp1:pp_print_trace

let maintenance_done =
  declare_1
    ~section
    ~name:"compression_maintenance_done"
    ~msg:"incremental compression maintenance completed in {elapsed}"
    ~level:Info
    ("elapsed", Time.System.Span.encoding)
    ~pp1:Time.System.Span.pp_hum

let inline_compression_active =
  declare_0
    ~section
    ~name:"compression_inline_active"
    ~msg:
      "all dictionaries trained, inline compression active — worker not needed"
    ~level:Notice
    ()

let worker_shutdown_dicts_trained =
  declare_0
    ~section
    ~name:"compression_worker_shutdown_dicts_trained"
    ~msg:"all dictionaries trained, shutting down compression worker"
    ~level:Notice
    ()

let worker_started =
  declare_1
    ~section
    ~name:"compression_worker_started"
    ~msg:"compression worker started (db_load={db_load})"
    ~level:Notice
    ("db_load", Data_encoding.float)
