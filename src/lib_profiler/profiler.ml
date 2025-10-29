(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

type metadata = (string * string) list

type id = string * metadata

type ids = string list * metadata

module IdMap = Map.Make (struct
  type t = id

  let compare = Stdlib.compare
end)

type time = {wall : float; cpu : float option}

type span = Span of time

type verbosity = Notice | Info | Debug

let pp_verbosity ppf v =
  Format.fprintf
    ppf
    "%s"
    (match v with Notice -> "Notice" | Info -> "Info" | Debug -> "Debug")

type options = {cpu : bool option; debugging : bool; verbosity : verbosity}

let pp_options ppf {cpu; verbosity; _} =
  Format.fprintf
    ppf
    "{cpu: %a; verbosity: %a}"
    Format.(
      pp_print_option
        ~none:(fun ppf () -> Format.fprintf ppf "None")
        pp_print_bool)
    cpu
    pp_verbosity
    verbosity

let options ?(verbosity = Notice) ?cpu ?(debugging = false) () =
  {verbosity; cpu; debugging}

let cpu_profiling_env_var =
  match Sys.getenv "CPU_PROFILING" with
  | "true" -> `Force true
  | "false" -> `Force false
  | "default_true" -> `Default true
  | "default_false" -> `Default false
  | _ -> `Default true
  | exception Not_found -> `Default true

let compute_cpu ~options =
  match cpu_profiling_env_var with
  | `Force b ->
      if options.debugging then Format.eprintf "compute_cpu: Force %b@." b ;
      b
  | `Default b ->
      let res = Option.value options.cpu ~default:b in
      if options.debugging then
        Format.eprintf
          "compute_cpu: Default %b(is some: %b)@."
          res
          (Option.is_some options.cpu) ;
      res

let zero_time ~options =
  Span
    (if compute_cpu ~options then {wall = 0.; cpu = Some 0.}
     else {wall = 0.; cpu = None})

let both_option op o1 o2 =
  match (o1, o2) with
  | Some v1, Some v2 -> Some (op v1 v2)
  | None, Some _ | Some _, None | None, None -> None

let ( +* ) {wall = walla; cpu = cpua} {wall = wallb; cpu = cpub} =
  {wall = walla +. wallb; cpu = both_option ( +. ) cpua cpub}

let ( -* ) {wall = walla; cpu = cpua} {wall = wallb; cpu = cpub} =
  {wall = walla -. wallb; cpu = both_option ( -. ) cpua cpub}

type aggregated_node = {
  count : int;
  total : span;
  children : aggregated_node IdMap.t;
  node_verbosity : verbosity;
}

type seq_item = {
  start : time;
  duration : span;
  contents : report;
  item_verbosity : verbosity;
}

and report = {
  aggregated : aggregated_node IdMap.t;
  recorded : (id * seq_item) list;
}

let time_encoding =
  let open Data_encoding in
  conv
    (fun {wall; cpu} -> (wall, cpu))
    (fun (wall, cpu) -> {wall; cpu})
    (obj2 (req "wall" float) (req "cpu" (option float)))

let span_encoding =
  let open Data_encoding in
  conv (fun (Span t) -> t) (fun t -> Span t) time_encoding

let verbosity_encoding =
  let open Data_encoding in
  string_enum [("notice", Notice); ("info", Info); ("debug", Debug)]

let id_encoding =
  let open Data_encoding in
  tup2 string (list @@ tup2 string string)

let aggregated_encoding =
  let open Data_encoding in
  mu
    "aggregated"
    ~title:"aggregated"
    ~description:"Aggregated node"
    (fun aggregated_encoding ->
      conv
        IdMap.bindings
        (fun l -> IdMap.of_seq (List.to_seq l))
        (list
           (merge_objs
              (obj1 (req "name" id_encoding))
              (conv
                 (fun {count; total; children; node_verbosity} ->
                   (count, total, children, node_verbosity))
                 (fun (count, total, children, node_verbosity) ->
                   {count; total; children; node_verbosity})
                 (obj4
                    (req "count" int31)
                    (req "total" span_encoding)
                    (dft "children" aggregated_encoding IdMap.empty)
                    (req "verbosity" verbosity_encoding))))))

let recorded_encoding report_encoding =
  let open Data_encoding in
  list
    (conv
       (fun (n, {start; duration; contents; item_verbosity}) ->
         (n, start, duration, contents, item_verbosity))
       (fun (n, start, duration, contents, item_verbosity) ->
         (n, {start; duration; contents; item_verbosity}))
       (obj5
          (req "name" id_encoding)
          (req "start" time_encoding)
          (req "duration" span_encoding)
          (req "report" report_encoding)
          (req "verbosity" verbosity_encoding)))

let report_encoding =
  let open Data_encoding in
  mu "report" ~title:"report" ~description:"Report node" (fun report_encoding ->
      conv
        (fun {aggregated; recorded} -> (aggregated, recorded))
        (fun (aggregated, recorded) -> {aggregated; recorded})
        (obj2
           (req "aggregated" aggregated_encoding)
           (req "recorded" (recorded_encoding report_encoding))))

type (_, _) kind = ..

type view = View : ('config, 'state) kind -> view

module type DRIVER = sig
  type config

  type state

  val kind : (config, state) kind

  val encoding_case : view Data_encoding.case

  val create : config -> state

  val time : options:options -> state -> time

  val record : options:options -> state -> id -> unit

  val aggregate : options:options -> state -> id -> unit

  val stop : options:options -> state -> unit

  val stamp : options:options -> state -> id -> unit

  val mark : options:options -> state -> ids -> unit

  val span : options:options -> state -> span -> ids -> unit

  val inc : options:options -> state -> report -> unit

  val report : options:options -> state -> report option

  val close : state -> unit
end

type 'a driver = (module DRIVER with type config = 'a)

