(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

include Internal_event.Simple

let section = Events.section @ ["tracer"]

let read_line =
  declare_2
    ~section
    ~name:"call_tracer_read_line"
    ~msg:"Call tracer read a line {line} of tx {tx}"
    ~level:Debug
    ("line", Data_encoding.n)
    ("tx", Data_encoding.string)

let tracer_input =
  declare_1
    ~section
    ~name:"tracer_input"
    ~msg:"Tracer with input {inputs} "
    ~level:Debug
    ("inputs", Data_encoding.string)

let pp_stropt ppf str =
  Format.fprintf ppf "%s" (Option.value str ~default:"None")

let pp_sep ppf () = Format.fprintf ppf "; "

let calltracer_failure =
  declare_2
    ~section
    ~name:"calltracer_failure"
    ~msg:"Call tracer failed for tx {tx}: {errors}"
    ~level:Error
    ~pp1:(Format.pp_print_list ~pp_sep pp)
    ~pp2:pp_stropt
    ("errors", Data_encoding.list error_encoding)
    ("tx", Data_encoding.option Data_encoding.string)

let calltracer_exn =
  declare_2
    ~section
    ~name:"calltracer_exn"
    ~msg:"Call tracer encountered an exception when tracing tx {tx}: {exn}"
    ~level:Error
    ~pp2:pp_stropt
    ("exn", Data_encoding.string)
    ("tx", Data_encoding.option Data_encoding.string)

let read_line = emit read_line

let tracer_input config = emit tracer_input config

let calltracer_failure = emit calltracer_failure

let calltracer_exn = emit calltracer_exn
