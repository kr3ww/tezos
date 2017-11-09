
let log_depth = 4 (* Must be larger than 1 to record anything useful *)

type 'a u = {
  name : string option;
  wakener : 'a Lwt.u;
}

type kind =
  | Exn of exn
  | Value

type event = {
  name : string option;
  kind : kind;
  kind_name : string;
  backtrace : Printexc.raw_backtrace;
}
type log_buffer = {
  events : event Queue.t; (* Turn that into a ring buffer if it is too slow *)
  mutable max_length : int;
  mutable count : int;
}

let buffer = {
  events = Queue.create ();
  max_length = 10000;
  count = 0;
}

let clear buffer =
  while Queue.length buffer.events > buffer.max_length do
    ignore (Queue.pop buffer.events : event)
  done

let push buffer event =
  buffer.count <- buffer.count + 1;
  Queue.push event buffer.events;
  clear buffer

let set_length buffer max_length =
  buffer.max_length <- max_length;
  clear buffer

module Overrider = struct
  type nonrec 'a u = 'a u

  let wait ?name () =
    let wait, wakener = Lwt.wait () in
    wait, { name; wakener }

  let task ?name () =
    let wait, wakener = Lwt.task () in
    wait, { name; wakener }

  let add_task_r _seq =
    failwith "not implemented add_task_r"

  let add_task_l _seq =
    failwith "not implemented add_task_l"

  let wakeup (u : 'a u) (v : 'a) =
    (* We cannot factorize it out in a function because it would appear
       in the backtrace *)
    let backtrace = Printexc.get_callstack log_depth in
    let event = {
      name = u.name;
      kind = Value;
      kind_name = "wakeup";
      backtrace
    } in
    push buffer event;
    Lwt.wakeup u.wakener v

  let wakeup_exn (u : 'a u) (exn : exn) =
    let backtrace = Printexc.get_callstack log_depth in
    let event = {
      name = u.name;
      kind = Exn exn;
      kind_name = "wakeup_exn";
      backtrace
    } in
    push buffer event;
    Lwt.wakeup_exn u.wakener exn

  let wakeup_later (u : 'a u) (v : 'a) =
    let backtrace = Printexc.get_callstack log_depth in
    let event = {
      name = u.name;
      kind = Value;
      kind_name = "wakeup_later";
      backtrace
    } in
    push buffer event;
    Lwt.wakeup_later u.wakener v

  let wakeup_later_exn (u : 'a u) (exn : exn) =
    let backtrace = Printexc.get_callstack log_depth in
    let event = {
      name = u.name;
      kind = Exn exn;
      kind_name = "wakeup_later_exn";
      backtrace
    } in
    push buffer event;
    Lwt.wakeup_later_exn u.wakener exn

  let wakeup_result (u : 'a u) (result : 'a Lwt.result) =
    let backtrace = Printexc.get_callstack log_depth in
    let kind =
      match result with
      | Error exn -> Exn exn
      | Ok _ -> Value
    in
    let event = {
      name = u.name;
      kind;
      kind_name = "wakeup_result";
      backtrace
    } in
    push buffer event;
    Lwt.wakeup_result u.wakener result

  let wakeup_later_result (u : 'a u) (result : 'a Lwt.result) =
    let backtrace = Printexc.get_callstack log_depth in
    let kind =
      match result with
      | Error exn -> Exn exn
      | Ok _ -> Value
    in
    let event = {
      name = u.name;
      kind;
      kind_name = "wakeup_later_result";
      backtrace
    } in
    push buffer event;
    Lwt.wakeup_later_result u.wakener result

  let waiter_of_wakener u = Lwt.waiter_of_wakener u.wakener

end

let enabled =
  match String.lowercase_ascii (Sys.getenv "LWT_TRACING") with
  | exception _ -> true
  | "no" | "off" -> false
  | _ -> true

module type Overrider = sig
  include module type of Lwt (* type 'a u was redefined *)
  with type 'a t = 'a Lwt.t
   and type 'a result = 'a Lwt.result
   and type 'a key = 'a Lwt.key

  val wait : ?name:string -> unit -> 'a Lwt.t * 'a u
  val task : ?name:string -> unit -> 'a t * 'a u
end

module Override = struct
  type 'a x = 'a Lwt.u
  module Lwt_with_renaming =
    (Lwt : module type of Lwt
     with type 'a u := 'a x
      and type 'a t = 'a Lwt.t
      and type 'a result = 'a Lwt.result
      and type 'a key = 'a Lwt.key)
  module Tracing_Lwt : Overrider = struct
    include Lwt_with_renaming
    include Overrider
  end
  module Default_Lwt : Overrider = struct
    include Lwt
    let wait ?name:_ = wait
    let task ?name:_ = task
  end
  let tracing = (module Tracing_Lwt : Overrider)
  let default = (module Default_Lwt : Overrider)
  let overrider =
    if enabled then
      tracing
    else
      default
  module Lwt = (val overrider)
end

let set_length max_length =
  set_length buffer max_length

let print_backtrace out backtrace =
  let first_skipped = ref false in
  let print_slot slot =
    let loc = Printexc.Slot.location slot in
    match loc with
    | None ->
        if not (Printexc.Slot.is_raise slot) then
          output_string out "  unknown location\n"
    | Some l ->
        Printf.fprintf out
          "  File \"%s\"%s, line %d, characters %d-%d\n"
          l.filename
          (if Printexc.Slot.is_inline slot then " (inlined)" else "")
          l.line_number l.start_char l.end_char
  in

  (* Iterate over inlined frames *)
  let rec iter_raw_backtrace_slot slot =
    (* We skip the first stack frame because that's the tracing function *)
    if !first_skipped then
      print_slot (Printexc.convert_raw_backtrace_slot slot)
    else
      first_skipped := true;
    match Printexc.get_raw_backtrace_next_slot slot with
    | None -> ()
    | Some slot -> iter_raw_backtrace_slot slot
  in

  (* Iterate over stack frames. *)
  for i = 0 to Printexc.raw_backtrace_length backtrace - 1 do
    iter_raw_backtrace_slot (Printexc.get_raw_backtrace_slot backtrace i)
  done

let print_trace out =
  let print_event event =
    (match event.name with
     | None ->
         output_string out "unnamed waiter\n"
     | Some name ->
         output_string out "waiter: ";
         output_string out name;
         output_char out '\n');
    Printf.fprintf out "wakener: %s\n" event.kind_name;
    (match event.kind with
     | Exn exn ->
         Printf.fprintf out "exception: %s\n" (Printexc.to_string exn)
     | Value -> ());
    print_backtrace out event.backtrace;
    output_char out '\n';
  in
  Printf.fprintf out "events generated: %i\n" buffer.count;
  Queue.iter print_event buffer.events;
  flush out

let dump_trace () =
  let tmp_filename, tmp = Filename.open_temp_file "tezos_lwt_trace" ".log" in
  print_trace tmp;
  close_out tmp;
  tmp_filename