module type INSTANCE = sig
  module Driver : DRIVER

  val state : Driver.state

  val id : int

  val report_task : (report Lwt.t * report Lwt.u) option ref
end

type instance = (module INSTANCE)

let ids = ref 0

let instance (type a) (module D : DRIVER with type config = a) (config : a) =
  let state = D.create config in
  let module I = struct
    module Driver = D

    let state = state

    let id =
      incr ids ;
      !ids

    let report_task = ref None
  end in
  (module I : INSTANCE)

let time ~options (module I : INSTANCE) = I.Driver.time ~options I.state

let close (module I : INSTANCE) = I.Driver.close I.state

type profiler = (int, instance) Stdlib.Hashtbl.t

let may_wakeup_report ~options (module I : INSTANCE) =
  match !I.report_task with
  | Some (_, u) -> (
      match I.Driver.report ~options I.state with
      | None -> ()
      | Some r ->
          Lwt.wakeup_later u r ;
          I.report_task := None)
  | None -> ()

let report_s (module I : INSTANCE) =
  match !I.report_task with
  | Some (t, _) -> t
  | None ->
      let t, u = Lwt.task () in
      I.report_task := Some (t, u) ;
      t

let plug p ((module I : INSTANCE) as i) = Stdlib.Hashtbl.replace p I.id i

let unplug p (module I : INSTANCE) = Stdlib.Hashtbl.remove p I.id

let close_and_unplug p i =
  close i ;
  unplug p i

let plugged p = List.of_seq (Stdlib.Hashtbl.to_seq_values p)

let close_and_unplug_all p =
  Stdlib.Hashtbl.iter (fun _ i -> close_and_unplug p i) p

let iter ~options ?(name = "no name") (p : profiler) f =
  if options.debugging then
    Format.eprintf "Calling %s with %a@." name pp_options options ;
  Stdlib.Hashtbl.iter
    (fun _ i ->
      let r = f i in
      may_wakeup_report ~options i ;
      r)
    p

let record ~options p id =
  iter ~options ~name:"record" p (fun (module I) ->
      I.Driver.record ~options I.state id)

let aggregate ~options p id =
  iter ~options ~name:"aggregate" p (fun (module I) ->
      I.Driver.aggregate ~options I.state id)

let stamp ~options p ids =
  iter ~options ~name:"stamp" p (fun (module I) ->
      I.Driver.stamp ~options I.state ids)

let mark ~options p ids =
  iter ~options ~name:"mark" p (fun (module I) ->
      I.Driver.mark ~options I.state ids)

let span ~options p d ids =
  iter ~options ~name:"span" p (fun (module I) ->
      I.Driver.span ~options I.state d ids)

let inc ~options p report =
  iter ~options ~name:"inc" p (fun (module I) ->
      I.Driver.inc ~options I.state report)

let report ~options (module I : INSTANCE) = I.Driver.report ~options I.state

let stop ~options p =
  iter ~options ~name:"stop" p (fun (module I) ->
      I.Driver.stop ~options I.state)

let section ~options p start id f =
  start p id ;
  let r = try Ok (f ()) with exn -> Error exn in
  stop ~options p ;
  match r with Ok r -> r | Error exn -> raise exn

let record_f ~options p id f =
  section ~options p (fun p -> record ~options p) id f

let aggregate_f ~options p id f =
  section ~options p (fun p -> aggregate ~options p) id f

let span_f ~options p ids f =
  let is = plugged p in
  let t0s = List.map (fun i -> (i, time ~options i)) is in
  let r = try Ok (f ()) with exn -> Error exn in
  List.iter
    (fun (((module I : INSTANCE) as i), t0) ->
      let t = time ~options i in
      I.Driver.span ~options I.state (Span (t -* t0)) ids)
    t0s ;
  match r with Ok r -> r | Error exn -> raise exn

