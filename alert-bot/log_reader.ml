open Misc

let type_time =
  Clap.typ
    ~name: "time"
    ~dummy: (Time.now ())
    ~parse: Time.parse_stamp
    ~show: Time.show_stamp

let since =
  let days =
    Clap.optional_int
      ~long: "days"
      ~short: 'd'
      ~placeholder: "COUNT"
      ~description: "View logs of the last COUNT days."
      ()
  in
  let hours =
    Clap.optional_int
      ~long: "hours"
      ~short: 'h'
      ~placeholder: "COUNT"
      ~description: "View logs of the last COUNT hours."
      ()
  in
  let minutes =
    Clap.optional_int
      ~long: "minutes"
      ~short: 'm'
      ~placeholder: "COUNT"
      ~description: "View logs of the last COUNT minutes."
      ()
  in
  let since =
    Clap.optional type_time
      ~long: "since"
      ~short: 's'
      ~placeholder: "TIMESTAMP"
      ~description: "View logs since TIMESTAMP."
      ()
  in
  let now_minus unit = function
    | None ->
        None
    | Some count ->
        Some (Time.add_seconds (Time.now ()) (Seconds (-. float count *. float unit)))
  in
  let min_time_option a b =
    match a, b with
      | None, None ->
          None
      | None, x | x, None ->
          x
      | Some a, Some b ->
          if Time.compare_stamp a b <= 0 then Some a else Some b
  in
  List.fold_left min_time_option None [
    now_minus (24 * 60 * 60) days;
    now_minus (60 * 60) hours;
    now_minus 60 minutes;
    since;
  ]

let until =
  Clap.optional type_time
    ~long: "until"
    ~short: 'u'
    ~placeholder: "TIMESTAMP"
    ~description: "View logs until TIMESTAMP."
    ()

let log_dir = Log.log_dir |> default "."

type rex = string * Re.re

let rex r = r, Re.compile (Re.Perl.re r)

let show_rex = fst

let (=~) s (_, r) = Re.execp r s

type filter =
  | Equal of { key: string; value: string }
  | Matches of { key: string; rex: rex }

let parse_filter (s: string): filter option =
  match
    match String.index_opt s '=', String.index_opt s '~' with
      | None, None ->
          `invalid
      | Some x, None ->
          `equal x
      | None, Some x ->
          `contains x
      | Some a, Some b ->
          if a <= b then
            `equal a
          else
            `contains b
  with
    | `invalid ->
        None
    | `equal i ->
        Some (
          Equal {
            key = String.sub s 0 i;
            value = String.sub s (i + 1) (String.length s - i - 1);
          }
        )
    | `contains i ->
        Some (
          Matches {
            key = String.sub s 0 i;
            rex = String.sub s (i + 1) (String.length s - i - 1) |> rex;
          }
        )

let show_filter = function
  | Equal { key; value } -> key ^ "=" ^ value
  | Matches { key; rex } -> key ^ "~" ^ show_rex rex

let filter_type =
  Clap.typ
    ~name: "filter"
    ~dummy: (Equal { key = ""; value = "" })
    ~parse: parse_filter
    ~show: show_filter

let filters =
  Clap.list filter_type
    ~placeholder: "FILTER"
    ~description:
      "Only output log messages that match FILTER. Filters can be of \
       the form KEY=VALUE or KEY~REGEXP. Key 'm' is the message string, \
       key 'x' is the extra information (JSON-encoded), \
       other keys are the values associated to this message."
    ()

let read_file path =
  let messages = Log.parse_file path in
  List.iter' messages @@ fun message ->
  let timestamp = message.timestamp in
  if
    (
      match since with
        | None -> true
        | Some since -> Time.Math.(since <= timestamp)
    ) &&
    (
      match until with
        | None -> true
        | Some until -> Time.Math.(timestamp <= until)
    ) &&
    (
      let get = function
        | "m" ->
            message.message
        | "x" ->
            JSON.encode (
              match message.extra with
                | None -> JSON.annotate ~origin: "" `Null
                | Some x -> x
            )
        | key ->
            message.values
            |> List.assoc_opt key
            |> Option.map Log.show_value
            |> default ""
      in
      List.for_all' filters @@ fun filter ->
      match filter with
        | Equal { key; value } ->
            get key = value
        | Matches { key; rex } ->
            get key =~ rex
    )
  then
    Log.output_message stdout message

let[@tail_mod_cons] rec add_time_intervals = function
  | [] ->
      []
  | [ filename, timestamp ] ->
      [ filename, timestamp, None ]
  | (filename1, timestamp1) :: ((_, timestamp2) :: _ as tail) ->
      (filename1, timestamp1, timestamp2) :: (add_time_intervals[@tailcall]) tail

let time_interval_could_match_filter (_, first, last) =
  (
    match last, since with
      | Some last, Some since ->
          Time.compare_stamp since last <= 0
      | _ ->
          true
  ) &&
  (
    match first, until with
      | Some first, Some until ->
          Time.compare_stamp until first >= 0
      | _ ->
          true
  )

let () =
  Clap.close ();
  let files =
    Sys.readdir log_dir
    |> Array.to_list
    |> List.filter (fun filename -> Filename.extension filename = ".log")
    |> List.sort String.compare
    |> List.map
      (fun filename -> filename, Time.parse_stamp (Filename.remove_extension filename))
    |> add_time_intervals
    |> List.filter time_interval_could_match_filter
    |> List.map (fun (x, _, _) -> x)
  in
  List.iter (fun filename -> read_file (Filename.concat log_dir filename)) files
