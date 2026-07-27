(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Make
    (Encoding : Worker_tools.ENCODING)
    (Event : Worker_tools.EVENT with type 'a encoding = 'a Encoding.t) =
struct
  let section = ["bees"; "task_worker"]

  let shutdown_enter =
    Event.declare_0
      ~section
      ~name:"task_worker_shutdown_enter"
      ~msg:"task worker shutdown: enter"
      ~level:Debug
      ()

  let shutdown_exit =
    Event.declare_0
      ~section
      ~name:"task_worker_shutdown_exit"
      ~msg:"task worker shutdown: exit"
      ~level:Debug
      ()

  let worker_launch_failed =
    Event.declare_2
      ~section
      ~name:"task_worker_launch_failed"
      ~msg:"worker launch failed with {error} (domains={domains})"
      ~level:Error
      ("error", Encoding.string)
      ("domains", Encoding.int)

  let worker_retrying =
    Event.declare_1
      ~section
      ~name:"task_worker_retrying"
      ~msg:"retrying with {domains} domains"
      ~level:Info
      ("domains", Encoding.int)

  let worker_launch_degraded =
    Event.declare_2
      ~section
      ~name:"task_worker_launch_degraded"
      ~msg:
        "worker launch succeeded with reduced capacity: requested {requested} \
         domains, running with {actual} domains"
      ~level:Warning
      ("requested", Encoding.int)
      ("actual", Encoding.int)

  let task_launch_failed =
    Event.declare_1
      ~section
      ~name:"task_worker_enqueue_failed"
      ~msg:"failed to enqueue task: {error}"
      ~level:Error
      ("error", Encoding.string)

  let promise_double_resolution_detected =
    Event.declare_2
      ~section
      ~name:"task_worker_promise_double_resolution"
      ~msg:
        "promise double resolution while launching worker: {error}\n{backtrace}"
      ~level:Error
      ("error", Encoding.string)
      ("backtrace", Encoding.string)

  let emit = Event.emit

  let emit__dont_wait__use_with_care = Event.emit__dont_wait__use_with_care
end
