(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2023 Marigold, <contact@marigold.dev>                       *)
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

open Profiler

let time () = {wall = Unix.gettimeofday (); cpu = Sys.time ()}

type stack_item = {id : string; time : time; report : report; lod : lod}

type stack = Toplevel of report | Cons of stack_item * stack

type scope = {id : string; lod : lod; time : time}

type state = {stack : stack; scopes : scope list; max_lod : lod}

let get_wall (Span s) = s.wall

let empty max_lod =
  {
    stack = Toplevel {aggregated = StringMap.empty; recorded = []};
    scopes = [];
    max_lod;
  }

let aggregate state lod id =
  {state with scopes = {id; lod; time = time ()} :: state.scopes}

let record state lod id =
  if state.scopes <> [] then aggregate state lod id
  else
    let stack =
      Cons
        ( {
            id;
            time = time ();
            report = {recorded = []; aggregated = StringMap.empty};
            lod;
          },
          state.stack )
    in
    {state with stack}

let rec normalize_list (l : node_data list) (max_range : float) : node_data list
    =
  match l with
  | [] -> l
  | _ :: [] -> l
  | a :: b :: tail ->
      if a.start.wall >= b.finish.wall then
        a :: normalize_list (b :: tail) max_range
      else merge_data_lists [a] (b :: tail) max_range

and merge_data_lists (list_b : node_data list) (list_a : node_data list)
    (max_range : float) =
  let list_a = normalize_list list_a max_range in
  let list_b = normalize_list list_b max_range in
  match (list_b, list_a) with
  | _, [] | [], _ -> list_b @ list_a
  | data_b :: tail_b, data_a :: tail_a ->
      if data_a.finish > data_b.finish then
        merge_data_lists list_a list_b max_range
      else (
        if
          data_a.count > 0
          && data_a.start.wall +. (max_range /. 1000.0) <= data_b.finish.wall
          && data_b.finish.wall -. data_a.finish.wall -. get_wall data_b.agg_dur
             > -0.001
        then
          {
            count = data_b.count;
            agg_dur = data_b.agg_dur;
            start =
              {
                wall = max data_b.start.wall data_a.finish.wall;
                cpu = max data_b.start.cpu data_a.finish.cpu;
              };
            finish = data_b.finish;
          }
          :: merge_data_lists tail_b list_a max_range
        else
          let merged =
            {
              count = data_b.count + data_a.count;
              agg_dur = data_b.agg_dur +*** data_a.agg_dur;
              start = min data_b.start data_a.start;
              finish = max data_b.finish data_a.finish;
            }
          in
          merge_data_lists tail_b (merged :: tail_a) max_range)

let rec merge {data = dataa; children = contentsa; node_lod = loda}
    {data = datab; children = contentsb; node_lod = lodb} max_range =
  let res =
    {
      data = merge_data_lists dataa datab max_range;
      children = merge_maps contentsa contentsb max_range;
      node_lod = min loda lodb;
    }
  in
  res

and merge_maps amap bmap max_range =
  StringMap.merge
    (fun _ a b ->
      match (a, b) with
      | Some v, None | None, Some v -> Some v
      | None, None -> None
      | Some a, Some b ->
          Some (merge a b max_range))
    amap
    bmap

let rec apply_lod_to_aggregated lod aggregated max_range =
  StringMap.fold
    (fun id node acc ->
      let children = apply_lod_to_aggregated lod node.children max_range in
      if node.node_lod <= lod then
        StringMap.add id {node with children} acc
      else
        merge_maps acc children max_range)
    aggregated
    StringMap.empty

let rec aggregate_report {aggregated; recorded} =
  List.fold_left
    (fun acc (id, {start; duration; item_lod; contents}) ->
      let children = aggregate_report contents in
      let finish = time () in
      let node =
        {
          data = [{count = 1; agg_dur = duration; start; finish}];
          node_lod = item_lod;
          children;
        }
      in
      StringMap.add id node acc)
    aggregated
    recorded

