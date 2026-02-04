let digits = ['0'-'9']+

(* Not exactly RFC3339, more like a subset (only supports the Z prefix, for UTC)
   and extended a bit to be a bit more accepting. *)
rule rfc3339_seconds_utc = parse
  | (digits as year)
    ('-' (digits as month)
    ('-' (digits as day)
    (['T' ' '] (digits as hour)
    (':' (digits as minute)
    (':' (digits as second))?)?)?)?)?
    'Z'? eof
    {
      let int s f =
        match int_of_string_opt s with
          | None ->
              None
          | Some i ->
              f i
      in
      let int_def o default f =
        match o with
          | None ->
              f default
          | Some s ->
              int s f
      in
      int year @@ fun year ->
      int_def month 1 @@ fun month ->
      int_def day 1 @@ fun day ->
      int_def hour 0 @@ fun hour ->
      int_def minute 0 @@ fun minute ->
      int_def second 0 @@ fun second ->
      Some (year, month, day, hour, minute, second)
    }
  | _
    { None }

{
  type seconds = Seconds of float [@@unboxed]

  let encode_seconds (Seconds seconds): JSON.u =
    `O [ "seconds", `Float seconds ]

  let decode_seconds json: seconds =
    Seconds JSON.(json |-> "seconds" |> as_float)

  type stamp = float

  let compare_stamp = Float.compare

  let now = Unix.gettimeofday

  let add_seconds stamp (Seconds seconds) = stamp +. seconds

  let subtract a b = Seconds (a -. b)

  let show_stamp timestamp =
    let tm = Unix.gmtime timestamp in
    Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ"
      (tm.tm_year + 1900)
      (tm.tm_mon + 1)
      tm.tm_mday
      tm.tm_hour
      tm.tm_min
      tm.tm_sec

  let show_stamp_for_humans timestamp =
    let tm = Unix.gmtime timestamp in
    Printf.sprintf "%04d-%02d-%02d %02d:%02d:%02d"
      (tm.tm_year + 1900)
      (tm.tm_mon + 1)
      tm.tm_mday
      tm.tm_hour
      tm.tm_min
      tm.tm_sec

  let parse_stamp string =
    match rfc3339_seconds_utc (Lexing.from_string string) with
      | None ->
          None
      | Some (year, month, day, hour, minute, second) ->
          let tm: Unix.tm =
            {
              tm_sec = second;
              tm_min = minute;
              tm_hour = hour;
              tm_mday = day;
              tm_mon = month - 1;
              tm_year = year - 1900;
              (* Other fields that will be recomputed by [mktime]. *)
              tm_wday = 0;
              tm_yday = 0;
              tm_isdst = false;
            }
          in
          let old_tz =
            try
              Unix.getenv "TZ"
            with Not_found ->
              ""
          in
          Unix.putenv "TZ" "UTC";
          let restore_tz () = Unix.putenv "TZ" old_tz in
          Fun.protect ~finally: restore_tz @@ fun () ->
          let timestamp, _ = Unix.mktime tm in
          Some timestamp

  let encode_stamp timestamp =
    `String (show_stamp timestamp)

  let decode_stamp json =
    match JSON.as_string json |> parse_stamp with
      | None ->
          JSON.error json "unsupported timestamp format"
      | Some timestamp ->
          timestamp

  let to_unix = Fun.id
  let from_unix = Fun.id

  module Math =
  struct
    let (+) = add_seconds
    let (-) = subtract
    let (=) a b = Float.compare a b = 0
    let (<) a b = Float.compare a b < 0
    let (>) a b = Float.compare a b > 0
    let (<=) a b = Float.compare a b <= 0
    let (>=) a b = Float.compare a b >= 0
    let (<>) a b = Float.compare a b <> 0
  end
}