let section_s ~options p start id f =
  start p id ;
  Lwt.catch
    (fun () ->
      Lwt.bind (f ()) (fun r ->
          stop ~options p ;
          Lwt.return r))
    (fun exn ->
      stop ~options p ;
      Lwt.fail exn)

let record_s ~options p id f =
  section_s ~options p (fun p -> record ~options p) id f

let aggregate_s ~options p id f =
  section_s ~options p (fun p -> aggregate ~options p) id f

let span_s ~options p ids f =
  let is = plugged p in
  let t0s = List.map (fun i -> (i, time ~options i)) is in
  Lwt.catch
    (fun () ->
      Lwt.bind (f ()) (fun r ->
          List.iter
            (fun (((module I : INSTANCE) as i), t0) ->
              let t = time ~options i in
              I.Driver.span ~options I.state (Span (t -* t0)) ids)
            t0s ;
          Lwt.return r))
    (fun exn ->
      List.iter
        (fun (((module I : INSTANCE) as i), t0) ->
          let t = time ~options i in
          I.Driver.span ~options I.state (Span (t -* t0)) ids)
        t0s ;
      Lwt.fail exn)

let unplugged () = Stdlib.Hashtbl.create 10

let main = unplugged ()

module type GLOBAL_PROFILER = sig
  type nonrec metadata = metadata

  type nonrec id = id

  type nonrec ids = ids

  type nonrec verbosity = verbosity = Notice | Info | Debug

  type nonrec options = options

  val options :
    ?verbosity:verbosity -> ?cpu:bool -> ?debugging:bool -> unit -> options

  val plug : instance -> unit

  val unplug : instance -> unit

  val close_and_unplug : instance -> unit

  val close_and_unplug_all : unit -> unit

  val plugged : unit -> instance list

  val record : options:options -> id -> unit

  val aggregate : options:options -> id -> unit

  val stop : options:options -> unit -> unit

  val stamp : options:options -> id -> unit

  val mark : options:options -> ids -> unit

  val span : options:options -> span -> ids -> unit

  val inc : options:options -> report -> unit

  val record_f : options:options -> id -> (unit -> 'a) -> 'a

  val record_s : options:options -> id -> (unit -> 'a Lwt.t) -> 'a Lwt.t

  val aggregate_f : options:options -> id -> (unit -> 'a) -> 'a

  val aggregate_s : options:options -> id -> (unit -> 'a Lwt.t) -> 'a Lwt.t

  val span_f : options:options -> ids -> (unit -> 'a) -> 'a

  val span_s : options:options -> ids -> (unit -> 'a Lwt.t) -> 'a Lwt.t
end

let wrap profiler =
  let module Wrapped = struct
    type nonrec metadata = metadata

    type nonrec id = id

    type nonrec ids = ids

    type nonrec verbosity = verbosity = Notice | Info | Debug

    type nonrec options = options

    let options = options

    let plug i = plug profiler i

    let unplug i = unplug profiler i

    let close_and_unplug i = close_and_unplug profiler i

    let close_and_unplug_all () = close_and_unplug_all profiler

    let plugged () = plugged profiler

    let record ~options id = record ~options profiler id

    let record_f ~options id f = record_f ~options profiler id f

    let record_s ~options id f = record_s ~options profiler id f

    let aggregate ~options id = aggregate ~options profiler id

    let aggregate_f ~options id f = aggregate_f ~options profiler id f

    let aggregate_s ~options id f = aggregate_s ~options profiler id f

    let stop ~options () = stop ~options profiler

    let stamp ~options id = stamp ~options profiler id

    let mark ~options ids = mark ~options profiler ids

    let span ~options d ids = span ~options profiler d ids

    let inc ~options r = inc ~options profiler r

    let span_f ~options ids f = span_f ~options profiler ids f

    let span_s ~options ids f = span_s ~options profiler ids f
  end in
  (module Wrapped : GLOBAL_PROFILER)

type 'a section_maker = 'a * metadata -> unit

let section_maker ?(verbosity = Notice) ~options equal to_string profiler :
    'a section_maker =
  let options = {options with verbosity} in
  let last = ref None in
  let () =
    at_exit (fun () -> Option.iter (fun _ -> stop ~options profiler) !last)
  in
  fun (id, metadata) ->
    match !last with
    | None ->
        record ~options profiler (to_string id, metadata) ;
        last := Some id
    | Some id' when equal id' id -> ()
    | Some _ ->
        stop ~options profiler ;
        record ~options profiler (to_string id, metadata) ;
        last := Some id