let rec apply_lod lod max_range {aggregated; recorded} =
  let aggregated = apply_lod_to_aggregated lod aggregated max_range in
  let aggregated, recorded =
    List.fold_left
      (fun (aggregated, recorded) (id, item) ->
        if item.item_lod <= lod then
          ( aggregated,
            (id, {item with contents = apply_lod lod max_range item.contents})
            :: recorded )
        else
          ( merge_maps aggregated (aggregate_report item.contents) max_range,
            recorded ))
      (aggregated, [])
      recorded
  in
  {aggregated; recorded = List.rev recorded}

let inc state max_range report =
  let inc_report report preport =
    {
      aggregated = merge_maps report.aggregated preport.aggregated max_range;
      recorded = List.rev_append report.recorded preport.recorded;
    }
  in
  let stack =
    match state.stack with
    | Toplevel preport -> Toplevel (inc_report report preport)
    | Cons (item, rest) ->
        Cons ({item with report = inc_report report item.report}, rest)
  in
  {state with stack}

let span state lod max_range d ids =
  let tids =
    List.rev_append
      (List.map (fun {id; _} -> (id, zero_time)) state.scopes)
      (List.map (fun id -> (id, d)) ids)
  in
  match ids with
  | [] -> (* Shhh, everything will be alright. *) state
  | _ :: _ ->
      let rec build_node = function
        | [] -> StringMap.empty
        | (id, d) :: tids ->
            let children = build_node tids in
            let count, agg_dur = if tids = [] then (1, d) else (0, zero_time) in
            let start = time () in
            let finish = time () in
            StringMap.singleton
              id
              {
                data = [{count; agg_dur; start; finish}];
                children;
                node_lod = lod;
              }
      in
      inc state max_range {recorded = []; aggregated = build_node tids}

let mark state lod max_range ids =
  span state lod max_range zero_time ids

let stop_aggregate state lod max_range d id t0 scopes =
  let tids =
    let s_scopes = List.map (fun {id; _} -> (id, d)) scopes in
    List.rev ((id, d) :: s_scopes)
  in
  let rec build_node = function
    | [] -> StringMap.empty
    | (id, d) :: tids ->
        let children = build_node tids in
        let count, agg_dur = if tids = [] then (1, d) else (0, zero_time) in
        let start = t0 in
        let finish = time () in
        StringMap.singleton
          id
          {data = [{count; agg_dur; start; finish}]; children; node_lod = lod}
  in
  inc state max_range {recorded = []; aggregated = build_node tids}

let stop state max_range =
  match state.scopes with
  | {id; lod; time = t0} :: scopes ->
      let d = Span (time () -* t0) in
      let state = {state with scopes} in
      stop_aggregate state lod max_range d id t0 scopes
  | [] ->
      let stop_report id start contents report item_lod =
        let contents = {contents with recorded = List.rev contents.recorded} in
        let duration = Span (time () -* start) in
        let recorded =
          (id, {start; duration; contents; item_lod}) :: report.recorded
        in
        {report with recorded}
      in
      let stack =
        match state.stack with
        | Cons
            ( {id; time = start; report = contents; lod},
              Cons ({id = pid; time = pt0; report; lod = plod}, rest) ) ->
            Cons
              ( {
                  id = pid;
                  time = pt0;
                  report = stop_report id start contents report lod;
                  lod = plod;
                },
                rest )
        | Cons ({id; time = start; report = contents; lod}, Toplevel report) ->
            Toplevel (stop_report id start contents report lod)
        | Toplevel _ -> (* Shhh, everything will be alright. *) state.stack
      in
      {state with stack}

let stamp state lod max_range id =
  stop (record state lod id) max_range

let pp_delta_t ppf t =
  let t = int_of_float (t *. 1000000.) in
  let t =
    if t >= 0 then t
    else (
      Format.fprintf ppf "-" ;
      -t)
  in
  let mus = t mod 1000 and t = t / 1000 in
  let ms = t mod 1000 and t = t / 1000 in
  let s = t mod 60 and t = t / 60 in
  let m = t mod 60 and h = t / 60 in
  if h <> 0 then Format.fprintf ppf "%dh" h ;
  if m <> 0 || h <> 0 then Format.fprintf ppf "%dm" m ;
  if s <> 0 || m <> 0 || h <> 0 then Format.fprintf ppf "%ds" s ;
  Format.fprintf ppf "%d.%03dms" ms mus

let pp_header ppf (t_top : time) =
  let top_time =
    WithExceptions.Option.get ~loc:__LOC__ (Ptime.of_float_s t_top.wall)
  in
  Format.fprintf
    ppf
    "report start: %a %49s %6s %6s %6s %-52s @,"
    Time.System.pp_hum
    top_time
    "duration"
    "own"
    "subs"
    "end"
    "  timeslots aligned with wall clock"

(* Print one line
    - id - item description
    - t_top - timestamp of the report start
    - data_list - list of ascending profiling data ranges
    - min_slots - minimal number of slots in the timeslots printout
   Returns bool showing if all data was printed and the number of printed slots to have the same number of columns in all lines in the report.
   The report prints 20 columns max
*)
let pp_line nindent ppf (id : string) (t_top : time) (t_parent : time)
    (data_list : node_data list) (dur_children : span) (min_slots : int)
    (slot_size : float) : int =
  let indent = Stdlib.List.init nindent (fun _ -> "  ") in

  let total_calls =
    List.fold_left (fun acc data -> acc + data.count) 0 data_list
  in
  let total_agg_dur : span =
    List.fold_left (fun acc data -> acc +*** data.agg_dur) zero_time data_list
  in
  (* total_agg_dur might be 0 for profiling collected with span() calls *)
  let total_own_time : span = max zero_time (total_agg_dur -*** dur_children) in
  let total_duration : span =
    List.fold_left
      (fun acc data -> acc +*** Span (data.finish -* data.start))
      zero_time
      data_list
  in
  let total_waiting : span =
    max zero_time (total_duration -*** total_own_time)
  in

  let t_start : time =
    match List.rev data_list with [] -> t_top | hd :: _ -> hd.start
  in
  let acc_duration : span =
    match data_list with
    | [] -> zero_time
    | hd :: _ ->
        Span (hd.finish -* t_top)
  in
  (* creates timestamp aligned to the wall clock seconds *)
  let timeline_start = float_of_int @@ int_of_float t_top.wall in
  let slot_size = slot_size /. 1000.0 in

  let indentsym =
    String.concat
      ""
      (indent
      @ [
          id;
          " ......................................................";
          "......................................................";
          "......................................................";
        ])
  in
  Format.fprintf ppf "%s %-5i " (String.sub indentsym 0 80) total_calls ;
  Format.fprintf ppf "% 6.0f " (get_wall total_duration *. 1000.) ;
  Format.fprintf ppf "% 6.0f " (get_wall total_own_time *. 1000.) ;
  Format.fprintf ppf "% 6.0f " (get_wall total_waiting *. 1000.) ;
  Format.fprintf ppf "% 6.0f " (get_wall acc_duration *. 1000.) ;

  Format.fprintf ppf " [" ;
  let rec fill_slots (t_slot : float) remaining_slots used_ms data_list
      (data_present : bool) =
    match data_list with
    | data :: rest ->
        (* data item is fully in the past -> go to the next data item *)
        if data.finish.wall < t_slot then
          fill_slots t_slot remaining_slots used_ms rest data_present
          (* data item is fully in the future -> fill in the slot *)
        else if t_slot +. slot_size < data.start.wall then (
          if used_ms *. 1000.0 < 1.0 && data_present then
            Format.fprintf ppf "    x"
          else Format.fprintf ppf " %4.0f" (used_ms *. 1000.0) ;
          fill_slots
            (t_slot +. slot_size)
            (remaining_slots - 1)
            0.0
            data_list
            false)
        else
          (* data touches the slot *)
          let matching_start = max t_slot data.start.wall in
          let matching_finish = min (t_slot +. slot_size) data.finish.wall in
          let used_ms = used_ms +. (matching_finish -. matching_start) in
          if data.finish.wall > t_slot +. slot_size then (
            Format.fprintf ppf " %4.0f" (used_ms *. 1000.0) ;
            fill_slots
              (t_slot +. slot_size)
              (remaining_slots - 1)
              0.0
              data_list
              false)
          else fill_slots t_slot remaining_slots used_ms rest true
    | [] ->
        if used_ms *. 1000.0 >= 1.0 then (
          Format.fprintf ppf " %4.0f" (used_ms *. 1000.0) ;
          fill_slots (t_slot +. 1.0) (remaining_slots - 1) 0.0 [] false)
        else if data_present then (
          Format.fprintf ppf "    x" ;
          (* less than 1 ms *)
          fill_slots (t_slot +. slot_size) (remaining_slots - 1) 0.0 [] false)
        else if remaining_slots > 0 then (
          Format.fprintf ppf "    0" ;
          fill_slots (t_slot +. slot_size) (remaining_slots - 1) 0.0 [] false)
        else remaining_slots
  in
  let remaining_slots =
    fill_slots timeline_start min_slots 0.0 (List.rev data_list) false
  in
  Format.fprintf ppf " ]" ;

  let t_offset = t_start -* t_parent in
  if t_offset.wall *. 1000.0 < 1.0 then
    Format.fprintf ppf " @," (* less than 1 ms *)
  else Format.fprintf ppf " +%a@," pp_delta_t t_offset.wall ;
  min_slots - remaining_slots

let get_aggregated_children_durations (aggregated : aggregated_node StringMap.t)
    : span =
  StringMap.fold
    (fun _ node acc ->
      let children_duration =
        List.fold_left
          (fun acc_data data -> acc_data +*** Span (data.finish -* data.start))
          zero_time
          node.data
      in
      acc +*** children_duration)
    aggregated
    zero_time

let get_recorded_children_durations {aggregated = _; recorded} : span =
  List.fold_left
    (fun (Span acc) (_, {duration = Span d; _}) -> Span (acc +* d))
    zero_time
    recorded

let rec pp_report ?(toplevel_call = false) (t_top : time) (t_parent : time)
    (min_slots : int) (slot_size : float) nident ppf {aggregated; recorded} =
  if toplevel_call then pp_header ppf t_top ;
  StringMap.iter
    (fun id {data; children; node_lod = _} ->
      let dur_children : span = get_aggregated_children_durations children in
      let id_aggr = id ^ " [agg]" in
      let min_slots =
        pp_line
          nident
          ppf
          id_aggr
          t_top
          t_parent
          data
          dur_children
          min_slots
          slot_size
      in
      let t_start : time =
        match List.rev data with [] -> t_parent | hd :: _ -> hd.start
      in
      let report = {recorded = []; aggregated = children} in
      pp_report t_top t_start min_slots slot_size (nident + 1) ppf report)
    aggregated ;
  let rec pp_report_rec (t_top : time) (t_parent : time) (min_slots : int)
      nident ppf recorded : int =
    match recorded with
    | [] -> min_slots
    | (id, {start = t_start; duration; contents; item_lod = _}) :: rest ->
        let dur_children_recorded : span =
          get_recorded_children_durations contents
        in
        let dur_children_aggragated : span =
          get_aggregated_children_durations contents.aggregated
        in
        let dur_children = dur_children_recorded +*** dur_children_aggragated in
        let data =
          [
            {
              count = 1;
              agg_dur = duration;
              start = t_start;
              finish = t_start +** duration;
            };
          ]
        in
        let used_slots =
          pp_line
            nident
            ppf
            id
            t_top
            t_parent
            data
            dur_children
            min_slots
            slot_size
        in
        pp_report t_top t_start used_slots slot_size (nident + 1) ppf contents ;
        pp_report_rec t_top t_parent used_slots nident ppf rest
  in
  let _ = pp_report_rec t_top t_parent min_slots nident ppf recorded in
  ()

let pp_report ?t_prev slot_size ppf report =
  let default_slots = 11 in
  let t_prev =
    match t_prev with
    | Some t_prev -> t_prev
    | None -> (
        match report.recorded with
        | (_, {start; _}) :: _ -> start
        | [] -> {wall = 0.; cpu = 0.})
  in
  let t_top =
    match report.recorded with
    | (_, {start; _}) :: _ -> start
    | [] ->
        if StringMap.is_empty report.aggregated then t_prev
        else
          let t_top =
            StringMap.fold
            (fun _ {data; _} acc ->
              match data with [] -> acc | hd :: _ -> hd.start)
            report.aggregated
            t_prev
          in
          t_top
  in
  Format.fprintf
    ppf
    "@[<v 0>%a@]"
    (pp_report ~toplevel_call:true t_top t_top default_slots slot_size 0)
    report

type (_, _) Profiler.kind += Headless : (lod, state ref) Profiler.kind

module Headless = struct
  let time _ = time ()

  type nonrec state = state ref

  type config = lod

  let kind = Headless

  let create lod = ref (empty lod)

  let stamp state lod id = state := stamp !state lod 1000.0 id

  let record state lod id = state := record !state lod id

  let aggregate state lod id = state := aggregate !state lod id

  let inc state report = state := inc !state 1000.0 report

  let mark state lod id = state := mark !state lod 1000.0 id

  let span state lod d id = state := span !state lod 1000.0 d id

  let stop state = state := stop !state 1000.0

  let report state =
    match !state.stack with
    | Toplevel {aggregated; recorded}
      when StringMap.cardinal aggregated > 0 || recorded <> [] ->
        state := empty !state.max_lod ;
        let report = {aggregated; recorded = List.rev recorded} in
        Some (apply_lod !state.max_lod 1000.0 report)
    | _ -> None

  let close _ = ()
end

let headless = (module Headless : DRIVER with type config = lod)

type file_format = Plain_text | Json | Txt_and_json

type output =
  | Closed of string
  | Open of file_format * string * out_channel * Format.formatter
  | Not_needed

type output_files = {mutable txt : output; mutable json : output}

type auto_writer_state = {
  mutable profiler_state : state;
  mutable output : output_files;
  mutable slot_size : float;
  time : time;
}

type (_, _) Profiler.kind +=
  | Auto_write_to_file : (string * lod * int, auto_writer_state) Profiler.kind

let make_driver ~file_format =
  (module struct
    type nonrec state = auto_writer_state

    type config = string * lod * int

    let file_format = file_format

    let kind = Auto_write_to_file

    let create (fn, lod, slot_size) =
      let txt =
        match file_format with
        | Plain_text | Txt_and_json -> Closed fn
        | Json -> Not_needed
      in
      let json =
        match file_format with
        | Json | Txt_and_json -> Closed (fn ^ ".json")
        | Plain_text -> Not_needed
      in
      {
        profiler_state = empty lod;
        time = time ();
        output = {txt; json};
        slot_size = float_of_int slot_size;
      }

    let time _ = time ()

    let record state lod id =
      state.profiler_state <- record state.profiler_state lod id

    let aggregate state lod id =
      state.profiler_state <- aggregate state.profiler_state lod id

    let report ({profiler_state; _} as state) =
      match profiler_state.stack with
      | Toplevel {aggregated; recorded}
        when StringMap.cardinal aggregated > 0 || recorded <> [] ->
          state.profiler_state <- empty profiler_state.max_lod ;
          let report = {aggregated; recorded = List.rev recorded} in
          Some (apply_lod profiler_state.max_lod state.slot_size report)
      | _ -> None

    let writer_of file_format formatter report time slot_size =
      match file_format with
      | Plain_text ->
          Format.fprintf
            formatter
            "%a%!"
            (pp_report ~t_prev:time slot_size)
            report
      | Json ->
          let encoded_report =
            Data_encoding.Json.construct Profiler.report_encoding report
          in
          Data_encoding.Json.pp formatter encoded_report
      | Txt_and_json -> ()

    let may_write ({time = t0; output; slot_size; _} as state) =
      match report state with
      | None -> ()
      | Some report ->
          let write_output (ff : file_format) output =
            match output with
            | Open (_, _, _, ppf) ->
                writer_of ff ppf report t0 slot_size ;
                output
            | Closed fn ->
                let fp = open_out fn in
                let ppf = Format.formatter_of_out_channel fp in
                writer_of ff ppf report t0 slot_size ;
                Open (ff, fn, fp, ppf)
            | Not_needed -> output
          in
          output.txt <- write_output Plain_text output.txt ;
          output.json <- write_output Json output.json

    let inc state report =
      state.profiler_state <- inc state.profiler_state state.slot_size report ;
      may_write state

    let mark state lod id =
      state.profiler_state <- mark state.profiler_state lod state.slot_size id ;
      may_write state

    let stamp state lod id =
      state.profiler_state <- stamp state.profiler_state lod state.slot_size id ;
      may_write state

    let span state lod d id =
      state.profiler_state <- span state.profiler_state lod state.slot_size d id ;
      may_write state

    let stop ({profiler_state; _} as state) =
      state.profiler_state <- stop profiler_state state.slot_size ;
      may_write state

    let close_output (output : output) =
      match output with
      | Open (_, fn, fp, _) ->
          close_out fp ;
          Closed fn
      | Closed _ | Not_needed -> output

    let close ({output = {txt; json}; _} as state) =
      state.output.txt <- close_output txt ;
      state.output.json <- close_output json
  end : DRIVER
    with type config = string * lod * int)

let auto_write_to_txt_file = make_driver ~file_format:Plain_text

let auto_write_to_json_file = make_driver ~file_format:Json

let auto_write_to_txt_and_json_file = make_driver ~file_format:Txt_and_json

let auto_write_to_file file_format = make_driver ~file_format

let get_mode (mode : string) : Profiler.lod option =
  match mode with
  | "detailed" -> Some Profiler.Detailed
  | "verbose" -> Some Profiler.Verbose
  | "true" | "on" | "yes" | "terse" -> Some Profiler.Terse
  | _ -> None

let get_file_format (file_format : string) : file_format option =
  match file_format with
  | "txt" -> Some Plain_text
  | "json" -> Some Json
  | "txt_and_json" -> Some Txt_and_json
  | _ -> None

let parse_profiling_config (config_line : string) (default_dir : string) :
    Profiler.lod option * file_format * int * string =
  let default_file_format = Txt_and_json in
  let default_slot_size = 1000 in
  let empty_config =
    (None, default_file_format, default_slot_size, default_dir)
  in
  let l = String.split_on_char ':' (String.lowercase_ascii config_line) in
  match l with
  | [] -> empty_config
  | mode :: rest_of_mode -> (
      match get_mode mode with
      | None -> empty_config
      | Some mode ->
          let res_file_format, rest_of_ff =
            match rest_of_mode with
            | [] -> (default_file_format, [])
            | file_format :: rest_of_ff -> (
                match get_file_format file_format with
                | None -> (default_file_format, rest_of_mode)
                | Some ff -> (ff, rest_of_ff))
          in
          let res_slot_size, rest_of_slot_size =
            match rest_of_ff with
            | [] -> (default_slot_size, [])
            | slot_size :: rest_of_slot_size -> (
                match int_of_string_opt slot_size with
                | None -> (default_slot_size, rest_of_ff)
                | Some slot_size -> (slot_size, rest_of_slot_size))
          in
          let path =
            match rest_of_slot_size with
            | [] -> default_dir
            | "" :: [] -> default_dir
            | path -> String.concat "." path
          in
          (Some mode, res_file_format, res_slot_size, path))
